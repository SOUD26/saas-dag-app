// Ayudas para hablar con Supabase como cada rol (la misma puerta que usa la app).
// La clave "publishable" es pública por diseño; la contraseña viene del secreto E2E_PASSWORD.
const URL_ = 'https://tkjgavqmiyinhnvvckvo.supabase.co';
const KEY = 'sb_publishable_MvO7khKCreAcn5rCNVOPOw_4bneumYx';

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

function password() {
  const p = process.env.E2E_PASSWORD;
  if (!p) throw new Error('Falta el secreto E2E_PASSWORD');
  return p;
}

async function http(path, { method = 'GET', token, body, headers = {} } = {}) {
  const r = await fetch(URL_ + path, {
    method,
    headers: { apikey: KEY, 'content-type': 'application/json', ...(token ? { authorization: 'Bearer ' + token } : {}), ...headers },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  const text = await r.text();
  let json; try { json = text ? JSON.parse(text) : null; } catch { json = text; }
  if (!r.ok) { const e = new Error(`${method} ${path} -> ${r.status} ${text.slice(0, 300)}`); e.status = r.status; e.body = json; throw e; }
  return json;
}

async function login(email) {
  // El servicio de acceso de Supabase a veces responde 5xx un instante (504): se reintenta.
  let last;
  for (let i = 0; i < 4; i++) {
    try {
      const j = await http('/auth/v1/token?grant_type=password', { method: 'POST', body: { email, password: password() } });
      return { token: j.access_token, id: j.user.id };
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
  if (!who[role]) {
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

module.exports = { URL_, KEY, COMPANY, SITE, GUARD_USER, EMAILS, password, http, login, as, rpc, rest, uuid, sleep, companyCode };
