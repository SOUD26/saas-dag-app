// modo: simular
// PR 221 en la web, con tiempos reales: quién se entera cuando mandan a un guarda a cubrir, "Ya no vaya" si el relevo recibe
// antes, "ya tiene guarda" si había llegado, quien recibe sin tocar "Llegué", y el puesto de dos. Cada caso sigue hasta que la
// roja vuelve a sonar. El guarda va por la misma puerta que su teléfono; lo que VE en él, en auditoria/emulador/pr221-*.
// Los avisos se miran en la cola de envío (que suenen con la pantalla bloqueada solo se ve en un teléfono de verdad).
module.exports = async (aud) => {
  const { execFileSync } = require('child_process');
  const { GEO, dormir, persona, esperar, paso, guarda, sitio, alertas, limpiar, soltarTelefonos, atrasarRecepcion, pantalla, resultados } = require('../pendientes')(aud);
  const { ui } = aud;
  const admin = persona('company_admin'), supervisor = persona('supervisor'), monitoreo = persona('monitoreo');
  const ga = guarda(1), gb = guarda(2), gc = guarda(3);
  for (const g of [ga, gb, gc]) await g.preparar(admin);
  const yoSup = await supervisor.ya(), yoMon = await monitoreo.ya(), yoAdm = await admin.ya();
  const S = await sitio(admin, 'PRUEBA Pendientes', ['Garita principal', 'Portón'], [ga.id, gb.id, gc.id], [yoSup.id]);
  for (const x of await admin.get('sites?name=in.("PRUEBA Sitio A","PRUEBA Sitio B")&select=id')) await admin.rpc('set_site_supervisors', { p_site: x.id, p_supervisor_ids: [] });
  const garita = S.puesto('Garita principal'), porton = S.puesto('Portón');
  const LEJOS = { ...GEO, lat: GEO.lat + 0.1 };
  const sql = (q) => execFileSync('psql', [process.env.E2E_DB_URL, '-At', '-v', 'ON_ERROR_STOP=1', '-c', q], { encoding: 'utf8' }).trim();
  sql(`alter table public.site_posts disable trigger site_post_one_guard; update public.site_posts set guards_on_duty = 2, guards_required = 2 where id = '${porton}'`);
  const mal = (texto, t) => Object.assign(new Error(texto), { screen: t });
  const esc = (x) => x.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
  const hasta = (m) => new Date(Date.now() + m * 60e3).toISOString();
  const mover = (p, g) => p.ctx.setGeolocation({ latitude: g.lat, longitude: g.lng, accuracy: 10 });
  // Avisos puestos en la cola para una persona desde un momento.
  const avisos = (id, patron, desde) => JSON.parse(sql(`select coalesce(json_agg(json_build_object('kind', kind, 'title', title, 'body', body, 'data', data) order by created_at), '[]') from public.push_outbox where user_id = '${id}' and title ~ '${patron}' and created_at >= '${new Date(desde).toISOString()}'`));
  const unAviso = (quien, id, patron, desde, texto) => {
    const l = avisos(id, patron, desde);
    if (l.length !== 1) throw new Error(`a ${quien} le quedaron ${l.length} avisos "${patron}" (debe ser 1): ${l.map((x) => `${x.title} · ${x.body}`).join(' | ')}`);
    if (!texto.test(l[0].body)) throw new Error(`el aviso a ${quien} no dice lo que debe: ${l[0].title} · ${l[0].body}`);
    if (l[0].kind !== 'alert' || /alarm|siren/i.test(JSON.stringify(l[0].data))) throw new Error(`el aviso a ${quien} no es una notificación normal: ${l[0].kind} ${JSON.stringify(l[0].data)}`);
    return `${l[0].title} · ${l[0].body}`;
  };
  // Cómo termina el aviso a quien iba o cubría: la hora, que queda libre y a quién llamar.
  const LIBRE = '[^\\n]*\\. Usted queda libre\\. Llame a (su supervisor|la administración) para nuevas instrucciones\\.$';
  const ninguno = (quien, id, patron, desde) => { const l = avisos(id, patron, desde); if (l.length) throw new Error(`a ${quien} le llegó un aviso que no le toca: ${l.map((x) => `${x.title} · ${x.body}`).join(' | ')}`); };
  const quienes = async (post) => { const r = (await admin.rpc('post_occupancy', { p_site: S.id })).find((x) => x.post_id === post); return ((r && r.guards) || []).map((g) => g.name).sort().join(' + ') || 'nadie'; };
  // Quién cuenta en el puesto, también quien llegó a cubrir y no ha recibido (post_occupancy solo trae a quien recibió).
  const cuentan = (post) => sql(`select coalesce(string_agg(pr.full_name, ' + ' order by pr.full_name), 'nadie') from private.post_guards('${post}') g join public.profiles pr on pr.id = g.guard_id where g.counts`);
  const vivas = async (post) => (await alertas(admin, S, '&case_state=neq.closed')).filter((a) => a.post_id === post && !a.resolved_at && !a.reviewed_at);
  const roja = async (post) => (await vivas(post)).find((a) => a.color === 'rojo' && /Puesto sin guarda|sigue sin guarda/.test(a.title) && !a.review_pending);
  const pendiente = async (g) => (await g.rpc('my_cover_pending', {}))[0];
  const mandar = (jefe, g, post, eta = 15) => jefe.rpc('site_cover_open', { p_site: S.id, p_covered_by: g ? g.id : null, p_until: hasta(180), p_note: 'Prueba de Claude: vaya a cubrir', p_eta: hasta(eta), p_post: post, p_replace: false });
  const entra = async (g, post) => { await g.iniciar(S.id); await g.puesto(post); await g.conSenal(); };
  const llega = async (g) => {
    const p = await pendiente(g); await g.conSenal();
    if (!(await pendiente(g))) return; // su teléfono, al reportar dentro del sitio, ya la marcó
    const r = await g.rpc('shift_cover_arrive', { p_shift: p.shift_id, p_lat: GEO.lat, p_lng: GEO.lng, p_accuracy_m: 8, p_is_mocked: false, p_ticket: g.boleto });
    if (!r.ok) throw new Error(`el servidor no aceptó la llegada: ${JSON.stringify(r)}`);
  };
  // La administración le cierra el turno a quien se fue, y se sueltan los turnos de cobertura que ya cumplió.
  const seVa = async (g) => {
    g.sinSenal();
    const v = await admin.rpc('duty_close_preview', { p_site: S.id, p_guard: g.id });
    if (v && v.reception_id) await admin.rpc('duty_close_by_admin', { p_reception: v.reception_id, p_reason: 'Prueba de Claude: se fue sin entregar' });
    for (const x of await admin.get(`shifts?site_id=eq.${S.id}&guard_id=eq.${g.id}&cancelled=eq.false&select=id`)) await admin.patch(`shifts?id=eq.${x.id}`, { cancelled: true });
  };
  // Deja el puesto vacío con su roja: alguien lo recibe y se va.
  const vaciar = async (g, post) => { await entra(g, post); await dormir(3000); await seVa(g); return esperar(`roja en ${post === garita ? 'Garita' : 'Portón'}`, () => roja(post), { max: 480, cada: 6 }); };
  const FILA = (n) => new RegExp(`Puesto sin guarda · ${n}`);
  const abrir = async (p, n) => {
    await pantalla(p, p.role === 'monitoreo' ? null : /Alertas/); await ui.tapText(p, FILA(n), { wait: 4500 });
    let t = await ui.text(p);
    if (p.role === 'company_admin' && /Conversación del caso/.test(t)) { await ui.tap(p, /^Conversación del caso/, { wait: 4500 }); t = `${t}\n${await ui.text(p)}`; }
    return t;
  };
  const fichaSitio = async (p) => {
    if (p.role === 'supervisor') { await pantalla(p, /Inicio/); await ui.tap(p, /^Abrir el sitio$/, { wait: 6000 }); }
    else { await pantalla(p, /^Sitios/); await ui.tapText(p, /PRUEBA Pendientes/, { wait: 6000 }); }
    return ui.text(p);
  };
  let R = null;
  try {
    const adm = await aud.entrar('company_admin'), sup = await aud.entrar('supervisor', 'sg', { geo: LEJOS }), mon = await aud.entrar('monitoreo');
    for (const p of [adm, sup, mon]) await ui.tap(p, /^Activar sonido/, { timeout: 8000 }).catch(() => {});

    // ---------- Puesto de dos, con dos enviados ----------
    // Va primero: a quien acaba de salir de un turno todavía no se le puede mandar (falla conocida, PR 224).
    await paso('221-9 Puesto de dos vacío con dos enviados: Guarda Dos llegó y E2E Guarda viene; Guarda Tres recibe y solo falta uno: se queda quien llegó y al que viene "Ya no vaya"', [sup, adm], async () => {
      await vaciar(gc, porton);
      await mandar(admin, gb, porton); await mandar(admin, ga, porton); await llega(gb);
      if (!(await pendiente(ga))) throw new Error('E2E Guarda no quedó en camino');
      const t0 = Date.now() - 2000; await entra(gc, porton);
      const a = unAviso('E2E Guarda', ga.id, 'Ya no vaya a Portón', t0, new RegExp(`^Ya no vaya a Portón: ${gc.nombre} recibió el puesto a las ${LIBRE}`));
      ninguno('Guarda Dos', gb.id, '(Ya no vaya|ya no cubre)', t0);
      if (await pendiente(ga)) throw new Error('a E2E Guarda le sigue figurando "Va a cubrir"');
      if (cuentan(porton) !== [gb.nombre, gc.nombre].sort().join(' + ')) throw new Error(`en Portón cuenta: ${cuentan(porton)}`);
      for (const p of [sup, adm]) { const t = await fichaSitio(p); for (const n of [gb.nombre, gc.nombre]) if (!t.includes(n)) throw mal(`${p.role} no ve a ${n} en la ficha`, t); }
      return a;
    });
    for (const g of [ga, gb, gc]) await seVa(g);

    // ---------- Puesto de uno ----------
    let t1 = 0;
    await paso('221-1 Monitoreo manda a Guarda Dos a Garita desde su pantalla: al supervisor le llega un aviso normal con quién, a quién, a qué puesto y a qué hora', [mon, sup], async () => {
      await vaciar(gc, garita);
      await abrir(mon, 'Garita principal'); await ui.tap(mon, 'Mandar a alguien', { wait: 3500 });
      await ui.see(mon, /En cuántos minutos llega al sitio/); await ui.tap(mon, new RegExp(`^${gb.nombre}`), { wait: 800 });
      await mon.page.getByRole('textbox').last().click(); await mon.page.keyboard.type('Prueba de Claude: vaya a cubrir', { delay: 12 });
      t1 = Date.now() - 2000; await ui.tap(mon, /^Guardar$/, { wait: 5000 });
      await esperar('Guarda Dos va', () => pendiente(gb), { max: 30 });
      const a = unAviso('supervisor', yoSup.id, 'va a cubrir PRUEBA Pendientes', t1, new RegExp(`^${esc(yoMon.nombre)} \\(Monitoreo\\) mandó a ${gb.nombre} a cubrir Garita principal\\. Llega a las `));
      const u = await abrir(sup, 'Garita principal');
      if (!new RegExp(`${gb.nombre}[^\\n]*en camino|En camino: ${gb.nombre}`).test(u)) throw mal('el supervisor abre la alerta y no lee quién va', u);
      return a;
    });
    await paso('221-2 Guarda Tres recibe Garita antes de que llegue: a Guarda Dos "Ya no vaya", queda libre, y los tres roles lo leen en el caso', [sup, adm, mon], async () => {
      for (const p of [sup, adm, mon]) await abrir(p, 'Garita principal');
      const t0 = Date.now() - 2000; await entra(gc, garita);
      const a = unAviso('Guarda Dos', gb.id, 'Ya no vaya a Garita principal', t0, new RegExp(`^Ya no vaya a Garita principal: ${gc.nombre} recibió el puesto a las ${LIBRE}`));
      if (await pendiente(gb)) throw new Error('a Guarda Dos le sigue figurando "Va a cubrir"');
      if (await quienes(garita) !== gc.nombre) throw new Error(`en Garita quedó: ${await quienes(garita)}`);
      const v = await vivas(garita); if (v.some((x) => !['por_decidir', 'en_curso'].includes(x.grupo))) throw new Error(`sigue pidiendo guarda: ${v.map((x) => `${x.color} ${x.title}`).join(' | ')}`);
      const nota = new RegExp(`${gb.nombre} ya no va a cubrir Garita principal: ${gc.nombre} recibió el puesto`);
      const faltan = [];
      for (const p of [sup, adm, mon]) { try { await ui.see(p, nota, { timeout: 25000 }); } catch { faltan.push(`${p.role}: ${(await ui.text(p)).replace(/\s+/g, ' ').slice(0, 260)}`); } }
      if (faltan.length) throw new Error(`con el caso abierto no leen que Guarda Dos ya no va: ${faltan.join(' || ')}`);
      return a;
    });
    await paso('221-2b Dos minutos después, en la lista de alertas de la administración ese caso ya no dice "En camino: Guarda Dos"', [adm], async () => {
      await dormir(120e3); const t = await pantalla(adm, /Alertas/);
      if (new RegExp(`En camino: ${gb.nombre}`).test(t)) throw mal('a Guarda Dos se le dijo "Ya no vaya" y la lista sigue diciendo que va en camino', t);
    });
    await paso('221-3 El supervisor manda a Guarda Dos y llega sin recibir: "ya está en" va a monitoreo y al supervisor que lo mandó, no a la administración', [sup], async () => {
      await seVa(gc); await esperar('roja en Garita', () => roja(garita), { max: 480, cada: 6 });
      const t0 = Date.now() - 2000; await mandar(supervisor, gb, garita); await dormir(1500);
      const propio = avisos(yoSup.id, 'va a cubrir PRUEBA Pendientes', t0); if (propio.length) throw new Error(`al supervisor que lo mandó le llegó su propio envío: ${propio[0].body}`);
      await llega(gb);
      const a = unAviso('monitoreo', yoMon.id, 'ya está en PRUEBA Pendientes', t0, /^Llegó al sitio a las /);
      unAviso('supervisor que lo mandó', yoSup.id, 'ya está en PRUEBA Pendientes', t0, /^Llegó al sitio a las /);
      ninguno('administración', yoAdm.id, 'ya está en PRUEBA Pendientes', t0);
      if (await roja(garita)) throw new Error('llegó y la roja sigue pidiendo guarda');
      return a;
    });
    await paso('221-3b Guarda Dos llegó y no ha recibido: la ficha de la administración lo muestra y no le ofrece "Cerrar turno", que no tendría qué cerrar', [], async () => {
      const f = await fichaSitio(adm);
      if (!f.includes(gb.nombre)) throw mal('la ficha no muestra a quien está cubriendo', f);
      if (/Cerrar turno/.test(f)) throw mal('ofrece "Cerrar turno" a quien no ha recibido el puesto: el servidor no tiene recepción que cerrar', f);
    });
    await paso('221-4 Guarda Tres recibe con Guarda Dos ya en el sitio: a Guarda Dos "Usted ya no cubre Garita principal", y en la ficha queda solo Guarda Tres', [sup, adm], async () => {
      const t0 = Date.now() - 2000; await entra(gc, garita);
      const a = unAviso('Guarda Dos', gb.id, 'Usted ya no cubre Garita principal', t0, new RegExp(`^${gc.nombre} recibió Garita principal a las ${LIBRE}`));
      ninguno('Guarda Dos', gb.id, 'Ya no vaya', t0);
      if (await quienes(garita) !== gc.nombre) throw new Error(`el servidor cuenta en Garita: ${await quienes(garita)}`);
      for (const p of [sup, adm]) { const t = await fichaSitio(p); if (!t.includes(gc.nombre)) throw mal(`${p.role} no ve a ${gc.nombre}`, t); if (new RegExp(`Cubriendo: ${gb.nombre}`).test(t)) throw mal(`${p.role} todavía ve cubriendo a ${gb.nombre}`, t); if (p === adm && !/Cerrar turno/.test(t)) throw mal('a quien sí recibió no se le ofrece "Cerrar turno"', t); }
      return a;
    });
    await paso('221-5 Guarda Tres se va y Guarda Dos sigue parado en el sitio, ya libre: "Puesto sin guarda" vuelve a sonar', [adm], async () => {
      await gc.puesto(garita, 'delivery'); gc.sinSenal(); const t0 = Date.now();
      const r = await esperar('suena', () => roja(garita), { max: 600, cada: 6 }).catch(async (e) => { throw new Error(`${e.message} · en Garita cuenta: ${await quienes(garita)}`); });
      const m = (new Date(r.created_at).getTime() - t0) / 60e3; if (m > 6.5) throw new Error(`sonó a los ${m.toFixed(1)} min`);
      await pantalla(adm, /Alertas/); await ui.see(adm, FILA('Garita principal'), { timeout: 30000 });
      return `a los ${m.toFixed(1)} min`;
    });
    await paso('221-6 La administración manda a Guarda Dos (llega en 2 min) y él recibe sin tocar "Llegué": al supervisor le avisa quién lo mandó, cuenta como llegado y pasada su hora no sale "no ha llegado"', [sup, adm], async () => {
      const t0 = Date.now() - 2000; await mandar(admin, gb, garita, 2);
      const a = unAviso('supervisor', yoSup.id, 'va a cubrir PRUEBA Pendientes', t0, new RegExp(`^${esc(yoAdm.nombre)} \\([^)]+\\) mandó a ${gb.nombre} a cubrir Garita principal\\. Llega a las `));
      await entra(gb, garita);
      if (await pendiente(gb)) throw new Error('recibió el puesto y le sigue figurando "Va a cubrir"');
      ninguno('Guarda Dos', gb.id, '(Ya no vaya|ya no cubre)', t0);
      await dormir(6 * 60e3);
      if (await quienes(garita) !== gb.nombre) throw new Error(`en Garita cuenta: ${await quienes(garita)}`);
      const v = (await alertas(admin, S)).filter((x) => x.post_id === garita && new Date(x.created_at).getTime() > t0 && /no ha llegado|sin guarda/i.test(x.title)); if (v.length) throw new Error(`salió ${v.map((x) => `${x.severity} "${x.title}" · ${x.detail || ''}`).join(' | ')}`);
      if (await roja(garita)) throw new Error('la roja sigue');
      return a;
    });

    // ---------- Puesto de dos ----------
    await paso('221-7 Puesto de dos vacío, lo cubre el supervisor: el primer relevo NO lo deja libre y la app se lo sigue diciendo', [sup], async () => {
      await vaciar(gc, porton);
      await mandar(supervisor, null, porton); await pantalla(sup, /Inicio/); await mover(sup, GEO);
      await ui.see(sup, /Está cubriendo Portón/, { timeout: 200000 });
      const t0 = Date.now() - 2000; await entra(gc, porton); await dormir(70e3);
      if (!(await supervisor.rpc('my_cover_active', {})).length) throw new Error('con un solo relevo quedó libre: falta otro guarda');
      ninguno('supervisor', yoSup.id, 'ya está en PRUEBA Pendientes', t0);
      await pantalla(sup, /Inicio/); await ui.see(sup, /Está cubriendo Portón/, { timeout: 30000 });
      return `en Portón: ${await quienes(porton)}`;
    });
    await paso('221-8 Llega el segundo relevo: ahora sí queda libre, se le avisa y la franja se quita', [sup], async () => {
      const t0 = Date.now() - 2000; await entra(ga, porton);
      if ((await supervisor.rpc('my_cover_active', {})).length) throw new Error('con los dos relevos sigue cubriendo');
      const a = unAviso('supervisor', yoSup.id, 'Usted ya no cubre Portón', t0, new RegExp(`^${ga.nombre} recibió Portón a las ${LIBRE}`));
      if (await quienes(porton) !== [ga.nombre, gc.nombre].sort().join(' + ')) throw new Error(`en Portón: ${await quienes(porton)}`);
      await esperar('se quita la franja', async () => !/Está cubriendo Portón/.test(await ui.text(sup)), { max: 100, cada: 8 }).catch(async (e) => { throw mal(e.message, await ui.text(sup)); });
      await mover(sup, LEJOS);
      return a;
    });
    // ---------- Tarjeta de relevo ----------
    await paso('221-10 Tarjeta "Relevo pendiente" con el supervisor pasado de su hora: "dijo que iba y no llegó a su hora", sin decir que va en camino', [adm], async () => {
      for (const g of [ga, gb, gc]) await seVa(g);
      // Sitio aparte: en Garita ya hay otros casos abiertos y los avisos de un mismo puesto se juntan en uno.
      R = await sitio(admin, 'PRUEBA Relevo', ['Caseta'], [gc.id], [yoSup.id]);
      const caseta = R.puesto('Caseta'), { company_id } = yoAdm, fin = Date.now() + 90e3;
      await admin.post('shifts', { company_id, site_id: R.id, guard_id: gc.id, post_id: caseta, notes: 'Prueba de Claude', starts_at: new Date(fin - 6 * 3600e3).toISOString(), ends_at: new Date(fin).toISOString() });
      await gc.iniciar(R.id); await gc.puesto(caseta); await gc.conSenal(); atrasarRecepcion(gc.id, 5);
      // La tarjeta nace a los 15 min de la hora de salida. Se espera la tarjeta y no una alerta con ese título: con "No
      // entregó el puesto" abierta, alert_one_case mete ahí "El relevo no llegó" y la lista no lo dice (falla aparte, ya pasada).
      await esperar('la tarjeta dice que el relevo no llegó', async () => (await admin.rpc('relief_status', { p_site: R.id })).some((r) => r.coverage), { max: 1500, cada: 10 });
      await supervisor.rpc('site_cover_open', { p_site: R.id, p_covered_by: null, p_until: hasta(180), p_note: 'Prueba de Claude: vaya a cubrir', p_eta: hasta(1), p_post: caseta, p_replace: false });
      await esperar('se le pasó la hora', async () => (await admin.rpc('relief_status', { p_site: R.id })).some((r) => (r.going || []).some((x) => x.late)), { max: 900, cada: 10 });
      await pantalla(adm, /^Sitios/); await ui.tapText(adm, /PRUEBA Relevo/, { wait: 6000 }); const t = await ui.text(adm); const l = t.split('\n').find((x) => x.includes(`${yoSup.nombre} dijo que iba`)) || '';
      if (!/dijo que iba y no llegó a su hora\./.test(l)) throw mal('la tarjeta no lo dice', t);
      if (new RegExp(`${yoSup.nombre} ya va en camino`).test(t)) throw mal('dice a la vez que va en camino', t);
      return l.slice(0, 200);
    });
  } finally {
    await limpiar(admin, S, [ga, gb, gc]).catch((e) => aud.anota(`- limpieza: ${e.message.slice(0, 200)}`));
    if (R) await limpiar(admin, R, [gc]).catch((e) => aud.anota(`- limpieza: ${e.message.slice(0, 200)}`));
    await soltarTelefonos(admin, [ga, gb, gc]);
  }
  const malos = resultados.filter((r) => !r.bien).length;
  aud.anota(`\n**${resultados.length - malos} bien, ${malos} mal.**`);
  if (malos) process.exitCode = 1;
};
