// Candado del flujo auditoria-staging. Vive AQUÍ (lo usan e2e/api.js y e2e/ui.js) y no en el envoltorio de los
// guiones, para que ninguna ayuda lo salte: entrar por pantalla, por API, http/rest/rpc sueltos.
// Solo se activa si el flujo puso AUD_CUENTAS; el simulacro y las demás pruebas no cambian.
// - Lista cerrada: solo se entra con las cuentas de las empresas permitidas (AUD_CUENTAS, la arma el flujo).
// - Modo lectura (AUD_MODO distinto de "simular"): solo pasa lo que no puede escribir:
//     GET/HEAD/OPTIONS; POST /auth/v1/token (entrar y renovar) y /auth/v1/logout;
//     POST /rest/v1/rpc/<f> SOLO si <f> está en AUD_RPC_LECTURA: las funciones STABLE/IMMUTABLE del staging,
//     que Postgres no deja escribir (las calcula el flujo desde la base). Todo lo demás se corta, incluidas
//     escrituras en tablas, subidas (/storage/v1) y funciones Edge (/functions/v1). Cada corte queda anotado.
// Es una baranda contra descuidos de un auditor honesto, no un candado contra mala intención: el guion es un programa.
const ACTIVO = !!process.env.AUD_CUENTAS;
const LECTURA = ACTIVO && process.env.AUD_MODO !== 'simular';
const CUENTAS = ACTIVO ? new Set(JSON.parse(process.env.AUD_CUENTAS).map((c) => String(c.email).toLowerCase())) : null;
const RPC_LECTURA = new Set(JSON.parse(process.env.AUD_RPC_LECTURA || '[]'));
const STG_HOST = 'vculwfdymwjfekrhwiwj.supabase.co';
const cortes = [];

if (LECTURA && !RPC_LECTURA.size) throw new Error('Auditoría en modo lectura sin AUD_RPC_LECTURA: el flujo debe calcularla');

function revisarCuenta(email) {
  if (!ACTIVO) return;
  if (!email || !CUENTAS.has(String(email).toLowerCase())) throw new Error(`Auditoría: ${email || '(sin correo)'} no es de una empresa permitida`);
}

// null = pasa; texto = por qué se corta.
function motivoCorte(method, url) {
  if (!ACTIVO) return null;
  let u; try { u = new URL(url); } catch { return `dirección no válida ${url}`; }
  if (u.hostname.endsWith('.supabase.co') && u.hostname !== STG_HOST) return `otra base (${u.hostname})`;
  if (!LECTURA || u.hostname !== STG_HOST) return null;
  const m = method.toUpperCase();
  if (m === 'GET' || m === 'HEAD' || m === 'OPTIONS') return null;
  if (m === 'POST' && /^\/auth\/v1\/(token|logout)$/.test(u.pathname)) return null;
  const rpc = u.pathname.match(/^\/rest\/v1\/rpc\/([a-z0-9_]+)$/);
  if (m === 'POST' && rpc && RPC_LECTURA.has(rpc[1])) return null;
  return `modo lectura: ${m} ${u.pathname}`;
}

function anotarCorte(texto) { cortes.push(texto); console.log(`  ⛔ ${texto}`); }

// Para api.http: lanza error si no pasa.
function exigir(method, url) {
  const r = motivoCorte(method, url);
  if (r) { anotarCorte(r); throw new Error(`Auditoría: se cortó ${r}`); }
}

// Para cada navegador de ui.js: corta lo que no pasa y lo anota.
async function vigilar(ctx) {
  if (!ACTIVO) return;
  await ctx.route(/\.supabase\.co\//, (route) => {
    const r = route.request();
    const motivo = motivoCorte(r.method(), r.url());
    if (!motivo) return route.continue();
    anotarCorte(motivo);
    return route.abort('blockedbyclient');
  });
}

module.exports = { ACTIVO, LECTURA, revisarCuenta, motivoCorte, exigir, vigilar, cortes };
