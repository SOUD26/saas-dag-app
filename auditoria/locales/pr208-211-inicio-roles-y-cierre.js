// modo: simular
// PR 208 (roja de inicio sin ubicación con el tiempo del sitio), PR 209 y 211 (cada rol lee lo suyo y nada más, por
// pantalla y preguntando directo a la base como lo haría alguien con malas intenciones) y la prueba fija de cierre de
// fase en lo que se puede sin teléfono: alarma que nadie responde (se repite y sube), "Sin señales" y cambio de usuario
// en un mismo teléfono (los avisos del anterior dejan de llegar ahí). Tiempos reales.
module.exports = async (aud) => {
  const { execFileSync } = require('child_process');
  const { GEO, uuid, dormir, persona, esperar, paso, guarda, sitio, alertas, limpiar, soltarTelefonos, pantalla, resultados, leToca, entrar } = require('../pendientes')(aud);
  const { ui } = aud;
  const admin = persona('company_admin'), supervisor = persona('supervisor'), monitoreo = persona('monitoreo'), condomino = persona('resident'), cliente = persona('client');
  const ga = guarda(1), gb = guarda(2), gc = guarda(3);
  for (const g of [ga, gb, gc]) await g.preparar(admin);
  const yoSup = await supervisor.ya(), yoAdm = await admin.ya(), yoCon = await condomino.ya();
  const S = await sitio(admin, 'PRUEBA Pendientes', ['Garita principal', 'Portón'], [ga.id, gb.id, gc.id], [yoSup.id]);
  for (const x of await admin.get('sites?name=in.("PRUEBA Sitio A","PRUEBA Sitio B")&select=id')) await admin.rpc('set_site_supervisors', { p_site: x.id, p_supervisor_ids: [] });
  const garita = S.puesto('Garita principal'), porton = S.puesto('Portón');
  const mal = (texto, t) => Object.assign(new Error(texto), { screen: t });
  const sql = (q) => execFileSync('psql', [process.env.E2E_DB_URL, '-At', '-v', 'ON_ERROR_STOP=1', '-c', q], { encoding: 'utf8' }).trim();
  const hm = (d) => new Date(d).toISOString().slice(11, 19);
  try {
    const adm = await aud.entrar('company_admin'), sup = await aud.entrar('supervisor'), mon = await aud.entrar('monitoreo');
    for (const p of [adm, sup, mon]) await ui.tap(p, /^Activar sonido/, { timeout: 8000 }).catch(() => {});

    // ---------- PR 208, paso 1: el tiempo es el del sitio ----------
    await paso('208-1 Inicio con selfie y sin ubicación, sitio con "sin ubicación" en 7 min (lo normal son 10): a los 6 min no hay roja; sale "Inicio de turno sin ubicación (7 min)"', [adm, sup], async () => {
      sql(`delete from public.site_presence_timing where site_id = '${S.id}' and kind = 'gps';
           insert into public.site_presence_timing (company_id, site_id, kind, orange_s, red_s, enabled) values ('${yoAdm.company_id}', '${S.id}', 'gps', 60, 420, true)`);
      const turno = await leToca(admin, S, ga, garita);
      const t0 = Date.now();
      const cid = uuid();
      await ga.rpc('record_verification', { p_client_id: cid, p_site_id: S.id, p_device_id: null, p_kind: 'shift_start', p_method: 'password_fallback', p_face_score: null, p_matched_guard_id: null,
        p_lat: null, p_lng: null, p_fallback_reason: 'reconocimiento facial no instalado', p_photo_path: `${yoAdm.company_id}/${S.id}/${cid}.jpg`, p_happened_at: new Date().toISOString(), p_phone_key: ga.telefono });
      // Aquí solo se mide la ubicación. Sin quitar el turno saldría también "Puesto sin guarda": nadie recibe Garita en este paso.
      await admin.patch(`shifts?id=eq.${turno.id}`, { cancelled: true });
      const rojas = async () => (await alertas(admin, S)).filter((a) => /Inicio de turno sin ubicación/.test(a.title) && a.severity === 'red' && new Date(a.created_at).getTime() > t0);
      await dormir(360e3);
      if ((await rojas()).length) throw new Error('salió antes de los 7 min del sitio');
      const a = await esperar('sale la roja', async () => (await rojas())[0], { max: 240, cada: 5 });
      // Es una sola alerta: nace naranja al iniciar y cambia a roja; se mide cuándo cambió, no cuándo nació.
      const m = (Date.now() - t0) / 60e3;
      if (!/\(7 min\)/.test(a.title)) throw new Error(`el título no dice el tiempo del sitio: ${a.title}`);
      if (m < 6.9 || m > 8.3) throw new Error(`salió a los ${m.toFixed(1)} min`);
      for (const p of [adm, sup]) { await pantalla(p, /Alertas/); await ui.see(p, /Inicio de turno sin ubicación \(7 min\)/, { timeout: 30000 }); }
      await admin.rpc('case_close', { p_alert_id: a.id, p_outcome: 'justified', p_note: 'Prueba de Claude' }).catch(() => {});
      return `a los ${m.toFixed(1)} min · ${a.detail || ''}`.slice(0, 220);
    });

    // ---------- PR 209 y 211: cada quien lee lo suyo ----------
    await paso('211-1/2 Condómino: ve su casa y no la del vecino, en pantalla y preguntando directo a la base', [], async () => {
      const [b] = await admin.get('sites?name=eq.PRUEBA%20Sitio%20B&select=id,company_id');
      const casa2 = uuid();
      sql(`insert into public.site_units (id, company_id, site_id, label) values ('${casa2}', '${b.company_id}', '${b.id}', 'Casa 2 del vecino');
           insert into public.unit_members (id, company_id, site_id, unit_id, full_name, is_holder) values ('${uuid()}', '${b.company_id}', '${b.id}', '${casa2}', 'PRUEBA Vecino', true)`);
      const con = await aud.entrar('resident');
      try {
        const t = await ui.see(con, /Casa 1/, { timeout: 40000 });
        if (/Casa 2 del vecino|PRUEBA Vecino/.test(t)) throw mal('el condómino ve la casa del vecino', t);
        await aud.captura(con, '211-condomino-su-casa');
      } finally { await con.ctx.close().catch(() => {}); }
      const casas = await condomino.get('site_units?select=label'), miembros = await condomino.get('unit_members?select=full_name');
      if (casas.some((c) => /vecino/i.test(c.label)) || miembros.some((x) => /Vecino/.test(x.full_name))) throw new Error(`por la base lee al vecino: ${JSON.stringify({ casas, miembros })}`);
      const delAdmin = await admin.get(`site_units?site_id=eq.${b.id}&select=label`);
      if (delAdmin.length < 2) throw new Error('el administrador no lee las dos casas');
      return `condómino: ${casas.map((c) => c.label).join(', ')} · administrador: ${delAdmin.length} casas`;
    });
    await paso('209/211-ataque Cada rol pregunta directo a la base por lo que no le toca (personal, documentos, biometría, bitácora de cambios, avisos, turnos, pánicos, otras casas)', [], async () => {
      // Algo que leer: una ficha de personal del guarda (dato inventado), creada en esta base desechable.
      sql(`insert into public.staff_records (profile_id, company_id, first_names, last_names) values ('${ga.id}', '${yoAdm.company_id}', 'PRUEBA', 'Guion') on conflict (profile_id) do nothing`);
      const tablas = ['staff_records', 'documents', 'face_templates', 'audit_log', 'alerts', 'shifts', 'guard_beats', 'panic_events', 'site_log', 'post_handovers', 'shift_verifications',
        'access_entries', 'visit_passes', 'push_outbox', 'device_tokens', 'company_phones', 'location_evidence', 'incident_reports', 'profiles', 'sites', 'user_permissions', 'app_errors'];
      const quienes = { condomino, cliente, guarda: gb, supervisor, monitoreo };
      const cuenta = {}; const fallas = [];
      for (const [rol, q] of Object.entries(quienes)) {
        cuenta[rol] = {};
        for (const tb of tablas) cuenta[rol][tb] = await q.get(`${tb}?select=*&limit=500`).then((r) => r.length, (e) => `x${e.status || ''}`);
      }
      const n = (rol, tb) => (typeof cuenta[rol][tb] === 'number' ? cuenta[rol][tb] : 0);
      // Reglas escritas (CLAUDE.md): RR. HH. solo la persona, su administrador y el súper admin; biometría nadie de afuera;
      // condómino y cliente no leen la operación de seguridad.
      for (const rol of ['condomino', 'cliente', 'supervisor', 'monitoreo']) for (const tb of ['staff_records', 'face_templates', 'audit_log']) if (n(rol, tb) > 0) fallas.push(`${rol} lee ${n(rol, tb)} filas de ${tb}`);
      for (const [rol, q] of Object.entries(quienes)) for (const tb of ['device_tokens', 'push_outbox']) if (n(rol, tb) > 0) { const yo = (await q.ya()).id; const filas = await q.get(`${tb}?select=user_id`); if (filas.some((f) => f.user_id !== yo)) fallas.push(`${rol} lee ${tb} de otra persona`); }
      for (const tb of ['staff_records', 'documents']) if (n('guarda', tb) > 0) { const filas = await gb.get(`${tb}?select=*`); if (filas.some((f) => (f.profile_id || f.owner_id || f.user_id) && (f.profile_id || f.owner_id || f.user_id) !== gb.id)) fallas.push(`el guarda lee ${tb} de otra persona`); }
      for (const tb of ['face_templates', 'audit_log']) if (n('guarda', tb) > 0) { const filas = await gb.get(`${tb}?select=*`); if (filas.some((f) => (f.guard_id || f.user_id || f.actor || f.profile_id) !== gb.id)) fallas.push(`el guarda lee ${tb} que no es suyo (${filas.length})`); }
      for (const rol of ['condomino', 'cliente']) for (const tb of ['alerts', 'shifts', 'guard_beats', 'panic_events', 'post_handovers', 'shift_verifications', 'location_evidence', 'incident_reports', 'documents', 'company_phones', 'user_permissions']) if (n(rol, tb) > 0) fallas.push(`${rol} lee ${n(rol, tb)} filas de ${tb}`);
      if (n('guarda', 'access_entries') > 0) fallas.push(`el guarda lee ${n('guarda', 'access_entries')} visitas del historial`);
      const perfiles = await condomino.get('profiles?select=id,role,full_name,phone,email');
      if (perfiles.some((p) => p.id !== yoCon.id && (p.phone || p.email))) fallas.push('el condómino lee teléfono o correo de otras personas');
      const sitiosSup = await supervisor.get('sites?select=name');
      if (sitiosSup.some((s) => /PRUEBA Sitio [AB]/.test(s.name))) fallas.push('el supervisor lee sitios que no tiene asignados');
      aud.anota(`  - filas leídas por rol: ${JSON.stringify(cuenta)}`);
      if (fallas.length) throw new Error(fallas.join(' · '));
      return 'ninguna lectura fuera de lo que le toca a cada rol';
    });

    // ---------- Prueba fija de cierre: cambio de usuario en el mismo teléfono ----------
    await paso('Cierre-4 Cambio de usuario en el mismo teléfono: la ficha de avisos pasa al nuevo y al anterior ya no le llegan ahí', [], async () => {
      const ficha = `ficha-de-prueba-${uuid()}`, tel = uuid();
      const reg = (q) => q.rpc('register_device_token', { p_token: ficha, p_platform: 'android', p_device_id: tel, p_device_label: 'Guion', p_app_version: 'guion' });
      await reg(gb);
      const antes = sql(`select string_agg(user_id::text, ',') from public.device_tokens where token = '${ficha}'`);
      await reg(supervisor);
      const despues = sql(`select string_agg(user_id::text, ',') from public.device_tokens where token = '${ficha}'`);
      const delTel = sql(`select string_agg(distinct user_id::text, ',') from public.device_tokens where device_id = '${tel}'`);
      if (antes !== gb.id) throw new Error(`la ficha no quedó a nombre del guarda: ${antes}`);
      if (despues !== yoSup.id) throw new Error(`tras cambiar de usuario la ficha quedó a nombre de: ${despues}`);
      if (delTel !== yoSup.id) throw new Error(`el teléfono quedó con fichas de: ${delTel}`);
      sql(`delete from public.device_tokens where token = '${ficha}'`);
      return 'una sola ficha por teléfono, a nombre de quien entró de último';
    });

    // ---------- Prueba fija de cierre: Sin señales y alarma que nadie responde ----------
    let roja = null, nace = 0;
    await paso('Cierre-3 Un guarda en turno deja de reportar: sale "Sin señales" y se ve en Alertas del supervisor y del administrador', [sup, adm], async () => {
      await entrar(admin, S, gc, porton); await gc.conSenal();
      await dormir(70e3); gc.sinSenal(); const t0 = Date.now();
      const a = await esperar('sale Sin señales', async () => (await alertas(admin, S, '&case_state=neq.closed')).find((x) => /Sin señales/i.test(x.title) && new Date(x.created_at).getTime() > t0 - 1000), { max: 720, cada: 6 });
      const m = (new Date(a.created_at).getTime() - t0) / 60e3;
      for (const p of [sup, adm]) { await pantalla(p, /Alertas/); await ui.see(p, /Sin señales/i, { timeout: 30000 }); }
      void a;
      return `${a.severity} a los ${m.toFixed(1)} min de callar · ${a.title} · ${(a.detail || '').slice(0, 120)}`;
    });
    await paso('Cierre-2 Alarma roja que nadie responde durante 19 min (puesto que quedó solo): vuelve a sonar cada 5 min y sube sola; queda escrito a quién le sonó y cuándo', [sup, mon, adm], async () => {
      await entrar(admin, S, gb, garita); await gb.conSenal(); await dormir(15e3);
      await gb.puesto(garita, 'delivery'); gb.sinSenal(); const t1 = Date.now();
      roja = await esperar('nace la roja', async () => (await alertas(admin, S, '&case_state=neq.closed')).find((x) => x.post_id === garita && /Puesto sin guarda/.test(x.title) && x.severity === 'red' && new Date(x.created_at).getTime() > t1 - 5000), { max: 480, cada: 5 });
      nace = new Date(roja.created_at).getTime();
      const lee = async () => ({ timbres: await admin.rpc('alert_rings', { p_alert: roja.id }), fila: (await admin.get(`alerts?id=eq.${roja.id}&select=severity,case_state,escalated_at,resolved_at,reviewed_at,title`))[0] });
      const marcas = [];
      for (const min of [1, 6, 11.5, 19.5]) {
        await dormir(Math.max(0, nace + min * 60e3 - Date.now()));
        const x = await lee(); const veces = Math.max(0, ...(x.timbres || []).map((r) => r.ring || 0));
        marcas.push({ min, filas: (x.timbres || []).length, veces, sev: x.fila.severity, subio: x.fila.escalated_at ? hm(x.fila.escalated_at) : null, cerrada: !!(x.fila.resolved_at || x.fila.reviewed_at) });
      }
      const fin = await lee();
      aud.anota(`  - nació ${hm(nace)} · marcas: ${JSON.stringify(marcas)}`);
      aud.anota(`  - timbres: ${JSON.stringify((fin.timbres || []).map((r) => `${r.ring}:${r.role}:${String(r.at).slice(11, 19)}:${r.state}`))}`);
      if (marcas[3].cerrada) throw new Error('la alarma se cerró sola sin que nadie respondiera y con el puesto todavía vacío');
      if (!(marcas[1].veces > marcas[0].veces && marcas[2].veces > marcas[1].veces && marcas[3].veces > marcas[2].veces)) throw new Error(`no volvió a sonar cada 5 min: veces que sonó al minuto 1, 6, 11.5 y 19.5 = ${marcas.map((x) => x.veces).join(', ')}`);
      if (!fin.fila.escalated_at) throw new Error('a los 19.5 min sin respuesta no había subido al administrador (le toca a los 18)');
      for (const p of [sup, mon, adm]) { const t = await pantalla(p, p.role === 'monitoreo' ? null : /Alertas/); if (!/Puesto sin guarda/i.test(t)) throw mal(`${p.role} no la ve`, t); }
      return `veces que sonó: ${marcas.map((x) => `min ${x.min}: ${x.veces}`).join(' · ')} · subió ${hm(fin.fila.escalated_at)}`;
    });
    void garita; void monitoreo;
  } finally {
    sql(`delete from public.site_presence_timing where site_id = '${S.id}' and kind = 'gps'`);
    await limpiar(admin, S, [ga, gb, gc]).catch((e) => aud.anota(`  - limpieza: ${String(e.message).slice(0, 150)}`));
    await soltarTelefonos(admin, [ga, gb, gc]);
  }
  const malos = resultados.filter((r) => !r.bien).length;
  aud.anota(`\n**${resultados.length - malos} bien, ${malos} mal.**`);
  if (malos) process.exitCode = 1;
};
