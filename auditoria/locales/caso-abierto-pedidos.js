// modo: simular
// Diseño docs/disenos/el-caso-abierto-no-se-pide-solo.md, casos C1, C2, C4, C5, C6, C7 y C24: un caso abierto en pantalla pide
// solo cuando algo cambió, y lo que cambia se ve a tiempo. Administración, supervisor y monitoreo miran a la vez el mismo pánico.
// Los pedidos se cuentan en el navegador, contra lo que pide el panel de esa misma persona sin nada abierto.
module.exports = async (aud) => {
  const { execFileSync } = require('child_process');
  const { GEO, uuid, dormir, persona, esperar, paso, guarda, sitio, limpiar, soltarTelefonos, pantalla, resultados, entrar } = require('../pendientes')(aud);
  const { ui } = aud;
  const MEDIR = 60; // segundos que se cuenta
  // Pedidos de más que puede costar el caso abierto en ese rato. Es una cantidad y no "tantas veces el panel": el caso cuesta lo
  // mismo aunque el panel pida menos (el PR 326 le quitó 6 por minuto, y con el tope en veces salió en rojo sin pedir nada más).
  const DE_MAS = 13;
  const ROJA = /VER CASO Y MÁS OPCIONES/;
  const admin = persona('company_admin'), supervisor = persona('supervisor'), monitoreo = persona('monitoreo');
  const ga = guarda(1), gb = guarda(2);
  for (const g of [ga, gb]) await g.preparar(admin);
  const yoSup = await supervisor.ya();
  await monitoreo.ya();
  const S = await sitio(admin, 'PRUEBA Pendientes', ['Garita principal', 'Portón'], [ga.id, gb.id], [yoSup.id]);
  // Sin estos números, en los minutos 6, 16, 26… nace "Sitio sin números de emergencia" y las listas se recargan a media cuenta.
  await admin.rpc('save_site_emergency', { p_site_id: S.id, p_items: [{ kind: 'police', label: 'Policía', phone: '110' }, { kind: 'fire', label: 'Bomberos', phone: '123' }] });
  const sql = (q) => execFileSync('psql', [process.env.E2E_DB_URL, '-At', '-v', 'ON_ERROR_STOP=1', '-c', q], { encoding: 'utf8' }).trim();
  const mal = (texto, t) => Object.assign(new Error(texto), { screen: t });
  const seg = (desde) => (Date.now() - desde) / 1000;

  // Lo que pide cada pantalla a la base, sin contar los permisos previos del navegador (OPTIONS).
  const cuenta = (p) => {
    p.pedidos = [];
    p.page.on('request', (q) => {
      if (/\/rest\/v1\//.test(q.url()) && q.method() !== 'OPTIONS') p.pedidos.push(new URL(q.url()).pathname.replace('/rest/v1/', ''));
    });
  };
  // Lo que la conexión en vivo le avisa a las pantallas: si cambia mientras se cuenta, la cuenta no es de "nada cambió".
  const enVivo = () => sql(`select coalesce(json_object_agg(k, v), '{}') from (
    select 'aviso "' || title || '" ' || id as k, md5(a::text) as v from public.alerts a where site_id = '${S.id}'
    union all select 'mensaje ' || m.id, md5(m::text) from public.alert_messages m join public.alerts a on a.id = m.alert_id where a.site_id = '${S.id}') x`);
  // Un pánico que cambia (llamadas, avisos) hace que el panel relea los pánicos: no invalida la cuenta, pero explica un pedido de más.
  const panicos = () => sql(`select count(*) || ' ' || coalesce(md5(string_agg(e::text, '' order by e.id)), '') from public.panic_events e where e.site_id = '${S.id}'`);
  // Cada 5 minutos el panel de administración vuelve a pedir, además, lo que casi no cambia (`Every.slowPartsRound`): con o sin
  // caso abierto. Si esa vuelta cae en una ventana se le restan SUS pedidos, una sola vez; una segunda vuelta, o cualquier otro
  // pedido, se cuenta. No se vuelve a contar más tarde: a los 2 minutos la pantalla roja sin atender regresa encima del caso
  // (`_reshowAfter`) y lee los pánicos de nuevo.
  const VUELTA_LENTA = ['clients', 'permissions', 'user_permissions', 'guard_repeat_reviews', 'rpc/document_alerts', 'rpc/profile_gaps', 'profiles', 'profiles', 'profiles'];
  const sinVueltaLenta = (rol, lista) => {
    if (rol !== 'company_admin' || !lista.includes('rpc/document_alerts')) return lista;
    const queda = [...lista];
    for (const x of VUELTA_LENTA) if (queda.includes(x)) queda.splice(queda.indexOf(x), 1);
    aud.anota(`  - cayó la vuelta lenta del panel: se restan sus ${lista.length - queda.length} pedidos a ${rol}`);
    return queda;
  };
  // Lo que el caso enseña a cada uno (la misma huella por la que pregunta la app). `avisos` dice qué timbre cambió, si fue eso.
  const roles = { company_admin: admin, supervisor, monitoreo };
  const huella = async (caso) => JSON.stringify(await Promise.all(Object.values(roles).map((q) => q.rpc('alert_case_stamp', { p_alert: caso.id }))));
  const avisos = (caso) => sql(`select coalesce(string_agg(o.kind || ' ' || p.role || ' intentos ' || o.tries || ' ' || coalesce(o.last_error, '-') || (case when o.web_heard_at is null then '' else ' oído' end), '; ' order by o.created_at, p.role), '') from public.push_outbox o join public.profiles p on p.id = o.user_id where o.subject_id in ('${caso.id}', '${caso.source_id}')`);
  // Cada pantalla se entera de un cambio en su siguiente pregunta, hasta 10 s después. Si algo cambió justo antes de contar, una
  // recarga que sí tocaba cae dentro de la cuenta: se empieza cuando el caso lleva una vuelta entera igual.
  const quieto = async (caso) => {
    let ultima = await huella(caso), desde = Date.now(), dijo = avisos(caso);
    const empezo = Date.now();
    while (seg(desde) < 12) {
      if (seg(empezo) > 40) throw new Error(`el caso no dejó de cambiar en 40 s: ${avisos(caso)}`);
      await dormir(1000);
      const ahora = await huella(caso);
      if (ahora === ultima) continue;
      const dice = avisos(caso);
      aud.anota(`  - el caso cambió a los ${seg(empezo).toFixed(0)} s de abierto: ${dijo} → ${dice}`);
      [ultima, desde, dijo] = [ahora, Date.now(), dice];
    }
    return ultima;
  };
  const contar = async (gente, caso) => {
    const igual = caso && await quieto(caso);
    const antes = JSON.parse(enVivo()), panicosAntes = panicos();
    for (const p of gente) p.pedidos = [];
    await dormir(MEDIR * 1000);
    const despues = JSON.parse(enVivo());
    const otros = Object.keys(despues).filter((k) => despues[k] !== antes[k]);
    if (otros.length) throw new Error(`mientras se contaba cambió ${otros.join(', ')}: esta cuenta no sirve para comparar`);
    if (caso && await huella(caso) !== igual) throw new Error(`mientras se contaba cambió el caso: esta cuenta no sirve para comparar. Avisos: ${avisos(caso)}`);
    if (panicos() !== panicosAntes) aud.anota('  - mientras se contaba cambió algún pánico del sitio: el panel los vuelve a leer');
    return Object.fromEntries(gente.map((p) => [p.role, sinVueltaLenta(p.role, [...p.pedidos])]));
  };
  const comparar = (panel, caso) => {
    const lineas = [], pasados = [];
    for (const rol of Object.keys(panel)) {
      const a = panel[rol].length, b = caso[rol].length;
      const porTipo = (lista) => lista.reduce((n, x) => ({ ...n, [x]: (n[x] || 0) + 1 }), {});
      const decir = (n) => Object.entries(n).sort((x, y) => y[1] - x[1]).map(([k, v]) => `${k} ${v}`).join(', ');
      const veces = porTipo(caso[rol]);
      aud.anota(`  - ${rol}, con el panel solo: ${decir(porTipo(panel[rol]))}`);
      aud.anota(`  - ${rol}, con el caso abierto: ${decir(veces)}`);
      if (!veces['rpc/alert_case_stamp']) pasados.push(`${rol} no preguntó por el caso: no lo tenía abierto`);
      if (b > a + DE_MAS) pasados.push(`${rol} pidió ${b} veces y el panel solo ${a}: más de ${DE_MAS} de diferencia`);
      lineas.push(`${rol} ${b} contra ${a}`);
    }
    if (pasados.length) throw new Error(pasados.join(' · '));
    return `en ${MEDIR} s: ${lineas.join(', ')}`;
  };
  // Todos lo ven dentro del plazo, contado desde que pasó. Devuelve cuánto tardó cada uno.
  const venEn = async (gente, re, desde, plazo) => {
    const r = await Promise.all(gente.map(async (p) => {
      while (seg(desde) < plazo + 15) {
        const t = await ui.text(p);
        if (re.test(t)) return { rol: p.role, s: seg(desde) };
        await dormir(200);
      }
      throw mal(`${p.role} no vio ${re}`, await ui.text(p));
    }));
    const texto = r.map((x) => `${x.rol} ${x.s.toFixed(1)} s`).join(', ');
    if (r.some((x) => x.s > plazo)) throw new Error(`pasó de ${plazo} s: ${texto}`);
    return texto;
  };
  const sos = async (g) => {
    const id = uuid();
    await g.rpc('trigger_panic', { p_id: id, p_site_id: S.id, p_lat: GEO.lat, p_lng: GEO.lng });
    return esperar('nace la alerta del pánico', async () => (await admin.get(`alerts?source=eq.panic&source_id=eq.${id}&select=id,case_no,source_id`))[0], { max: 30, cada: 1 });
  };

  try {
    const adm = await aud.entrar('company_admin'), sup = await aud.entrar('supervisor'), mon = await aud.entrar('monitoreo');
    const todos = [adm, sup, mon];
    for (const p of todos) {
      cuenta(p);
      await p.page.setViewportSize({ width: 1280, height: 2600 }); // el expediente entero a la vista
      await ui.tap(p, /^Activar sonido/, { timeout: 8000 }).catch(() => {});
    }
    await entrar(admin, S, ga, S.puesto('Garita principal')); await ga.conSenal();
    await entrar(admin, S, gb, S.puesto('Portón')); await gb.conSenal();
    await dormir(15e3);
    const panel = await contar(todos);

    const al = await sos(ga);
    // Al administrador la pantalla roja le sale a los 2 minutos; a los otros dos, de una vez.
    for (const p of [sup, mon, adm]) await ui.see(p, ROJA, { timeout: 170e3 });
    for (const p of [sup, mon, adm]) {
      await ui.tap(p, ROJA, { wait: 3000 });
      await ui.see(p, new RegExp(`#${al.case_no}\\b`), { timeout: 20e3 });
    }
    await paso('C2 Pánico sin cerrar, abierto en las tres pantallas y sin que nada cambie: casi los mismos pedidos que el panel solo', todos,
      async () => comparar(panel, await contar(todos, al)));

    await paso('C4 El guarda escribe: los tres lo ven en 3 s y queda leído', todos, async () => {
      const texto = 'Ya estoy a salvo en la garita';
      const desde = Date.now();
      await ga.rpc('alert_reply', { p_alert_id: al.id, p_body: texto, p_id: uuid() });
      const r = await venEn(todos, new RegExp(texto), desde, 3);
      for (const [rol, quien] of [['administración', admin], ['supervisor', supervisor], ['monitoreo', monitoreo]]) {
        await esperar(`queda leído para ${rol}`, async () => !(await quien.rpc('alert_unread')).some((x) => x.alert_id === al.id), { max: 15, cada: 1 });
      }
      return `${r}; leído por los tres`;
    });

    await paso('C6 Un aviso del pánico no se pudo entregar: se ve en 12 s', todos, async () => {
      for (const p of todos) if (/\d+ sin recibir/.test(await ui.text(p))) throw mal('ya lo decía antes de la prueba', await ui.text(p));
      const desde = Date.now();
      // El aviso del supervisor queda como cuando Google no lo entrega en tres intentos y su página no lo oyó.
      const n = sql(`with x as (update public.push_outbox set tries = 3, last_error = 'prueba', sent_at = null, web_heard_at = null, claimed_at = null where kind = 'panic' and subject_id in ('${al.id}', '${al.source_id}') and user_id = '${yoSup.id}' returning 1) select count(*) from x`);
      if (n === '0') throw new Error('no había ningún aviso de este pánico para marcar');
      return venEn(todos, /A quién se avisó[^\n]*\d+ sin recibir/, desde, 12);
    });

    await paso('C7 El teléfono manda la cuenta de SMS: se ve en 12 s', todos, async () => {
      const desde = Date.now();
      await ga.rpc('panic_sms_report', { p_id: al.source_id, p_confirmed: 2, p_total: 3, p_at: new Date().toISOString(), p_sending: 0, p_missing: 1, p_unknown: 0, p_rev: 1 });
      return venEn(todos, /Mensaje de texto del teléfono/, desde, 12);
    });

    await paso('C24 Entra otro pánico con el caso abierto en pantalla: la pantalla roja sale encima', [sup, mon], async () => {
      const desde = Date.now();
      const otro = await sos(gb);
      // El primer pánico sigue sin atender: se busca el nombre de quien pidió auxilio en el segundo.
      const segundo = new RegExp(gb.nombre.replace(/[.*+?^${}()|[\]\\]/g, '\\$&'));
      const r = await venEn([sup, mon], segundo, desde, 10);
      await admin.rpc('case_close', { p_alert_id: otro.id, p_outcome: 'justified', p_note: 'Prueba de Claude' });
      for (const p of [sup, mon]) {
        await ui.see(p, /PÁNICO CERRADO A LAS/, { timeout: 60000 });
        await ui.tap(p, /^ENTENDIDO/, { wait: 1500 });
        await esperar(`se va la roja del segundo en ${p.role}`, async () => !segundo.test(await ui.text(p)), { max: 60, cada: 1 });
      }
      return r;
    });

    await paso('C5 Otra persona cierra el caso que los tres miran: cambia en 3 s', todos, async () => {
      const desde = Date.now();
      await admin.rpc('case_close', { p_alert_id: al.id, p_outcome: 'justified', p_note: 'Prueba de Claude' });
      return venEn(todos, /Cerrado · /, desde, 3);
    });
    // El aviso de que se cerró le llega a cada página con su siguiente pregunta de alarmas (cada 15 s) y la hace releer los
    // pánicos: se cuenta después de eso, cuando de verdad ya nada cambia.
    const alarmas = (p) => p.pedidos.filter((x) => x === 'rpc/web_listen').length;
    const antes = todos.map(alarmas);
    await esperar('cada página se entera del cierre', async () => todos.every((p, i) => alarmas(p) > antes[i]), { max: 45, cada: 1 });

    await paso('C1 El caso ya cerrado sigue abierto en las tres pantallas: casi los mismos pedidos que el panel solo', todos,
      async () => comparar(panel, await contar(todos, al)));
  } finally {
    await limpiar(admin, S, [ga, gb]).catch((e) => aud.anota(`  - limpieza: ${String(e.message).slice(0, 150)}`));
    await soltarTelefonos(admin, [ga, gb]);
  }
  const malos = resultados.filter((r) => !r.bien).length;
  aud.anota(`\n**${resultados.length - malos} bien, ${malos} mal.**`);
  if (malos) process.exitCode = 1;
};
