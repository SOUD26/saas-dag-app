// SOLO LECTURA sobre el STAGING: cada 15 s anota cómo está su máquina (memoria, intercambio con el disco y procesador), que desde la base no se ve.
// Lo da la API de Supabase con la llave del CI: https://supabase.com/docs/guides/observability/metrics/vendor-agnostic (hasta 10 pedidos por minuto).
// Uso: node staging-maquina.mjs ARCHIVO, de fondo; quien la lanza la para. Si no puede leer lo dice y sigue: nunca frena la prueba.
import { appendFileSync } from "node:fs";
const SALIDA = process.argv[2], CADA = 15_000, REF = "vculwfdymwjfekrhwiwj";
const anota = (t) => appendFileSync(SALIDA, `${new Date().toISOString().slice(11, 19)} ${t}\n`);
const MODOS = ["user", "system", "iowait", "steal", "idle"];
let antes = null, sinDatos = false;

export function lee(texto) {
  const suma = (nombre, modo) => {
    let total = null;
    for (const l of texto.split("\n")) {
      const m = /^([a-zA-Z_:][\w:]*)(\{[^}]*\})?\s+(\S+)/.exec(l);
      if (m && m[1] === nombre && (!modo || m[2]?.includes(`mode="${modo}"`)) && Number.isFinite(+m[3])) total = (total ?? 0) + +m[3];
    }
    return total;
  };
  const mb = (n) => (suma(n) === null ? null : Math.round(suma(n) / 1048576));
  return { total: mb("node_memory_MemTotal_bytes"), libre: mb("node_memory_MemAvailable_bytes"), swap: mb("node_memory_SwapTotal_bytes"), swapLibre: mb("node_memory_SwapFree_bytes"),
    entra: suma("node_vmstat_pswpin"), sale: suma("node_vmstat_pswpout"), fallos: suma("node_vmstat_pgmajfault"), cpu: MODOS.map((m) => suma("node_cpu_seconds_total", m)) };
}
async function vuelta() {
  const r = await fetch(`https://api.supabase.com/v1/projects/${REF}/analytics/metrics`,
    { headers: { Authorization: `Bearer ${process.env.SUPABASE_ACCESS_TOKEN}` }, signal: AbortSignal.timeout(14_000) });
  const texto = await r.text();
  if (!r.ok) { anota(`la máquina no se pudo leer: respuesta ${r.status}`); return; }
  const d = lee(texto);
  if (d.libre === null && !sinDatos) { sinDatos = true; anota(`faltan medidas; las que hay: ${[...new Set(texto.match(/^node_\w+/gm) || [])].join(" ").slice(0, 3000)}`); }
  const cambio = (k) => (antes ? d[k] - antes[k] : 0), cpu = d.cpu.map((x, i) => (antes ? x - antes.cpu[i] : 0)), todo = cpu.reduce((a, b) => a + b, 0) || 1;
  anota(`memoria libre ${d.libre} de ${d.total} MB | intercambio usado ${d.swap - d.swapLibre} de ${d.swap} MB, páginas que entran +${cambio("entra")} y salen +${cambio("sale")}, fallos de página con disco +${cambio("fallos")} | procesador: ${MODOS.map((m, i) => `${m} ${Math.round(cpu[i] * 100 / todo)} %`).join(", ")}`);
  antes = d;
}
if (SALIDA) for (;;) {
  const t0 = Date.now();
  try { await vuelta(); } catch (e) { anota(`la máquina no contestó (${e.name})`); }
  await new Promise((r) => setTimeout(r, Math.max(1000, CADA - (Date.now() - t0))));
}
