// modo: simular
// En el emulador, como GUARDA en el APK: PR 218 (cambiar de puesto cruzándose con otro guarda, con señal y sin señal)
// y PR 213 del lado del guarda ("Va a cubrir", "No puedo llegar" con y sin señal, y cuando lo reemplazan).
// Dos guardas a la vez: uno es el APK en el emulador y el otro es un segundo cliente que llama a las MISMAS funciones
// que llama el teléfono (recibir puesto, latido, rotate_post) con su propia cuenta. El equipo de GitHub no aguanta dos
// emuladores; lo que NO cubre este guion es la pantalla del segundo guarda, que es la misma app.
module.exports = async (aud) => {
  const { execFileSync } = require('child_process');
  const { GEO, uuid, dormir, persona, esperar, paso, guarda, sitio, alertas, limpiar, resultados } = require('../pendientes')(aud);
  const t = require('../telefono')(aud);
  const admin = persona('company_admin'), supervisor = persona('supervisor');
  const sql = (q) => execFileSync('psql', [process.env.E2E_DB_URL, '-At', '-v', 'ON_ERROR_STOP=1', '-c', q], { encoding: 'utf8' }).trim();
  sql('update public.companies set phones_required = false');
  const ga = guarda(1), gb = guarda(2), gc = guarda(3);
  const yo = await ga.ya(); ga.id = yo.id; ga.nombre = yo.nombre;
  for (const g of [gb, gc]) await g.preparar(admin);
  const idSup = (await supervisor.ya()).id;
  const S = await sitio(admin, 'PRUEBA Pendientes', ['Garita principal', 'Portón'], [ga.id, gb.id, gc.id], [idSup]);
  for (const x of await admin.get('sites?name=in.("PRUEBA Sitio A","PRUEBA Sitio B")&select=id')) {
    await admin.rpc('set_site_supervisors', { p_site: x.id, p_supervisor_ids: [] }); await admin.rpc('set_site_guards', { p_site: x.id, p_items: [] });
  }
  const garita = S.puesto('Garita principal'), porton = S.puesto('Portón');
  const nombre = (id) => (id === garita ? 'Garita principal' : id === porton ? 'Portón' : String(id));
  const mal = (m, s) => Object.assign(new Error(m), { screen: s });
  const respira = () => dormir(1500);
  const hasta = (m) => new Date(Date.now() + m * 60e3).toISOString();
  // Quién tiene cada puesto, según el servidor (lo mismo que lee la app para elegir puesto).
  const quien = async () => {
    const o = {};
    for (const r of await gb.rpc('post_occupancy', { p_site: S.id })) o[nombre(r.post_id)] = (r.guards || []).map((g) => g.name).sort().join(' + ') || 'nadie';
    return o;
  };
  const debe = async (que, esperado, max = 90) => esperar(que, async () => { const o = await quien(); return Object.entries(esperado).every(([k, v]) => o[k] === v) && o; }, { max, cada: 4 })
    .catch(async () => { throw new Error(`${que}: el servidor dice ${JSON.stringify(await quien())} y se esperaba ${JSON.stringify(esperado)}`); });
  const cruza = (g, de, a) => g.rpc('rotate_post', { p_client_id: uuid(), p_from_post: de, p_from_items: [], p_to_post: a, p_to_items: [], p_orders_seen: false, p_shift_id: null, p_lat: null, p_lng: null, p_happened_at: new Date().toISOString() });
  const listo = () => t.maestro('- runFlow: { when: { visible: "Entendido|Aceptar|Listo|Continuar|Cerrar" }, commands: [ { tapOn: "Entendido|Aceptar|Listo|Continuar|Cerrar" } ] }', { callado: true });
  // El puesto lo cambia quien manda (regla base 3): el administrador da la orden y al guarda le sale un solo destino.
  const turnos = {};
  const ordena = async (a) => {
    await admin.rpc('post_move', { p_shift: turnos[ga.id], p_post: a, p_swap: true });
    await reabrir();
    t.maestro(`- scrollUntilVisible: { element: "Cambiar a ${nombre(a)}", timeout: 60000 }`);
  };
  // En el teléfono: Cambiar a X → entregar el que tiene → recibir el nuevo.
  const cambiaEnTelefono = (a) => t.maestro(`
- scrollUntilVisible: { element: "Cambiar a ${a}", timeout: 30000 }
- tapOn: "Cambiar a ${a}"
- extendedWaitUntil: { visible: "Entregar el puesto", timeout: 30000 }
- tapOn: "Entregar el puesto"
- extendedWaitUntil: { visible: "Recibir el puesto", timeout: 30000 }
- tapOn: "Recibir el puesto"`);
  // Cada paso arranca con la app recién abierta en Inicio, pase lo que haya pasado en el anterior.
  const reabrir = async () => {
    t.sh(`am force-stop ${t.APP}`); t.abrir(); await dormir(12000);
    t.maestro('- runFlow: { when: { visible: "Preparar este teléfono" }, commands: [ { scrollUntilVisible: { element: "Continuar de todos modos" } }, { tapOn: "Continuar de todos modos" } ] }', { callado: true });
    await dormir(3000); listo();
  };
  const nuevas = async (desde, patron) => (await alertas(admin, S)).filter((a) => new Date(a.created_at).getTime() > desde && patron.test(a.title));
  await t.instalar('build/app/outputs/flutter-apk/app-release.apk');
  t.gps.en(GEO);
  const t0 = Date.now();
  try {
    // ---------- PR 213 del lado del guarda ----------
    const sinGuarda = async () => (await alertas(admin, S, '&case_state=neq.closed')).find((a) => a.post_id === garita && /Puesto sin guarda/.test(a.title) && !a.resolved_at);
    const manda = (a, reemplaza = false) => admin.rpc('site_cover_open', { p_site: S.id, p_covered_by: a, p_until: hasta(180), p_note: 'Prueba de Claude: vaya a cubrir', p_eta: hasta(20), p_post: garita, p_replace: reemplaza });
    await paso('213-G1 El administrador manda al guarda del teléfono a cubrir Garita: en su Inicio sale "Va a cubrir PRUEBA Pendientes" con "No puedo llegar"', [], async () => {
      t.entrar(yo.email); t.gps.en({ ...GEO, lat: GEO.lat + 0.1 });
      // Garita queda sola: Guarda Tres la recibe y la administración le cierra el turno (roja al instante).
      await gc.iniciar(S.id); await gc.puesto(garita); await dormir(5000);
      { const v = await admin.rpc('duty_close_preview', { p_site: S.id, p_guard: gc.id }); await admin.rpc('duty_close_by_admin', { p_reception: v.reception_id, p_reason: 'Prueba de Claude: se fue sin entregar' }); }
      await esperar('hay roja en Garita', sinGuarda, { max: 600, cada: 6 }).catch(async (e) => { throw new Error(`${e.message} · puestos: ${JSON.stringify(await quien())} · alertas del sitio: ${JSON.stringify((await alertas(admin, S)).slice(0, 8).map((a) => `${a.severity}|${a.title}|${a.case_state}|${a.reviewed_at ? 'revisada' : ''}|${String(a.created_at).slice(11, 19)}`))}`); });
      await manda(ga.id);
      await reabrir();
      t.ver('Va a cubrir PRUEBA Pendientes', 90); t.ver('No puedo llegar', 30); t.foto('213-g1-va-a-cubrir');
    });
    await paso('213-G2 "No puedo llegar" con señal: elige "Accidente o avería", dice "Avisado" y la alerta vuelve a rojo con el motivo', [], async () => {
      t.maestro(`
- scrollUntilVisible: { element: "No puedo llegar", timeout: 20000 }
- tapOn: "No puedo llegar"
- extendedWaitUntil: { visible: "(?s).*Accidente o avería.*", timeout: 20000 }`);
      t.foto('213-g2-motivos');
      t.maestro('- tapOn: "(?s).*Accidente o avería.*"\n- tapOn: "Avisar que no llego"');
      t.ver('(Avisado|Guardado, sin señal|no se registró)', 40); t.foto('213-g2-avisado');
      const s = t.texto(); if (!/Avisado/.test(s)) throw mal('no dijo "Avisado"', s);
      listo(); await respira();
      const a = await esperar('vuelve a rojo', async () => { const x = await sinGuarda(); return x && x.color === 'rojo' && x.cover_state !== 'en_camino' && x; }, { max: 60 });
      if (/Va a cubrir PRUEBA Pendientes/.test(t.texto())) { await dormir(30e3); if (/Va a cubrir PRUEBA Pendientes/.test(t.texto())) throw mal('la tarjeta "Va a cubrir" sigue en el teléfono después de avisar', t.texto()); }
      return `${a.severity} · ${(a.detail || '').slice(0, 160)}`;
    });
    await paso('213-G3 "No puedo llegar" sin señal: dice "Guardado, sin señal" y el aviso sale solo al volver la señal', [], async () => {
      await manda(ga.id);
      await reabrir();
      t.ver('Va a cubrir PRUEBA Pendientes', 90);
      await t.red.avion(false); await respira();
      t.maestro(`
- scrollUntilVisible: { element: "No puedo llegar", timeout: 20000 }
- tapOn: "No puedo llegar"
- extendedWaitUntil: { visible: "(?s).*Emergencia.*", timeout: 20000 }
- tapOn: "(?s).*Emergencia.*"
- tapOn: "Avisar que no llego"`);
      t.ver('(Guardado, sin señal|Avisado|no se registró)', 60); t.foto('213-g3-sin-senal');
      const s = t.texto(); if (!/Guardado, sin señal/.test(s)) throw mal('no dijo "Guardado, sin señal"', s);
      listo(); await respira();
      const antes = await sinGuarda();
      if (!antes || antes.cover_state !== 'en_camino') throw new Error('sin señal, el servidor ya no lo tenía en camino');
      await t.red.normal(); await respira();
      const a = await esperar('el aviso sale solo', async () => { const x = await sinGuarda(); return x && x.cover_state !== 'en_camino' && x.color === 'rojo' && x; }, { max: 240, cada: 5 });
      return `${a.severity} · ${(a.detail || '').slice(0, 160)}`;
    });
    await paso('213-G4 Lo reemplazan: el administrador lo manda y luego cambia a Guarda Tres. Al del teléfono le sale el aviso "Ya no vaya" y se le quita "Va a cubrir"', [], async () => {
      await manda(ga.id);
      await reabrir();
      t.ver('Va a cubrir PRUEBA Pendientes', 90); await respira();
      await manda(gc.id, true);
      const n = sql(`select count(*) from public.push_outbox where user_id = '${ga.id}' and title ~ 'Ya no vaya'`) * 1;
      await dormir(75e3); await reabrir();
      const s = t.texto(); t.foto('213-g4-reemplazado');
      if (/Va a cubrir PRUEBA Pendientes/.test(s)) throw mal('al reemplazado le sigue saliendo "Va a cubrir"', s);
      if (n < 1) throw new Error('no se le puso el aviso "Ya no vaya" en la cola');
      return `avisos "Ya no vaya" en cola: ${n} (que suene con la pantalla bloqueada solo se ve en un teléfono real)`;
    });
    // Queda limpio para el cambio de puesto: nadie en camino y el teléfono otra vez en el sitio.
    { const [p] = await gc.rpc('my_cover_pending', {}).catch(() => []); if (p) await gc.rpc('cover_cant_arrive', { p_shift: p.shift_id, p_reason: 'otro', p_note: 'Prueba de Claude: se libera' }).catch(() => {}); }
    t.gps.en(GEO); await reabrir();

    await paso('218-0 Dos guardas en turno: el del teléfono recibe Garita principal y el otro, Portón', [], async () => {
      for (const [g, p] of [[ga.id, garita], [gb.id, porton]]) turnos[g] = sql(`insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at)
        select company_id, id, '${p}', '${g}', now(), now() + interval '8 hours' from public.sites where id = '${S.id}' returning id`).split('\n')[0];
      t.maestro(`
- scrollUntilVisible: { element: "Iniciar turno", timeout: 30000 }
- tapOn: "Iniciar turno"
- repeat:
    while: { notVisible: "(?s).*En turno.*" }
    times: 24
    commands:
      - runFlow: { when: { visible: "(?s).*En qué puesto está.*" }, commands: [ { tapOn: "(?s).*Garita principal.*" } ] }
      - runFlow: { when: { visible: "Entendido, las cumpliré" }, commands: [ { tapOn: "Entendido, las cumpliré" } ] }
      - runFlow: { when: { visible: "Recibir el puesto" }, commands: [ { tapOn: "Recibir el puesto" } ] }
      - runFlow: { when: { visible: "Aceptar" }, commands: [ { tapOn: "Aceptar" } ] }
- extendedWaitUntil: { visible: "(?s).*En turno.*", timeout: 30000 }`);
      await respira();
      await gb.iniciar(S.id); await gb.puesto(porton); await gb.conSenal();
      const o = await debe('cada quien en su puesto', { 'Garita principal': ga.nombre, 'Portón': gb.nombre });
      t.foto('218-0-en-turno');
      return JSON.stringify(o);
    });
    await paso('218-1 Con señal: el del teléfono se cambia a Portón (ocupado) y el otro pasa a Garita. Quedan cruzados, sin puesto vacío y sin rechazo', [], async () => {
      await ordena(porton); t.foto('218-1-su-puesto-ahora-es');
      cambiaEnTelefono('Portón');
      t.ver('(Ahora está en Portón|Cambio guardado en el teléfono|No se aceptó)', 60); t.foto('218-1-cambio');
      const s = t.texto(); if (!/Ahora está en Portón/.test(s)) throw mal('el teléfono no confirmó el cambio', s);
      listo(); await respira();
      await cruza(gb, porton, garita);
      const o = await debe('quedan cruzados', { 'Garita principal': gb.nombre, 'Portón': ga.nombre });
      t.ver('PRUEBA Pendientes · Portón', 60); t.foto('218-1-inicio');
      return JSON.stringify(o);
    });
    await paso('218-2 Sin señal: el del teléfono vuelve a Garita; el teléfono dice que quedó guardado y que para la empresa sigue en Portón', [], async () => {
      await t.red.normal(); await ordena(garita);
      await t.red.avion(false); await respira();
      cambiaEnTelefono('Garita principal');
      t.ver('(Cambio guardado en el teléfono|Ahora está en|No se aceptó)', 60); t.foto('218-2-guardado');
      const s = t.texto(); if (!/Cambio guardado en el teléfono/.test(s)) throw mal('no dijo que quedó guardado en el teléfono', s);
      if (!/sigue en Portón/.test(s)) throw mal('no dice dónde sigue para la empresa', s);
      listo();
      t.ver('Cambio de puesto sin confirmar', 40); t.foto('218-2-inicio-sin-confirmar');
      await respira();
      const o = await quien();
      if (o['Portón'] !== ga.nombre) throw new Error(`sin señal el servidor ya lo movió: ${JSON.stringify(o)}`);
      return (t.texto().match(/Cambio de puesto sin confirmar[^\n]*/) || [''])[0];
    });
    await paso('218-3 Mientras tanto el otro guarda (con señal) se cambia a Portón; al volver la señal el cambio del teléfono entra solo y quedan cruzados otra vez', [], async () => {
      await cruza(gb, garita, porton);
      const medio = await quien();
      await dormir(60e3);
      await t.red.normal(); await respira();
      const o = await debe('entra el cambio guardado', { 'Garita principal': ga.nombre, 'Portón': gb.nombre }, 240);
      listo(); await respira(); await reabrir();
      t.ver('PRUEBA Pendientes · Garita principal', 120); t.foto('218-3-confirmado');
      const s = t.texto();
      if (/Cambio de puesto sin confirmar|No se aceptó/.test(s)) throw mal('el teléfono sigue sin confirmar o dice que no se aceptó', s);
      return `mientras no había señal: ${JSON.stringify(medio)} · al volver: ${JSON.stringify(o)}`;
    });
    await paso('218-4 Ataque: sin señal se cambia a Portón, y antes de que vuelva la señal el otro guarda ENTREGA Portón y se va. Al volver, el teléfono queda en Portón y Garita queda vacía con su alerta', [], async () => {
      await t.red.normal(); await ordena(porton);
      await t.red.avion(false); await respira();
      cambiaEnTelefono('Portón'); t.ver('Cambio guardado en el teléfono', 60); listo(); await respira();
      await gb.puesto(porton, 'delivery'); gb.sinSenal();
      await t.red.normal(); await respira();
      const o = await debe('entra el cambio', { 'Portón': ga.nombre, 'Garita principal': 'nadie' }, 240);
      t.ver('PRUEBA Pendientes · Portón', 120); t.foto('218-4-porton');
      return JSON.stringify(o);
    });
    await paso('218-5 Lo que nació de esos cuatro cambios: ninguna roja "Puesto sin guarda" mientras los dos puestos tenían guarda, y cuántas naranjas "Relevo sin entrega" (falla ya conocida: solo se cuenta)', [], async () => {
      const rojas = (await nuevas(t0, /Puesto sin guarda/)).filter((a) => a.post_id === porton);
      const naranjas = await nuevas(t0, /Relevo sin entrega|sin entrega/i);
      const otras = (await nuevas(t0, /./)).filter((a) => !/Relevo sin entrega|sin entrega|Puesto sin guarda/i.test(a.title)).map((a) => `${a.severity}: ${a.title}`);
      aud.anota(`  - naranjas "sin entrega" (falla conocida, no se investiga): ${naranjas.length} · ${naranjas.map((a) => a.title).join(' | ').slice(0, 300)}`);
      aud.anota(`  - otras alertas nacidas: ${otras.join(' | ').slice(0, 500) || 'ninguna'}`);
      if (rojas.length) throw new Error(`nació roja en Portón, que nunca estuvo vacío: ${rojas.map((a) => `${a.title} · ${a.detail}`).join(' | ').slice(0, 300)}`);
      return `${naranjas.length} naranjas conocidas · ${otras.length} otras`;
    });
    await paso('218-6 Ataque: sin señal se cambia a Garita, y antes de que vuelva la señal el administrador le cierra el turno desde la web. Al volver, el teléfono no puede seguir diciendo "En turno"', [], async () => {
      // El otro ya se fue: lo que le faltaba en Garita se cancela, y así ese puesto queda libre para la orden.
      await t.red.normal(); sql(`update public.shifts set cancelled = true where guard_id = '${gb.id}' and site_id = '${S.id}' and ends_at > now()`); await ordena(garita);
      await t.red.avion(false); await respira();
      cambiaEnTelefono('Garita principal'); t.ver('Cambio guardado en el teléfono', 60); listo(); await respira();
      const v = await admin.rpc('duty_close_preview', { p_site: S.id, p_guard: ga.id });
      if (!v) throw new Error('el administrador no halló el turno abierto del guarda');
      await admin.rpc('duty_close_by_admin', { p_reception: v.reception_id, p_reason: 'Prueba de Claude: cierre con un cambio de puesto en camino' });
      await t.red.normal(); await respira();
      await dormir(150e3); await reabrir();
      const o = await quien(), s = t.texto(); t.foto('218-6-cerrado-desde-la-web');
      if (Object.values(o).includes(ga.nombre)) throw new Error(`después del cierre el servidor volvió a darle un puesto: ${JSON.stringify(o)}`);
      if (/En turno desde|PRUEBA Pendientes · (Garita principal|Portón)/.test(s) && !/sin confirmar|No se aceptó|cerr/i.test(s)) throw mal('el teléfono sigue diciendo "En turno" con el turno cerrado por la administración', s);
      return `servidor: ${JSON.stringify(o)} · teléfono: ${s.replace(/\s+/g, ' ').slice(0, 260)}`;
    });

    await paso('193-9 Otro guarda recibe el mismo puesto: al del teléfono le dice "Ya no tiene el puesto" y quién lo recibió', [], async () => {
      await reabrir();
      t.maestro(`
- runFlow: { when: { visible: "(?s).*Iniciar turno.*" }, commands: [ { tapOn: "Iniciar turno" } ] }
- repeat:
    while: { notVisible: "(?s).*En turno.*" }
    times: 24
    commands:
      - runFlow: { when: { visible: "(?s).*En qué puesto está.*" }, commands: [ { tapOn: "(?s).*Garita principal.*" } ] }
      - runFlow: { when: { visible: "Entendido, las cumpliré" }, commands: [ { tapOn: "Entendido, las cumpliré" } ] }
      - runFlow: { when: { visible: "Recibir el puesto" }, commands: [ { tapOn: "Recibir el puesto" } ] }
      - runFlow: { when: { visible: "Aceptar" }, commands: [ { tapOn: "Aceptar" } ] }
- extendedWaitUntil: { visible: "(?s).*En turno.*", timeout: 30000 }`);
      await respira();
      await debe('el del teléfono tiene Garita', { 'Garita principal': ga.nombre });
      await gc.iniciar(S.id); await gc.puesto(garita); await gc.conSenal();
      await debe('ahora la tiene Guarda Tres', { 'Garita principal': gc.nombre });
      const t9 = Date.now(); t.ver('Ya no tiene el puesto', 600); t.foto('193-9-ya-no-tiene-el-puesto');
      aud.anota(`  - el teléfono tardó ${Math.round((Date.now() - t9) / 1000)} s en decir "Ya no tiene el puesto" (app abierta, con señal)`);
      const s = t.texto();
      if (!new RegExp(gc.nombre).test(s)) throw mal('no dice quién lo recibió', s);
      listo(); await respira();
      // Guarda Tres se va sin entregar: Garita queda vacía para los pasos que siguen.
      gc.sinSenal();
      const v = await admin.rpc('duty_close_preview', { p_site: S.id, p_guard: gc.id });
      if (v) await admin.rpc('duty_close_by_admin', { p_reception: v.reception_id, p_reason: 'Prueba de Claude: se fue sin entregar' });
      return (s.match(/[^\n]*Ya no tiene el puesto[^\n]*(\n[^\n]*)?/) || [''])[0].replace(/\s+/g, ' ').slice(0, 200);
    });

  } finally {
    await t.red.normal().catch(() => {});
    await limpiar(admin, S, [ga, gb, gc]).catch((e) => aud.anota(`  - limpieza: ${String(e.message).slice(0, 150)}`));
  }
  const malos = resultados.filter((r) => !r.bien).length;
  aud.anota(`\n**${resultados.length - malos} bien, ${malos} mal.**`);
  if (malos) process.exitCode = 1;
};
