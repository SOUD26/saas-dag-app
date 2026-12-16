// Pide una foto al guarda de prueba como el administrador de la empresa de PRUEBA (igual que su pantalla "Pedir foto").
const { rpc } = require('../e2e/api');
const SITIO_A = 'b7ceab2d-c350-43a2-ac98-d08eaa755104';
rpc('admin', 'photo_request', { p_site: SITIO_A, p_place: 'Puerta principal', p_note: 'Prueba Maestro: foto de la puerta', p_minutes: 20 })
  .then((id) => console.log('foto pedida', JSON.stringify(id)))
  .catch((e) => { console.error('No se pudo pedir la foto:', e.message); process.exit(1); });
