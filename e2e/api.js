// Ayudas para hablar con Supabase como cada rol (la misma puerta que usa la app).
// Estas pruebas ESCRIBEN datos (turnos, pánicos, casos): corren SOLO contra el STAGING (Isaac, 2026-12-19).
// Dos simulacros a la vez saturaron la base real y un pánico real habría recibido error.
// La dirección y la llave pública llegan del flujo de GitHub (E2E_SUPABASE_URL / E2E_SUPABASE_KEY);
// la contraseña, del secreto E2E_PASSWORD (en el CI = STAGING_TEST_PASSWORD).
const REAL_REF = 'tkjgavqmiyinhnvvckvo';
const URL_ = process.env.E2E_SUPABASE_URL || 'https://vculwfdymwjfekrhwiwj.supabase.co';
const KEY = process.env.E2E_SUPABASE_KEY || '';
const candado = require('./candado-auditoria');
if (URL_.includes(REAL_REF)) throw new Error('Las pruebas de punta a punta no corren contra la base REAL: usar el staging.');

const EMAILS = {
  admin: 'claude.prueba@example.com',
  supervisor: 'claude.supervisor@example.com',
  monitoreo: 'claude.monitoreo@example.com',
  cliente: 'claude.cliente@example.com',
  condomino: 'claude.condomino@example.com',
};
// Empresa de prueba: NUNCA se usa otra.
const COMPANY = '969fe61c-7167-4dab-b902-1d6c5cb23841';
const SITE = '95cafbd7-8e09-4a7d-a210-52185cd5c954'; // "PRUEBA Sitio B": solo para el simulacro
const GUARD_USER = 'e2eguarda';

// Solo se permite la web de staging o la web local del PR (compilada contra staging). Cualquier otra
// (saas-dag.pages.dev, front.saas-dag.pages.dev...) habla con la base real: lo que se haga en pantalla se escribiría ahí.
function webDePrueba(url) {
  if (!/^(https:\/\/saas-dag-staging\.pages\.dev|http:\/\/(localhost|127\.0\.0\.1)(:\d+)?)(\/|$)/.test(url)) {
    throw new Error(`Las pruebas solo abren la web de staging o la local, no ${url}`);
  }
  return url;
}

function key() {
  if (!KEY) throw new Error('Falta E2E_SUPABASE_KEY (llave pública del staging, secreto STAGING_SUPABASE_ANON_KEY)');
  return KEY;
}

// En la auditoría la clave se saca del entorno al cargar: un guion que vuelque variables al informe no la ve.
const PW = process.env.E2E_PASSWORD;
if (candado.ACTIVO) delete process.env.E2E_PASSWORD;
function password() {
  const p = PW;
  if (!p) throw new Error('Falta el secreto E2E_PASSWORD');
  return p;
}

// Toda llamada tiene límite de tiempo: sin él, un staging colgado dejaba la prueba esperando media hora en silencio
// (2026-12-21, paso 5 del PR 175) y el trabajo moría por el tope de 40 min sin decir qué llamada era.
const LIMITE_MS = 45000;
const lentas = []; // llamadas que tardaron más de 8 s o fallaron por tiempo: el simulacro las imprime al fallar

async function http(path, { method = 'GET', token, body, headers = {} } = {}) {
  candado.exigir(method, URL_ + path); // flujo auditoria-staging: lista cerrada y modo lectura (no hace nada fuera de él)
  const t0 = Date.now();
  let r, text;
  try {
    // Una conexión por llamada. Los pasos del emulador bloquean Node varios minutos (spawnSync); el servidor cierra mientras tanto la
    // conexión guardada, Node no se entera y la llamada siguiente moría con "fetch failed" (2026-12-23, 201-A1 y 201-B).
    r = await fetch(URL_ + path, {
      method,
      headers: { apikey: key(), connection: 'close', 'content-type': 'application/json', ...(token ? { authorization: 'Bearer ' + token } : {}), ...headers },
      body: body === undefined ? undefined : JSON.stringify(body),
      signal: AbortSignal.timeout(LIMITE_MS),
    });
    text = await r.text();
  } catch (e) {
    if (e && (e.name === 'TimeoutError' || e.name === 'AbortError')) {
      lentas.push(`${new Date().toISOString().slice(11, 19)} ${method} ${path.slice(0, 80)} sin respuesta en ${LIMITE_MS / 1000} s`);
      const err = new Error(`${method} ${path} -> sin respuesta en ${LIMITE_MS / 1000} s (staging colgado)`);
      err.status = 599; // se trata como fallo del servidor: el acceso lo reintenta
      throw err;
    }
    throw e;
  }
  if (Date.now() - t0 > 8000) lentas.push(`${new Date().toISOString().slice(11, 19)} ${method} ${path.slice(0, 80)} tardó ${Math.round((Date.now() - t0) / 1000)} s (${r.status})`);
  let json; try { json = text ? JSON.parse(text) : null; } catch { json = text; }
  if (!r.ok) { const e = new Error(`${method} ${path} -> ${r.status} ${text.slice(0, 300)}`); e.status = r.status; e.body = json; throw e; }
  return json;
}

async function login(email) {
  candado.revisarCuenta(email); // flujo auditoria-staging: solo cuentas de las empresas permitidas
  // El servicio de acceso de Supabase a veces responde 5xx un instante (504): se reintenta.
  let last;
  for (let i = 0; i < 4; i++) {
    try {
      const j = await http('/auth/v1/token?grant_type=password', { method: 'POST', body: { email, password: password() } });
      // Vence en expires_in s (en staging 5 min): `as` vuelve a entrar antes de que venza.
      return { token: j.access_token, id: j.user.id, until: Date.now() + (j.expires_in || 3600) * 1000 - 60e3 };
    } catch (e) {
      last = e;
      if (!(e.status >= 500)) throw e;
      await sleep(3000 * (i + 1));
    }
  }
  throw last;
}

const who = {};
async function as(role) {
  if (!who[role] || who[role].until < Date.now()) {
    const email = role === 'guard' ? `${GUARD_USER}@${await companyCode()}.guardas.invalid` : EMAILS[role];
    who[role] = await login(email);
  }
  return who[role];
}
let _code;
async function companyCode() {
  if (_code) return _code;
  const a = await login(EMAILS.admin);
  who.admin = a;
  const r = await http(`/rest/v1/companies?id=eq.${COMPANY}&select=code`, { token: a.token });
  _code = String(r[0].code).toLowerCase();
  return _code;
}

async function rpc(role, fn, params = {}) {
  const u = await as(role);
  return http(`/rest/v1/rpc/${fn}`, { method: 'POST', token: u.token, body: params });
}
async function rest(role, path, opts = {}) {
  const u = await as(role);
  return http(`/rest/v1/${path}`, { ...opts, token: u.token, headers: { prefer: 'return=representation', ...(opts.headers || {}) } });
}
const uuid = () => crypto.randomUUID();
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

module.exports = { lentas, URL_, KEY, webDePrueba, COMPANY, SITE, GUARD_USER, EMAILS, password, http, login, as, rpc, rest, uuid, sleep, companyCode };
