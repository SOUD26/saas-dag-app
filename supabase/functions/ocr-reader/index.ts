// Lector de placa y DPI/licencia con Gemini.
// La llave vive solo aquí (secreto GEMINI_API_KEY). La función no guarda fotos.
// Atiende a todas las empresas activas (decisión de Isaac, 2026-11-27).
import { createClient } from "npm:@supabase/supabase-js@2";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (status: number, body: unknown) =>
  new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });

const DEMO_COMPANY = "a4aa67ee-2e2c-4da2-94a4-b8c1da51840e"; // Seguridad Demo (cuota del súper admin)
const ROLES = ["super_admin", "company_admin", "supervisor", "guard"];
const MIMES = ["image/jpeg", "image/png", "image/webp"];
const MAX_B64 = 6_000_000; // ~4.5 MB de imagen

const PROMPTS: Record<string, string> = {
  plate:
    "Foto de un vehículo en Guatemala. Lee la placa. Formato típico: letra de tipo (P, M, C, A, O, U, TC, etc.) + 3 dígitos + 3 letras, p. ej. P123ABC. " +
    "Devuelve la placa sin espacios ni guiones, en mayúsculas. Si no se ve una placa legible, plate = null. No inventes caracteres.",
  id:
    "Foto de un documento de identidad de Guatemala: DPI (RENAP) o licencia de conducir. " +
    "Extrae el CUI (13 dígitos, sin espacios), nombres y apellidos tal como aparecen, y si el documento es una licencia de conducir. " +
    "Si un dato no se lee con claridad, devuélvelo como null. No inventes datos.",
};

const SCHEMAS: Record<string, unknown> = {
  plate: {
    type: "OBJECT",
    properties: { plate: { type: "STRING", nullable: true } },
    required: ["plate"],
  },
  id: {
    type: "OBJECT",
    properties: {
      cui: { type: "STRING", nullable: true },
      first_names: { type: "STRING", nullable: true },
      last_names: { type: "STRING", nullable: true },
      is_license: { type: "BOOLEAN" },
    },
    required: ["cui", "first_names", "last_names", "is_license"],
  },
};

class HttpError extends Error {
  constructor(public status: number, message: string, public code = "error") { super(message); }
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json(405, { error: "Método no permitido" });

  const admin = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
    auth: { persistSession: false, autoRefreshToken: false },
  });

  try {
    const token = (req.headers.get("Authorization") ?? "").replace(/^Bearer\s+/i, "");
    const { data: who, error: authErr } = await admin.auth.getUser(token);
    if (authErr || !who?.user) throw new HttpError(401, "No autenticado");

    const prof = await admin.from("profiles").select("role, company_id, active").eq("id", who.user.id).single();
    if (prof.error || !prof.data) throw new HttpError(403, "Sin perfil");
    const p = prof.data as { role: string; company_id: string | null; active: boolean };
    if (!p.active || !ROLES.includes(p.role)) throw new HttpError(403, "Sin permiso para usar el lector");

    const company = p.role === "super_admin" ? (p.company_id ?? DEMO_COMPANY) : p.company_id;
    if (!company) throw new HttpError(403, "Sin empresa");

    const co = await admin.from("companies").select("active").eq("id", company).single();
    if (co.error || !co.data?.active) throw new HttpError(403, "Empresa inactiva");

    let body: Record<string, unknown>;
    try { body = await req.json(); } catch { throw new HttpError(400, "JSON inválido"); }
    const kind = String(body.kind ?? "");
    const mime = String(body.mime ?? "image/jpeg");
    const image = String(body.image_base64 ?? "");
    if (!(kind in PROMPTS)) throw new HttpError(400, "Tipo inválido (plate o id)");
    if (!MIMES.includes(mime)) throw new HttpError(400, "Formato de imagen inválido");
    if (!image || image.length > MAX_B64 || !/^[A-Za-z0-9+/=]+$/.test(image)) {
      throw new HttpError(400, "Imagen inválida o muy grande");
    }

    // Límite diario por empresa (protege la factura)
    const limit = Number(Deno.env.get("OCR_DAILY_LIMIT") ?? "500");
    const ok = await admin.rpc("ocr_consume", { p_company: company, p_limit: limit });
    if (ok.error) { console.error("ocr_consume", ok.error.message); throw new HttpError(500, "Error interno"); }
    if (ok.data !== true) throw new HttpError(429, "Se alcanzó el límite de lecturas de hoy. Escribe los datos a mano.", "limit");

    const key = Deno.env.get("GEMINI_API_KEY");
    if (!key) throw new HttpError(503, "Lector no configurado", "unavailable");
    const model = Deno.env.get("GEMINI_MODEL") ?? "gemini-3.5-flash-lite";

    const ctrl = new AbortController();
    const timer = setTimeout(() => ctrl.abort(), 20_000);
    let res: Response;
    try {
      res = await fetch(`https://generativelanguage.googleapis.com/v1beta/models/${model}:generateContent`, {
        method: "POST",
        signal: ctrl.signal,
        headers: { "Content-Type": "application/json", "x-goog-api-key": key },
        body: JSON.stringify({
          contents: [{ role: "user", parts: [
            { inline_data: { mime_type: mime, data: image } },
            { text: PROMPTS[kind] },
          ] }],
          generationConfig: {
            responseMimeType: "application/json",
            responseSchema: SCHEMAS[kind],
            maxOutputTokens: 256,
          },
        }),
      });
    } catch (e) {
      console.error("gemini fetch", String(e));
      throw new HttpError(504, "El lector tardó demasiado. Escribe los datos a mano.", "timeout");
    } finally {
      clearTimeout(timer);
    }

    if (!res.ok) {
      console.error("gemini status", res.status, (await res.text()).slice(0, 500));
      throw new HttpError(502, "El lector no respondió. Escribe los datos a mano.", "upstream");
    }
    const out = await res.json();
    const text = out?.candidates?.[0]?.content?.parts?.map((x: { text?: string }) => x.text ?? "").join("") ?? "";
    let parsed: Record<string, unknown>;
    try { parsed = JSON.parse(text); } catch { throw new HttpError(502, "Respuesta ilegible del lector", "upstream"); }

    if (kind === "plate") {
      const plate = typeof parsed.plate === "string" ? parsed.plate.toUpperCase().replace(/[^A-Z0-9]/g, "") : "";
      return json(200, { kind, plate: plate || null });
    }
    const cui = typeof parsed.cui === "string" ? parsed.cui.replace(/\D/g, "") : "";
    const clean = (v: unknown) => (typeof v === "string" && v.trim() ? v.trim().replace(/\s+/g, " ") : null);
    return json(200, {
      kind,
      cui: cui.length === 13 ? cui : null,
      first_names: clean(parsed.first_names),
      last_names: clean(parsed.last_names),
      is_license: parsed.is_license === true,
    });
  } catch (e) {
    if (e instanceof HttpError) return json(e.status, { error: e.message, code: e.code });
    console.error(e);
    return json(500, { error: "Error interno" });
  }
});
