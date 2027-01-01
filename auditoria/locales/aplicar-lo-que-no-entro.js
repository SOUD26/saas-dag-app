// modo: simular
// Caso C33 de docs/disenos/aplicar-lo-que-no-entro.md, en la web con los tres roles: un guarda trabajó sin internet en un sitio donde
// nadie le cargó el turno. El supervisor lo ve y no puede cargar el turno, administración lo carga, el supervisor aplica y administración
// lee en el turno que se inició sin asignación y quién lo aplicó. Al final, administración deja uno sin aplicar con su motivo.
// Lo del guarda entra por `note_send`, la misma puerta que usará su teléfono.
module.exports = async (aud) => {
  const { GEO, uuid, dormir, persona, paso, guarda, sitio, alertas, limpiar, soltarTelefonos, pantalla, resultados } = require('../pendientes')(aud);
  const { ui } = aud;
  const admin = persona('company_admin'), supervisor = persona('supervisor');
  const gb = guarda(2);
  await gb.preparar(admin);
  const yoSup = await supervisor.ya(), yoAdm = await admin.ya();
  const SITIO = 'PRUEBA Aplicar', nombre = gb.nombre.split(' ')[0];
  const S = await sitio(admin, SITIO, ['Garita principal'], [gb.id], [yoSup.id]);
  const garita = S.puesto('Garita principal');
  const corta = (t) => t.replace(/\s+/g, ' ');
  const mal = (texto, t) => Object.assign(new Error(texto), { screen: t });
  const lee = async (p, frase) => { for (let i = 0; i < 15; i++) { if (corta(await ui.text(p)).includes(frase)) return frase; await dormir(700); } throw mal(`${p.role} no lee "${frase}"`, await ui.text(p)); };
  const noLee = async (p, frase) => { const t = await ui.text(p); if (corta(t).includes(frase)) throw mal(`${p.role} todavía lee "${frase}"`, t); };
  const boton = (p, texto) => p.page.getByRole('button', { name: texto, exact: true });
  // Con cuánto atraso lo hizo, contado por el teléfono, que no se reinició.
  const manda = (id, clase, datos, minutos) => gb.rpc('note_send', { p_id: id, p_kind: clase, p_data: datos, p_said: new Date(Date.now() - minutos * 60e3).toISOString(), p_clock: { age_s: minutos * 60 }, p_key: null, p_owner: null });
  const inicio = uuid(), recepcion = uuid(), novedad = uuid();
  const enTurno = async () => (await admin.get(`post_handovers?site_id=eq.${S.id}&select=id,actor_id,kind,happened_at`));
  const avisos = async () => (await alertas(admin, S, '&case_state=neq.closed')).map((a) => a.title).filter((x) => x.includes(gb.nombre));
  try {
    await paso('A33a Lo que anotó sin internet y sin turno llega, no se pierde, no mueve el puesto y solo suena la naranja de siempre', [], async () => {
      const r = [
        await manda(inicio, 'verification', { p_client_id: inicio, p_site_id: S.id, p_kind: 'shift_start', p_method: 'password_fallback', p_lat: GEO.lat, p_lng: GEO.lng, p_accuracy_m: 8, p_fallback_reason: 'reconocimiento facial no instalado', p_phone_key: gb.telefono, _label: 'Inicio de turno' }, 180),
        await manda(recepcion, 'handover', { p_client_id: recepcion, p_post_id: garita, p_kind: 'reception', p_items: [], p_orders_seen: true, p_phone_key: gb.telefono, _label: 'Relevo' }, 175),
        await manda(novedad, 'log', { p_id: novedad, p_site_id: S.id, p_post_id: garita, p_category: 'novedad', p_body: 'La puerta quedó abierta', p_device_id: null, _label: 'Novedad', _site: S.id }, 60),
      ].map((x) => x.answer);
      if (r.slice(0, 2).join() !== 'por_revisar,por_revisar') throw new Error(`el inicio y la recepción debían quedar por revisar: ${JSON.stringify(r)}`);
      if ((await enTurno()).length) throw new Error('se movió el puesto sin que nadie lo aplicara');
      // Con "inicio estricto" encendido, recibir sin haber iniciado ya avisaba "No se guardó": sigue igual, y se quita sola al aplicar.
      const suenan = await avisos();
      if (suenan.join() !== `No se guardó: Relevo de ${gb.nombre}`) throw new Error(`alertas que nacieron: ${suenan.join(' | ') || 'ninguna'}`);
      return JSON.stringify(r);
    });
    const cuantos = await supervisor.rpc('notes_review_count', { p_company: null });
    const sup = await aud.entrar('supervisor'), adm = await aud.entrar('company_admin');
    const abrir = async (p) => { await pantalla(p, p === adm ? /^Panel/ : /Inicio/); await ui.tapText(p, /Registros por revisar: \d+/, { wait: 3500 }); };

    await paso('A33b El supervisor ve la fila en su inicio, lee qué corregir y no tiene cómo cargar el turno', [sup], async () => {
      await pantalla(sup, /Inicio/); await lee(sup, `Registros por revisar: ${cuantos}`);
      await aud.captura(sup, 'A33b-inicio-supervisor');
      await abrir(sup);
      await lee(sup, `${nombre} en ${SITIO}. ${cuantos} registros`);
      await lee(sup, `No tiene turnos asignados en ${SITIO}.`);
      const t = corta(await ui.text(sup)).match(/Pídale a la administración[^.]*\./);
      if (!t) throw mal('no le dice a quién pedirle el turno', await ui.text(sup));
      if (await boton(sup, 'Cargar su turno').count()) throw new Error('el supervisor tiene el botón de cargar el turno');
      if (await boton(sup, 'Dejarlo sin aplicar').count()) throw new Error('el supervisor tiene el botón de dejarlo sin aplicar');
      return t[0];
    });
    await paso('A33c Si el supervisor aplica antes de corregir la causa, no entra nada y se lo dice', [sup], async () => {
      await ui.tap(sup, `Aplicar los ${cuantos}`, { wait: 1500 }); await lee(sup, `Van a entrar ${cuantos} registros a nombre de ${nombre}`);
      await ui.tap(sup, /^Aplicar$/, { wait: 4000 });
      await lee(sup, 'Todavía no pueden entrar');
      if ((await enTurno()).length) throw new Error('entró sin turno');
    });
    await paso('A33d Administración carga el turno desde la misma lista, con el guarda, el sitio y la hora ya puestos', [adm], async () => {
      await abrir(adm);
      await ui.tap(adm, /^Cargar su turno$/, { wait: 3500 });
      await lee(adm, gb.nombre); await lee(adm, SITIO);
      await aud.captura(adm, 'A33d-cargar-su-turno');
      await ui.tap(adm, /^Guardar$/, { wait: 4000 });
      const t = await admin.get(`shifts?site_id=eq.${S.id}&guard_id=eq.${gb.id}&cancelled=eq.false&select=id,post_id,starts_at,ends_at`);
      if (t.length !== 1) throw mal(`debía quedar un turno y hay ${t.length}`, await ui.text(adm));
      if ((await enTurno()).length) throw new Error('entró solo, sin que nadie tocara Aplicar');
      return `${t[0].starts_at} a ${t[0].ends_at}`;
    });
    await paso('A33e El supervisor aplica: entran todos con su hora y la fila desaparece de su inicio', [sup], async () => {
      await abrir(sup);
      await ui.tap(sup, `Aplicar los ${cuantos}`, { wait: 1500 }); await ui.tap(sup, /^Aplicar$/, { wait: 6000 });
      await lee(sup, `Listo. Los ${cuantos} registros de ${nombre} ya están guardados.`);
      await aud.captura(sup, 'A33e-listo');
      const h = await enTurno(), atraso = h[0] && (Date.now() - new Date(h[0].happened_at).getTime()) / 60e3;
      if (h.length !== 1 || h[0].actor_id !== gb.id || atraso < 174 || atraso > 200) throw new Error(`la recepción no quedó con su persona y su hora: ${JSON.stringify(h)}`);
      const quedan = await avisos();
      if (quedan.some((x) => /^No se guardó/.test(x))) throw new Error(`el aviso no se quitó al aplicar: ${quedan.join(' | ')}`);
      await pantalla(sup, /Inicio/); await dormir(2500); await noLee(sup, 'Registros por revisar');
      return `recepción de hace ${Math.round(atraso)} min, a nombre de ${gb.nombre}`;
    });
    await paso('A33f Administración lee en el detalle del turno que se inició sin asignación y quién lo aplicó', [adm], async () => {
      await pantalla(adm, /^Turnos/);
      await ui.tapText(adm, new RegExp(gb.nombre), { wait: 3500 });
      await lee(adm, `Inicio sin asignación. Lo aplicó ${yoSup.nombre}`);
    });
    await paso('A33g Uno que nunca va a entrar: solo administración lo deja sin aplicar, con motivo, y queda en Resueltos', [adm], async () => {
      const otro = uuid();
      const r = await manda(otro, 'handover', { p_client_id: otro, p_post_id: uuid(), p_kind: 'reception', p_items: [], p_orders_seen: true, p_phone_key: gb.telefono, _label: 'Relevo' }, 50);
      if (r.answer !== 'por_revisar') throw new Error(`debía quedar por revisar: ${JSON.stringify(r)}`);
      await abrir(adm);
      await ui.tap(adm, /^Dejarlo sin aplicar$/, { wait: 1500 });
      await adm.page.getByRole('textbox', { name: /Por qué no se aplica/ }).click(); await adm.page.waitForTimeout(800);
      await adm.page.keyboard.type('Ese puesto no existe', { delay: 25 });
      await ui.tap(adm, /^Dejar sin aplicar$/, { wait: 3500 });
      await lee(adm, 'Quedó sin aplicar. Está en Resueltos, con su motivo.');
      await ui.tapText(adm, /^Resueltos$/, { wait: 3000 });
      await lee(adm, `${yoAdm.nombre} lo dejó sin aplicar`); await lee(adm, 'Motivo: Ese puesto no existe');
    });
  } finally {
    await limpiar(admin, S, [gb]).catch((e) => aud.anota(`  - limpieza: ${String(e.message).slice(0, 150)}`));
    await soltarTelefonos(admin, [gb]);
  }
  const malos = resultados.filter((r) => !r.bien).length;
  aud.anota(`\n**${resultados.length - malos} bien, ${malos} mal.**`);
  if (malos) process.exitCode = 1;
};
