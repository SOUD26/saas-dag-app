// modo: simular
// En el emulador: PR 206 pasos 2-6 (llegada con QR en un sitio sin GPS). La cámara trasera del teléfono es una cámara
// virtual (v4l2loopback) que muestra /tmp/camara/ahora.png: cambiar ese archivo es ponerle otro QR delante.
module.exports = async (aud) => {
  const { execFileSync } = require('child_process');
  const fs = require('fs');
  const { GEO, dormir, persona, esperar, paso, guarda, sitio, alertas, pantalla, resultados } = require('../pendientes')(aud);
  const t = require('../telefono')(aud);
  const { ui } = aud;
  const admin = persona('company_admin'), supervisor = persona('supervisor');
  execFileSync('psql', [process.env.E2E_DB_URL, '-q', '-v', 'ON_ERROR_STOP=1', '-c', 'update public.companies set phones_required = false']);
  const ga = guarda(1), idSup = (await supervisor.ya()).id, yo = await ga.ya();
  const S = await sitio(admin, 'PRUEBA Pendientes', ['Garita principal'], [yo.id], [idSup]);
  for (const x of await admin.get('sites?name=in.("PRUEBA Sitio A","PRUEBA Sitio B")&select=id')) {
    await admin.rpc('set_site_supervisors', { p_site: x.id, p_supervisor_ids: [] }); await admin.rpc('set_site_guards', { p_site: x.id, p_items: [] });
  }
  const frente = (texto) => { // lo que ve la cámara
    if (texto) {
      // El mismo QR seis veces: el teléfono recorta la imagen a su manera y así siempre queda uno entero a la vista.
      execFileSync('qrencode', ['-o', '/tmp/camara/qr.png', '-s', '12', '-m', '4', '-l', 'M', texto]);
      execFileSync('ffmpeg', ['-v', 'error', '-y', '-loop', '1', '-i', '/tmp/camara/qr.png', '-vf', 'scale=360:360:flags=neighbor,format=rgb24,tile=3x2,pad=1280:720:(ow-iw)/2:0:white', '-frames:v', '1', '/tmp/camara/nuevo.png']);
    } else fs.copyFileSync('/tmp/camara/pared.png', '/tmp/camara/nuevo.png');
    fs.renameSync('/tmp/camara/nuevo.png', '/tmp/camara/ahora.png');
  };
  const roja = async () => (await alertas(admin, S, '&case_state=neq.closed')).find((a) => a.title === 'Puesto sin guarda' && a.color === 'rojo' && !a.review_pending && !a.resolved_at);
  const activa = async () => (await supervisor.rpc('my_cover_active', {}))[0];
  const adm = await aud.entrar('company_admin');
  for (const k of ['gps', 'outside']) await admin.rpc('set_site_alert_timing', { p_site: S.id, p_kind: k, p_orange_s: null, p_red_s: null, p_enabled: false, p_note: 'Prueba de Claude: sin señal' });
  await admin.rpc('site_entry_qr_new', { p_site: S.id });
  const { code } = await admin.rpc('site_entry_qr', { p_site: S.id });
  const ENTRADA = `DAGE1:${code}`;
  const { company_id } = await admin.ya();
  await admin.post('shifts', { company_id, site_id: S.id, guard_id: yo.id, post_id: S.puesto('Garita principal'), notes: 'Prueba de Claude', starts_at: new Date(Date.now() - 5 * 60e3).toISOString(), ends_at: new Date(Date.now() + 7 * 3600e3).toISOString() });
  await t.instalar('build/app/outputs/flutter-apk/app-release.apk');
  t.gps.prendido(false); frente(null);
  aud.anota(`  - cámaras del teléfono: ${t.sh('dumpsys media.camera | grep -E "Number of camera devices|Facing" | head -5').replace(/\s+/g, ' ')}`);

  let inicio;
  await paso('206-2a GPS apagado: el inicio avisa del QR y "Recibir Garita principal" abre la cámara', [], async () => {
    t.entrar(yo.email); t.ver('para iniciar turno se escanea el QR de la entrada', 60); t.foto('206-2a-aviso');
    t.tocar('Recibir Garita principal', true); t.ver('Apunte la cámara al QR de la entrada', 60); await dormir(4000); t.foto('206-2a-camara');
  });
  await paso('206-2b Un QR de ronda lo rechaza', [], async () => {
    frente('DAG1:11111111-2222-4333-8444-555555555555'); await dormir(3000); t.foto('206-2b-camara'); t.ver('Este QR no es el de la entrada de este sitio', 60); t.foto('206-2b-rechazado');
    frente(null); t.maestro('- tapOn: "(?i)(aceptar|entendido|listo|ok|continuar)"', { callado: true }); t.ver('Apunte la cámara al QR de la entrada', 60);
  });
  await paso('206-2c El QR de la entrada inicia el turno', [], async () => {
    frente(ENTRADA); await dormir(8000); t.foto('206-2c-leido');
    t.maestro(`
- repeat:
    while: { notVisible: "(?s).*En turno.*" }
    times: 20
    commands:
      - runFlow: { when: { visible: "Entendido, las cumpliré" }, commands: [ { tapOn: "Entendido, las cumpliré" } ] }
      - runFlow: { when: { visible: "Recibir el puesto" }, commands: [ { tapOn: "Recibir el puesto" } ] }
      - runFlow: { when: { visible: "Aceptar" }, commands: [ { tapOn: "Aceptar" } ] }
- extendedWaitUntil: { visible: "(?s).*En turno.*", timeout: 30000 }`);
    inicio = Date.now(); t.foto('206-2c-en-turno'); frente(null);
  });
  await paso('206-3 A los 11 min no hay ninguna roja por ubicación, y el turno dice "llegó con QR"', [adm], async () => {
    if (!inicio) throw new Error('el turno no se inició');
    await dormir(Math.max(0, inicio + 11 * 60e3 - Date.now()));
    const r = (await alertas(admin, S, '&case_state=neq.closed')).filter((a) => a.color === 'rojo'); if (r.length) throw new Error(JSON.stringify(r));
    await pantalla(adm, /Turnos/); await ui.tapText(adm, new RegExp(yo.nombre), { wait: 5000 });
    return (await ui.see(adm, /[^\n]*llegó con QR[^\n]*/, { timeout: 30000 })).match(/[^\n]*llegó con QR[^\n]*/)[0];
  });

  // ---- Supervisor que cubre ----
  const reabrir = async () => {
    t.sh(`am force-stop ${t.APP}`); t.abrir(); await dormir(12000);
    t.maestro(`- runFlow: { when: { visible: "Preparar este teléfono" }, commands: [ { scrollUntilVisible: { element: "Continuar de todos modos" } }, { tapOn: "Continuar de todos modos" } ] }`, { callado: true });
    await dormir(3000);
  };
  let botonEnLaAlerta;
  const cubrir = async () => {
    botonEnLaAlerta = undefined; await esperar('hay una roja', roja, { max: 720 }); await reabrir();
    t.maestro(`
- tapOn: "(?s)Alertas.*"
- extendedWaitUntil: { visible: "(?s).*Puesto sin guarda.*", timeout: 60000 }
- tapOn: "(?s).*Puesto sin guarda.*"
- extendedWaitUntil: { visible: "Voy a cubrir|Ir al sitio a corregirlo", timeout: 60000 }`);
    t.foto('cubrir-la-alerta'); botonEnLaAlerta = /Voy a cubrir/.test(t.texto());
    // Sin ese botón (alerta sin guarda) el otro camino es la ficha del sitio: "Cubrir turno".
    t.maestro(`${botonEnLaAlerta ? '- tapOn: "Voy a cubrir"' : '- tapOn: "Ir al sitio a corregirlo"\n- scrollUntilVisible: { element: "Cubrir turno", timeout: 60000 }\n- tapOn: "Cubrir turno"'}
- extendedWaitUntil: { visible: "(?s).*En cuántos minutos llega al sitio.*", timeout: 30000 }
- tapOn: "(?i).*(motivo|nota).*"
- inputText: "Prueba de Claude voy"
- hideKeyboard`);
    t.foto('cubrir-antes-de-guardar'); t.maestro('- tapOn: { text: "Guardar", retryTapIfNoChange: false }'); t.foto('cubrir-despues-de-guardar');
    t.maestro('- extendedWaitUntil: { notVisible: "Guardar", timeout: 30000 }');
    await esperar('queda en camino', async () => (await supervisor.rpc('my_cover_pending', {})).length > 0, { max: 30 });
    await reabrir(); t.ver('Escanear QR de la entrada', 60);
  };
  const meVoy = async () => { if (await activa()) t.maestro('- tapOn: "Me voy"\n- extendedWaitUntil: { visible: "¿Deja el puesto?", timeout: 15000 }\n- tapOn: "Me voy"'); };
  await paso('206-4 Supervisor: "Voy a cubrir" y "Escanear QR de la entrada": queda cubriendo', [], async () => {
    const v = await admin.rpc('duty_close_preview', { p_site: S.id, p_guard: yo.id });
    if (v) await admin.rpc('duty_close_by_admin', { p_reception: v.reception_id, p_reason: 'Prueba de Claude: se fue sin entregar' });
    t.entrar((await supervisor.ya()).email); await dormir(5000); await cubrir(); t.foto('206-4-boton-qr');
    frente(ENTRADA); t.tocar('Escanear QR de la entrada', true); t.ver('Está cubriendo Garita principal', 90); t.foto('206-4-cubriendo'); frente(null);
  });
  await paso('206-5 En modo avión el escaneo queda guardado y al volver la señal sale solo, con la hora del escaneo', [adm], async () => {
    await meVoy(); await cubrir(); await t.red.avion(false); frente(ENTRADA);
    t.tocar('Escanear QR de la entrada', true); t.ver('Su llegada está guardada en este teléfono con su hora', 120); const cuando = Date.now(); t.foto('206-5-guardada'); frente(null);
    if (await activa()) throw new Error('el servidor ya lo cuenta sin señal');
    await dormir(4 * 60e3); await t.red.normal(); await esperar('la llegada sale sola', activa, { max: 180 }); t.ver('Está cubriendo Garita principal', 90); t.foto('206-5-salio-sola');
    const [u] = await admin.rpc('site_entry_scans', { p_site: S.id }); const dif = Math.abs(new Date(u.at) - cuando) / 1000;
    if (dif > 90) throw new Error(`la hora guardada no es la del escaneo: ${JSON.stringify(u)}`);
    return `hora del escaneo ${u.at}, recibida ${u.received_at}`;
  });
  await paso('Contrato de turnos, "Voy a cubrir" desde la alerta de ese puesto: también cuando quien se fue era el que cubría', [], async () => {
    if (botonEnLaAlerta === undefined) throw new Error('no se llegó a abrir la alerta');
    if (!botonEnLaAlerta) throw new Error('la alerta no trae el botón "Voy a cubrir" (captura cubrir-la-alerta); solo se puede desde la ficha del sitio');
  });
  await paso('206-6 "No puedo leer el QR" con foto: la llegada vale y al administrador le llega una naranja con la foto', [adm], async () => {
    await meVoy(); await cubrir(); t.tocar('Escanear QR de la entrada', true); t.tocar('No puedo leer el QR', true);
    t.ver('¿No se puede leer el QR\\?', 30); t.foto('206-6-pregunta'); t.tocar('Tomar la foto', true); await dormir(6000); t.tomarFoto();
    t.ver('Está cubriendo Garita principal', 120); t.foto('206-6-cubriendo');
    const a = await esperar('la naranja', async () => (await alertas(admin, S, '&case_state=neq.closed')).find((x) => x.title === 'Llegó sin leer el QR'), { max: 60 });
    if (a.severity !== 'orange') throw new Error(`salió ${a.severity}`);
    await pantalla(adm, /Alertas/); await ui.see(adm, /Llegó sin leer el QR/, { timeout: 30000 }); await ui.tapText(adm, /Llegó sin leer el QR/, { wait: 6000 });
    return a.detail;
  });
  const malos = resultados.filter((r) => !r.bien).length;
  aud.anota(`\n**${resultados.length - malos} bien, ${malos} mal.**`);
  if (malos) process.exitCode = 1;
};
