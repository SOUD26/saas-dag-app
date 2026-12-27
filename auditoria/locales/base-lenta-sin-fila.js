// modo: simular
// Diseño docs/disenos/una-consulta-lenta-no-se-amontona.md, caso C20: administración, supervisor y monitoreo con la web abierta y la base
// lenta. Lo que se repite solo no hace fila: una igual en camino, o dos si es urgente, y lo que espera cada página no crece.
module.exports = async (aud) => {
  const fs = require('fs'), path = require('path');
  const { dormir, persona, paso, guarda, sitio, limpiar, soltarTelefonos, resultados } = require('../pendientes')(aud);
  const { ui } = aud;
  const DEMORA = 20e3, LENTA = 10, MUDA = 8; // ms que se atrasa cada respuesta; minutos con la base lenta y sin contestar
  const VUELTA = 55e3; // una vez por minuto, con holgura para el reloj del navegador

  // La misma lista cerrada de lecturas que usa la app: lo demás es un envío y no se cuenta.
  const fuente = fs.readFileSync(path.join(__dirname, '../../lib/util/timed_http.dart'), 'utf8');
  const lecturas = new Set([...fuente.match(/const kReads = \{([\s\S]*?)\};/)[1].replace(/\/\/.*/g, '').matchAll(/'(\w+)'/g)].map((m) => m[1]));
  // Fila "Segundo PR" de la tabla de relojes del diseño: cada 30, 45 o 60 s, todavía con reloj propio.
  const SEGUNDO = /^rpc\/(my_cover_active|my_cover_pending|my_cover_off|supervisors_status|phones_list|guard_relief_status)\b/;
  const URGENTE = (k) => /^rpc\/(web_listen|alert_case_stamp|panic_off_duty_mine)\b/.test(k)
    || (/^panic_events\?/.test(k) && /attended_at=is\.null/.test(k) && !/sender_id=eq\./.test(k))
    || (/^monitor_shifts\?/.test(k) && /ended_at=is\.null/.test(k) && /select=id&/.test(`${k}&`));

  // Dos preguntas son la misma si piden lo mismo; la hora que llevan adentro cambia en cada vuelta y no cuenta.
  const clave = (q) => {
    const u = new URL(q.url());
    const sinHora = (t) => t.replace(/\d{4}-\d\d-\d\dT[\d:.]+(Z|[+-]\d\d:?\d\d)?/g, 'HORA');
    const consulta = [...u.searchParams].map(([a, b]) => `${a}=${sinHora(b)}`).sort().join('&');
    return `${u.pathname.replace('/rest/v1/', '')}?${consulta}${q.method() === 'POST' ? sinHora(q.postData() || '') : ''}`;
  };
  const esLectura = (q) => {
    const n = new URL(q.url()).pathname.split('/rest/v1/')[1];
    return n !== undefined && (n.startsWith('rpc/') ? lecturas.has(n.slice(4)) : q.method() === 'GET' || q.method() === 'HEAD');
  };

  // La base lenta se hace en el navegador: así las tres páginas la sufren igual y la base de la prueba sigue sana.
  const freno = { demora: 0, muda: false };
  const mirar = async (p) => {
    p.enCamino = new Map(); // pedido → clave
    p.salidas = []; // [hora, clave]
    p.tope = new Map(); // clave → las más que hubo a la vez
    p.page.on('request', (q) => {
      if (!esLectura(q)) return;
      const k = clave(q);
      p.enCamino.set(q, k);
      p.salidas.push([Date.now(), k]);
      p.tope.set(k, Math.max(p.tope.get(k) || 0, [...p.enCamino.values()].filter((x) => x === k).length));
    });
    for (const fin of ['requestfinished', 'requestfailed']) p.page.on(fin, (q) => p.enCamino.delete(q));
    await p.page.route(/\/rest\/v1\//, async (r) => {
      const q = r.request();
      if (q.method() === 'OPTIONS' || !esLectura(q)) return r.continue().catch(() => {});
      if (freno.muda) return undefined; // nunca contesta: la página decide cuándo deja de esperar
      if (freno.demora) await dormir(freno.demora);
      return freno.muda ? undefined : r.continue().catch(() => {}); // ya cancelada por la página: no hay a quién contestar
    });
  };
  const limpia = (gente) => { for (const p of gente) { p.salidas = []; p.tope.clear(); } };
  const corto = (k) => k.slice(0, 170);
  const fila = (gente) => gente.flatMap((p) => [...p.tope]
    .filter(([k, n]) => !SEGUNDO.test(k) && n > (URGENTE(k) ? 2 : 1))
    .map(([k, n]) => `${p.role}: ${n} a la vez de ${corto(k)}`));
  const ver = (malos) => { if (malos.length) { for (const m of malos) aud.anota(`  - ${m}`); throw new Error(`${malos.length} lecturas hicieron fila`); } };

  const admin = persona('company_admin'), supervisor = persona('supervisor');
  const ga = guarda(1);
  await ga.preparar(admin);
  const yoSup = await supervisor.ya();
  const S = await sitio(admin, 'PRUEBA Pendientes', ['Garita principal'], [ga.id], [yoSup.id]);
  // Sin estos números, en los minutos 6, 16, 26… nace "Sitio sin números de emergencia" y descuadra la cuenta.
  await admin.rpc('save_site_emergency', { p_site_id: S.id, p_items: [{ kind: 'police', label: 'Policía', phone: '110' }, { kind: 'fire', label: 'Bomberos', phone: '123' }] });

  try {
    const todos = [];
    for (const rol of ['company_admin', 'supervisor', 'monitoreo']) todos.push(await aud.entrar(rol));
    for (const p of todos) {
      await ui.tap(p, /^Activar sonido/, { timeout: 8000 }).catch(() => {}); // con sonido la página pregunta por sus alarmas
      await mirar(p);
    }
    await ga.iniciar(S.id); await ga.puesto(S.puesto('Garita principal')); await ga.conSenal();
    await dormir(30e3);

    await paso('C20 Con la base sana, 2 min: cada página pregunta por sus alarmas cada 15 s, aunque tenga dos relojes', todos, async () => {
      limpia(todos);
      await dormir(120e3);
      const veces = todos.map((p) => p.salidas.filter(([, k]) => /^rpc\/web_listen/.test(k)).length);
      const texto = todos.map((p, i) => `${p.role} ${veces[i]}`).join(', ');
      if (veces.some((n) => n < 7 || n > 9)) throw new Error(`tocaban 8: ${texto}`);
      return texto;
    });

    await paso(`C20 Cada respuesta tarda 20 s, durante ${LENTA} min: nada hace fila y lo que espera cada página no crece`, todos, async () => {
      freno.demora = DEMORA;
      await dormir(30e3); // lo que ya venía en camino con la base sana
      limpia(todos);
      const mitades = todos.map(() => [0, 0]);
      for (let s = 0; s < LENTA * 60; s++) {
        const m = s < LENTA * 30 ? 0 : 1;
        todos.forEach((p, i) => { mitades[i][m] = Math.max(mitades[i][m], p.enCamino.size); });
        await dormir(1000);
      }
      for (const p of todos) {
        if (!p.salidas.some(([, k]) => /^rpc\/web_listen/.test(k))) throw new Error(`${p.role} no preguntó por sus alarmas: la prueba no sirve`);
        if (!p.salidas.some(([, k]) => /^panic_events/.test(k) && URGENTE(k))) throw new Error(`${p.role} no preguntó por los pánicos: la prueba no sirve`);
      }
      ver(fila(todos));
      const texto = todos.map((p, i) => `${p.role} ${mitades[i][0]} y luego ${mitades[i][1]}`).join(', ');
      if (mitades.some(([a, b]) => b > a)) throw new Error(`creció lo que espera la página: ${texto}`);
      return `lo más que esperó cada página en cada mitad: ${texto}`;
    });

    await paso(`C20 La base no contesta nada, durante ${MUDA} min: desde el minuto 3, cada lectura normal sale como mucho una vez por minuto`, todos, async () => {
      freno.muda = true;
      limpia(todos);
      const desde = Date.now() + 180e3;
      await dormir(MUDA * 60e3);
      const seguidas = [];
      for (const p of todos) {
        const horas = new Map();
        for (const [t, k] of p.salidas) if (t >= desde && !SEGUNDO.test(k) && !URGENTE(k)) horas.set(k, [...(horas.get(k) || []), t]);
        if (!horas.size) throw new Error(`${p.role} no volvió a preguntar nada: la prueba no sirve`);
        for (const [k, h] of horas) {
          const menor = Math.min(...h.slice(1).map((t, i) => t - h[i]));
          if (menor < VUELTA) seguidas.push(`${p.role}: a los ${Math.round(menor / 1000)} s otra vez ${corto(k)}`);
        }
      }
      ver([...fila(todos), ...seguidas]);
      for (const p of todos) {
        const t = await ui.text(p);
        if (!/No se pudo actualizar/.test(t)) throw Object.assign(new Error(`${p.role} no dice que no se pudo actualizar`), { screen: t });
      }
      return `esperando al final: ${todos.map((p) => `${p.role} ${p.enCamino.size}`).join(', ')}`;
    });

    await paso('C13 La base vuelve a contestar: cada página se pone al día sola', todos, async () => {
      Object.assign(freno, { muda: false, demora: 0 });
      await dormir(100e3); // lo que quedó sin respuesta vence a los 25 s, y la siguiente sale al minuto como mucho
      for (const p of todos) {
        const t = await ui.text(p);
        if (/No se pudo actualizar/.test(t)) throw Object.assign(new Error(`${p.role} sigue sin actualizarse`), { screen: t });
      }
    });
  } finally {
    Object.assign(freno, { muda: false, demora: 0 });
    await limpiar(admin, S, [ga]).catch((e) => aud.anota(`  - limpieza: ${String(e.message).slice(0, 150)}`));
    await soltarTelefonos(admin, [ga]);
  }
  const malos = resultados.filter((r) => !r.bien).length;
  aud.anota(`\n**${resultados.length - malos} bien, ${malos} mal.**`);
  if (malos) process.exitCode = 1;
};
