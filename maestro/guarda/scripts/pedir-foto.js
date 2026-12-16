// Pide una foto a la guarda de prueba como el administrador de la empresa de PRUEBA (igual que su pantalla "Pedir foto").
// Variables: E2E_PASSWORD (secreto de GitHub). La clave "publishable" y el sitio son públicos por diseño (ver e2e/api.js).
const base = 'https://tkjgavqmiyinhnvvckvo.supabase.co';
const key = 'sb_publishable_MvO7khKCreAcn5rCNVOPOw_4bneumYx';
const sitioA = 'b7ceab2d-c350-43a2-ac98-d08eaa755104';
const login = http.post(base + '/auth/v1/token?grant_type=password', {
  headers: { apikey: key, 'content-type': 'application/json' },
  body: JSON.stringify({ email: 'claude.prueba@example.com', password: E2E_PASSWORD }),
});
if (!login.ok) throw new Error('No entró el administrador de prueba: ' + login.status);
const token = json(login.body).access_token;
const r = http.post(base + '/rest/v1/rpc/photo_request', {
  headers: { apikey: key, authorization: 'Bearer ' + token, 'content-type': 'application/json' },
  body: JSON.stringify({ p_site: sitioA, p_note: 'Prueba Maestro: foto de la puerta', p_minutes: 20 }),
});
if (!r.ok) throw new Error('No se pudo pedir la foto: ' + r.status + ' ' + String(r.body).slice(0, 200));
