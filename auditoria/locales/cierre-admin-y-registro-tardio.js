// modo: simular
// El administrador cierra el turno de un guarda que estaba sin señal. Lo que ese teléfono había guardado ANTES del cierre
// (un cambio de puesto o una recepción) llega después. No puede devolverle el turno ni el puesto: el cierre manda.
// Visto primero en el emulador (paso 218-6); aquí se repite por la misma puerta del servidor, sin teléfono.
module.exports = async (aud) => {
  aud.anota('**FALLA CONOCIDA (F1): Tardío-1 y Tardío-2 fallan hasta que entre el arreglo "manda el cierre del administrador" (decidido por Isaac el 23 dic). No es un chequeo obligatorio.**');
  const { uuid, dormir, persona, paso, guarda, sitio, alertas, limpiar, soltarTelefonos, pantalla, resultados } = require('../pendientes')(aud);
  const { ui } = aud;
  const admin = persona('company_admin'), supervisor = persona('supervisor');
  const ga = guarda(1), gb = guarda(2);
  for (const g of [ga, gb]) await g.preparar(admin);
  const yoSup = await supervisor.ya();
  const S = await sitio(admin, 'PRUEBA Pendientes', ['Garita principal', 'Portón'], [ga.id, gb.id], [yoSup.id]);
  const garita = S.puesto('Garita principal'), porton = S.puesto('Portón');
  const nombre = (id) => (id === garita ? 'Garita principal' : 'Portón');
  const quien = async () => { const o = {}; for (const r of await gb.rpc('post_occupancy', { p_site: S.id })) o[nombre(r.post_id)] = (r.guards || []).map((g) => g.name).join(' + ') || 'nadie'; return o; };
  const cerrarTurno = async (g, motivo) => {
    const v = await admin.rpc('duty_close_preview', { p_site: S.id, p_guard: g.id });
    if (!v) throw new Error('el administrador no halló el turno abierto del guarda');
    await admin.rpc('duty_close_by_admin', { p_reception: v.reception_id, p_reason: motivo });
  };
  const rojas = async () => (await alertas(admin, S, '&case_state=neq.closed')).filter((a) => a.severity === 'red' && !a.reviewed_at && !a.resolved_at).map((a) => `${a.title}`);
  try {
    const adm = await aud.entrar('company_admin');
    const caso = async (clave, titulo, tardio) => paso(titulo, [adm], async () => {
      await ga.iniciar(S.id); await ga.puesto(garita); await ga.conSenal();
      await dormir(20e3); ga.sinSenal();
      const toque = new Date().toISOString();           // lo que el guarda tocó sin señal
      await dormir(40e3);
      await cerrarTurno(ga, `Prueba de Claude: cierre con un registro en camino (${clave})`);
      const tras = await quien(), rojasTras = await rojas();
      await dormir(20e3);
      const r = await tardio(toque).then((x) => `aceptado ${JSON.stringify(x).slice(0, 160)}`, (e) => `rechazado: ${String(e.message).slice(0, 200)}`);
      await dormir(15e3);
      const o = await quien(), rojasDespues = await rojas();
      await pantalla(adm, /^Sitios/); await ui.tapText(adm, /PRUEBA Pendientes/, { wait: 6000 });
      const t = await ui.text(adm);
      aud.anota(`  - ${clave}: tras el cierre ${JSON.stringify(tras)}, rojas ${JSON.stringify(rojasTras)} · el registro tardío fue ${r} · después ${JSON.stringify(o)}, rojas ${JSON.stringify(rojasDespues)}`);
      const volvio = Object.values(o).some((x) => x.includes(ga.nombre));
      if (volvio) { await cerrarTurno(ga, 'Prueba de Claude: limpieza del caso').catch(() => {}); throw Object.assign(new Error(`el registro guardado antes del cierre le devolvió un puesto al guarda que el administrador sacó: ${JSON.stringify(o)} (${r})`), { screen: t }); }
      return `${JSON.stringify(o)} · ${r}`;
    });
    await caso('cambio de puesto', 'Tardío-1 Cambio de puesto (Garita a Portón) tocado sin señal ANTES de que el administrador cierre el turno, que llega después: el guarda no vuelve a tener puesto',
      (toque) => ga.rpc('rotate_post', { p_client_id: uuid(), p_from_post: garita, p_from_items: [], p_to_post: porton, p_to_items: [], p_orders_seen: true, p_shift_id: null, p_lat: null, p_lng: null, p_happened_at: toque }));
    await caso('recepción', 'Tardío-2 Recepción de otro puesto (Portón) tocada sin señal ANTES del cierre, que llega después: el guarda no vuelve a tener puesto',
      (toque) => ga.rpc('record_handover', { p_client_id: uuid(), p_post_id: porton, p_kind: 'reception', p_items: [], p_phone_key: ga.telefono, p_happened_at: toque }));
    await caso('entrega', 'Tardío-3 (control, R15) Entrega tocada sin señal ANTES del cierre, que llega después: solo se anota y el guarda sigue fuera',
      (toque) => ga.rpc('record_handover', { p_client_id: uuid(), p_post_id: garita, p_kind: 'delivery', p_items: [], p_phone_key: ga.telefono, p_happened_at: toque }));
  } finally {
    await limpiar(admin, S, [ga, gb]).catch((e) => aud.anota(`  - limpieza: ${String(e.message).slice(0, 150)}`));
    await soltarTelefonos(admin, [ga, gb]);
  }
  const malos = resultados.filter((r) => !r.bien).length;
  aud.anota(`\n**${resultados.length - malos} bien, ${malos} mal.**`);
  if (malos) process.exitCode = 1;
};
