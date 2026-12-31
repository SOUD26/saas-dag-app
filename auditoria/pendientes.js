// Ayudas de los guiones "pendientes-*": sitio propio con puestos en la copia de Seguridad Guatemala (staging), un guarda
// simulado por la misma puerta que usa el teléfono (inicio, recepción, latido, respuesta) y pasos que no se frenan entre sí.
const crypto = require('crypto');
const { execFileSync } = require('child_process');
const GEO = { lat: 14.6407, lng: -90.5133 };
const uuid = () => crypto.randomUUID();
const dormir = (ms) => new Promise((r) => setTimeout(r, ms));
const min = (desde) => Math.round((Date.now() - new Date(desde).getTime()) / 6000) / 10;
const PERMS = { location: 'ok', gps_on: true, notifications: true, battery_ok: true };

module.exports = (aud) => {
  const resultados = [];
  // Persona por API que vuelve a entrar antes de que venza su permiso (5 min en staging).
  function persona(rol, n = 1) {
    let s = null, hasta = 0;
    const ya = async () => {
      // Las órdenes al teléfono (auditoria/telefono.js) congelan este proceso, a veces minutos, y mientras tanto el servidor
      // cierra la conexión guardada. Sin esta vuelta Node no se entera y pide por la conexión muerta: "fetch failed".
      await new Promise((r) => setImmediate(r));
      if (!s || Date.now() > hasta) { s = await aud.comoPersona(rol, 'sg', n); hasta = Date.now() + 200e3; }
      return s;
    };
    const p = { ya };
    for (const f of ['get', 'rpc', 'patch', 'post']) p[f] = async (...a) => (await ya())[f](...a);
    return p;
  }
  async function esperar(que, fn, { max = 120, cada = 5 } = {}) {
    const fin = Date.now() + max * 1000;
    while (Date.now() < fin) {
      const r = await fn().catch((e) => { if (e.status >= 500) return null; throw e; });
      if (r) return r;
      await dormir(cada * 1000);
    }
    throw new Error(`se esperó ${max} s y no pasó: ${que}`);
  }
  // Un paso de la lista de Isaac: queda ✅ o ❌ con captura de quienes miran, y el guion sigue.
  async function paso(nombre, personas, fn) {
    const slug = nombre.toLowerCase().normalize('NFD').replace(/[^a-z0-9]+/g, '-').slice(0, 48);
    let bien = true;
    try {
      const nota = await fn();
      aud.anota(`- ✅ ${nombre}${nota ? `: ${nota}` : ''}`);
    } catch (e) {
      bien = false;
      aud.anota(`- ❌ ${nombre}: ${String(e.message).slice(0, 500)}`);
      if (e.screen) aud.anota(`  - pantalla: ${e.screen.replace(/\s+/g, ' ').slice(0, 900)}`);
    }
    resultados.push({ nombre, bien });
    for (const p of personas) await aud.captura(p, `${slug}-${p.role}${bien ? '' : '-FALLO'}`).catch(() => {});
    return bien;
  }
  // Guarda: sitio y puesto se reciben como en el teléfono; el latido sale cada minuto hasta que se le "corta" la señal.
  function guarda(n) {
    const p = persona('guard', n);
    let reloj = null, extra = {};
    const latido = async (mas = {}) => {
      const r = await p.rpc('guard_beat_ticket', {
        p_ticket: g.boleto, p_id: uuid(), p_at: new Date().toISOString(), p_lat: GEO.lat, p_lng: GEO.lng, p_accuracy_m: 8,
        p_battery: 80, p_charging: false, p_perms: { ...PERMS, ...(mas.perms || extra.perms || {}) }, p_app_build: 'guion',
        p_phone_model: 'Guion', p_android: '14', p_power: mas.power || { v: 1 },
      });
      g.ultimo = new Date().toISOString();
      return r;
    };
    const g = {
      ...p, latido, boleto: null, ultimo: null, telefono: uuid(),
      // La empresa exige teléfonos registrados: el guarda pide registrar el suyo y el administrador lo aprueba.
      async preparar(admin) {
        const yo = await p.ya();
        g.id = yo.id; g.nombre = yo.nombre;
        const etiqueta = `Guion ${g.telefono.slice(0, 8)}`;
        await p.rpc('phone_request', { p_phone_key: g.telefono, p_label: etiqueta, p_ready: PERMS });
        g.registro = (await admin.rpc('phones_list', { p_company: yo.company_id })).find((f) => f.label === etiqueta).id;
        await admin.rpc('phone_decide', { p_id: g.registro, p_approve: true });
        g.boleto = await p.rpc('panic_ticket_issue', { p_phone_key: g.telefono });
      },
      iniciar: (sitio) => p.rpc('record_verification', {
        p_client_id: uuid(), p_site_id: sitio, p_device_id: null, p_kind: 'shift_start', p_method: 'password_fallback',
        p_face_score: null, p_matched_guard_id: null, p_lat: GEO.lat, p_lng: GEO.lng, p_fallback_reason: 'reconocimiento facial no instalado',
        p_photo_path: null, p_happened_at: new Date().toISOString(), p_phone_key: g.telefono,
      }),
      puesto: (post, kind = 'reception') => p.rpc('record_handover', { p_client_id: uuid(), p_post_id: post, p_kind: kind, p_items: [], p_phone_key: g.telefono }),
      conSenal(perms) {
        extra = { perms }; clearInterval(reloj);
        reloj = setInterval(() => latido().catch((e) => aud.anota(`  - latido de ${g.nombre} falló: ${e.message.slice(0, 120)}`)), 60e3);
        return latido();
      },
      sinSenal() { clearInterval(reloj); reloj = null; },
      corte: (motivo, desde) => ({ v: 1, reason: motivo, from: new Date(new Date(desde).getTime() + 5000).toISOString(), to: new Date(Date.now() - 3000).toISOString(), battery: 79 }),
    };
    return g;
  }
  async function sitio(admin, nombre, puestos, guardas, supervisores) {
    const { company_id } = await admin.ya();
    const previo = await admin.get(`sites?company_id=eq.${company_id}&name=eq.${encodeURIComponent(nombre)}&select=id`);
    const id = previo[0] ? previo[0].id : await admin.rpc('save_site', {
      p_site_id: null, p_submit: false,
      p_payload: { name: nombre, ...GEO, radius_m: 300, address: 'Sitio de prueba de Claude (no es real)',
        posts: puestos.map((name) => ({ name, cover_from: '06:00', shift_hours: 12, guards_required: 1 })) },
    });
    await admin.patch(`sites?id=eq.${id}`, { active: true });
    const posts = await admin.get(`site_posts?site_id=eq.${id}&active=eq.true&select=id,name&order=name`);
    await admin.rpc('set_site_guards', { p_site: id, p_items: guardas.map((g) => ({ guard_id: g, post_id: posts[0].id })) });
    await admin.rpc('set_site_supervisors', { p_site: id, p_supervisor_ids: supervisores });
    return { id, nombre, posts, puesto: (n) => posts.find((x) => x.name === n).id };
  }
  // Entra quien tiene turno (docs/disenos/entra-quien-tiene-turno.md): si a esta hora ese puesto no le toca, administración le carga su
  // turno, como en la web, y cancela el que choque (el de quien va a cubrir no choca). A quien ya le toca, por turno o porque lo mandaron a cubrir, no le carga nada.
  // Devuelve el turno que cargó.
  async function leToca(admin, s, g, post, horas = 8, desdeMin = 0.5) {
    const mio = ((await g.rpc('guard_context')).sites || []).find((x) => x.site_id === s.id);
    if (mio && (mio.entries || []).some((e) => e.post_id === post && e.ok)) return;
    const { company_id } = await admin.ya();
    const desde = new Date(Date.now() - desdeMin * 60e3).toISOString(), hasta = new Date(Date.now() + horas * 3600e3).toISOString();
    for (const t of await admin.get(`shifts?company_id=eq.${company_id}&cancelled=eq.false&ends_at=gt.${desde}&starts_at=lt.${hasta}&or=(guard_id.eq.${g.id},and(post_id.eq.${post},is_cover.eq.false))&select=id`)) {
      await admin.patch(`shifts?id=eq.${t.id}`, { cancelled: true });
    }
    return (await admin.post('shifts', { company_id, site_id: s.id, guard_id: g.id, post_id: post, notes: 'Prueba de Claude', starts_at: desde, ends_at: hasta }))[0];
  }
  async function entrar(admin, s, g, post) { await leToca(admin, s, g, post); await g.iniciar(s.id); return g.puesto(post); }
  // `color` y `grupo` son los que pinta la app (alert_card). `severity` es con qué nació: no cambia porque alguien vaya en camino.
  const alertas = async (quien, s, extra = '') => (await quien.get(`alerts?site_id=eq.${s.id}&order=created_at.desc${extra}&select=id,case_no,title,detail,severity,case_state,cover_state,post_id,created_at,closed_at,related_alert_id,source,review_pending,resolved_at,reviewed_at,cause_ended_at,alert_card`))
    .map(({ alert_card: c, ...a }) => ({ ...a, color: c.color, grupo: c.group }));
  // Solo en la base desechable de auditoria-local: hace que un guarda lleve `horas` en el puesto.
  function atrasarRecepcion(guardaId, horas) {
    const db = process.env.E2E_DB_URL || '';
    if (!/@(127\.0\.0\.1|localhost):/.test(db)) throw new Error('Atrasar una recepción solo se permite en la base local de la corrida');
    execFileSync('psql', [db, '-q', '-v', 'ON_ERROR_STOP=1', '-v', `g=${guardaId}`, '-v', `h=${Number(horas)}`],
      { input: "update public.post_handovers set created_at = created_at - make_interval(hours => :h) where actor_id = :'g' and kind = 'reception';\n"
        // La app nunca cambia un acta, así que la base no recalcula la estancia: aquí se atrasa con ella. Es la que dice desde cuándo está.
        + "update public.post_stays s set since = h.created_at from public.post_handovers h where h.id = s.reception_id and h.actor_id = :'g';\n" });
  }
  // Al terminar: nada borrado; casos cerrados con nota, turnos cancelados y sitio apagado.
  async function limpiar(admin, s, guardas) {
    for (const g of guardas) {
      g.sinSenal();
      const v = await admin.rpc('duty_close_preview', { p_site: s.id, p_guard: g.id }).catch(() => null);
      if (v && v.reception_id) await admin.rpc('duty_close_by_admin', { p_reception: v.reception_id, p_reason: 'Fin de la prueba de Claude' }).catch((e) => aud.anota(`  - limpieza: ${e.message.slice(0, 150)}`));
    }
    for (const t of await admin.get(`shifts?site_id=eq.${s.id}&cancelled=eq.false&select=id`)) {
      await admin.patch(`shifts?id=eq.${t.id}`, { cancelled: true }).catch((e) => aud.anota(`  - limpieza turno: ${e.message.slice(0, 150)}`));
    }
    for (const a of await alertas(admin, s, '&case_state=neq.closed')) {
      await admin.rpc('case_close', { p_alert_id: a.id, p_outcome: 'justified', p_note: 'Prueba de Claude en staging' }).catch((e) => aud.anota(`  - limpieza caso: ${e.message.slice(0, 150)}`));
    }
    await admin.rpc('set_site_guards', { p_site: s.id, p_items: [] });
    await admin.rpc('set_site_supervisors', { p_site: s.id, p_supervisor_ids: [] });
    await admin.patch(`sites?id=eq.${s.id}`, { active: false });
  }
  async function pantalla(p, pestana) {
    await aud.ui.recargar(p);
    if (pestana) await aud.ui.tap(p, pestana, { wait: 3500 });
    return aud.ui.text(p);
  }
  const soltarTelefonos = async (admin, guardas) => {
    for (const g of guardas) if (g.registro) await admin.rpc('phone_decide', { p_id: g.registro, p_approve: false }).catch((e) => aud.anota(`  - teléfono: ${e.message.slice(0, 150)}`));
  };
  return { soltarTelefonos, atrasarRecepcion, GEO, uuid, dormir, min, persona, esperar, paso, guarda, sitio, leToca, entrar, alertas, limpiar, pantalla, resultados };
};
