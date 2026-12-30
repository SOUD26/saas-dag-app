// modo: simular
// Caso C321 de docs/disenos/un-puesto-un-guarda-en-la-ficha.md, en la web con administrador: se crea un sitio con dos puestos,
// se ve la ayuda y el aviso de las horas, y el sitio guardado muestra los dos puestos. Al final, lo que recibe un APK viejo que
// todavía manda dos guardas a la vez.
module.exports = async (aud) => {
  const { execFileSync } = require('child_process');
  const { GEO, dormir, persona, paso, guarda, limpiar, soltarTelefonos, pantalla, resultados } = require('../pendientes')(aud);
  const { ui } = aud;
  const admin = persona('company_admin'), supervisor = persona('supervisor');
  const ga = guarda(1);
  await ga.preparar(admin);
  const yoSup = await supervisor.ya();
  const SITIO = 'PRUEBA Dos puestos';
  const AYUDA = '¿Necesita dos guardas al mismo tiempo? Agregue dos puestos, por ejemplo Garita 1 y Garita 2.';
  const sql = (q) => execFileSync('psql', [process.env.E2E_DB_URL, '-At', '-v', 'ON_ERROR_STOP=1', '-c', q], { encoding: 'utf8' }).trim();
  const mal = (texto, t) => Object.assign(new Error(texto), { screen: t });
  const corta = (t) => t.replace(/\s+/g, ' ');
  const lee = async (p, frase) => { for (let i = 0; i < 12; i++) { if (corta(await ui.text(p)).includes(frase)) return frase; await dormir(700); } throw mal(`no se lee "${frase}"`, await ui.text(p)); };
  const noLee = async (p, re) => { const t = await ui.text(p); if (re.test(t)) throw mal(`todavía se lee ${re}`, t); };
  // En la ficha, la capa de lectura de Flutter tapa los campos y los botones: se tocan por su lugar en la pantalla, como un dedo.
  const toca = async (p, cosa, espera = 1200) => {
    await cosa.waitFor({ timeout: 15000 });
    const b = await cosa.boundingBox();
    await p.page.mouse.click(b.x + b.width / 2, b.y + b.height / 2);
    await p.page.waitForTimeout(espera);
  };
  const boton = (p, re) => p.page.getByRole('button', { name: re }).first();
  const escribe = async (p, casilla, valor, cual = 0) => {
    await toca(p, p.page.getByRole('textbox', { name: casilla }).nth(cual), 500);
    await p.page.keyboard.press('Control+A'); await p.page.keyboard.type(valor, { delay: 25 });
    await p.page.keyboard.press('Tab'); // sale del campo: tocar dos veces seguidas el mismo, con la capa de lectura, lo deja sin teclado
    await p.page.waitForTimeout(700);
  };
  let S = null;
  try {
    const adm = await aud.entrar('company_admin', 'sg', { geo: GEO }), sup = await aud.entrar('supervisor', 'sg', { geo: GEO });
    aud.anota(`  - ${(await ui.text(adm)).match(/build \d+[^\n]*|v\d+\.\d+[^\n]*/i)?.[0] || 'la pantalla de inicio no dice la versión'}`);
    await adm.page.setViewportSize({ width: 1280, height: 3000 }); // la ficha entera a la vista, sin deslizar

    await paso('C321a Sitio nuevo: no está "Guardas a la vez"; están la ayuda y "Guardas que se turnan este puesto"', [adm], async () => {
      await pantalla(adm, /^Sitios/);
      await ui.tap(adm, /^Nuevo sitio/, { wait: 4000 });
      await lee(adm, AYUDA); await lee(adm, 'Guardas que se turnan este puesto'); await lee(adm, 'Está uno a la vez. Cuente también al descansero.');
      await noLee(adm, /Guardas a la vez|Plantilla del puesto/);
    });
    await paso('C321b "Personalizado" deja las mismas horas y no avisa; con turnos de 10 avisa, y con 12 se quita', [adm], async () => {
      await toca(adm, adm.page.getByText(/24x24/).first(), 1500); await toca(adm, adm.page.getByRole('menuitem', { name: /^Personalizado$/ }).first(), 1500);
      await lee(adm, 'Si "Desde" y "Hasta" son iguales, el puesto cubre 24 horas.');
      await noLee(adm, /El puesto cubre \d/);
      await escribe(adm, /Horas\/turno/, '10');
      const t = corta(await ui.text(adm)).match(/El puesto cubre 24 horas \([^)]*\) y con turnos de 10 quedan 4 horas sin turno\. Ponga 8 o 12 en «Horas\/turno», o cambie el horario\. Puede guardarlo así, pero el aviso de que falta el relevo podría salir a una hora equivocada\./);
      if (!t) throw mal('no sale el aviso de las horas', await ui.text(adm));
      await aud.captura(adm, 'C321b-aviso-de-las-horas');
      await escribe(adm, /Horas\/turno/, '12');
      await noLee(adm, /El puesto cubre \d/);
      return t[0];
    });
    await paso('C321c Se agrega un segundo puesto y se crea el sitio: se ven los dos, y en la base cada uno lleva un guarda a la vez', [adm], async () => {
      await escribe(adm, /Nombre del sitio/, SITIO);
      await toca(adm, boton(adm, /Usar mi ubicación/), 5000);
      await toca(adm, boton(adm, /Agregar puesto/), 2000);
      await escribe(adm, /Nombre del puesto/, 'Garita 1', 0);
      await escribe(adm, /Nombre del puesto/, 'Garita 2', 1);
      await aud.captura(adm, 'C321c-ficha-con-dos-puestos');
      const guardo = adm.page.waitForResponse((r) => /\/rpc\/save_site(\?|$)/.test(r.url()), { timeout: 30000 });
      await toca(adm, boton(adm, /Crear sitio/), 0);
      const resp = await guardo; if (!resp.ok()) throw new Error(`guardar respondió ${resp.status()}: ${(await resp.text()).slice(0, 300)}`);
      if (/guards_on_duty/.test(resp.request().postData() || '')) throw new Error('la ficha todavía manda guards_on_duty');
      const [sitio] = await admin.get(`sites?name=eq.${encodeURIComponent(SITIO)}&select=id`);
      const posts = await admin.get(`site_posts?site_id=eq.${sitio.id}&active=eq.true&select=id,name,guards_on_duty,shift_hours&order=sort_order`);
      S = { id: sitio.id, posts };
      const base = posts.map((p) => `${p.name}: ${p.guards_on_duty} a la vez`).join(', ');
      if (base !== 'Garita 1: 1 a la vez, Garita 2: 1 a la vez') throw new Error(`en la base quedó ${base}`);
      await dormir(3000);
      await pantalla(adm, /^Sitios/); await ui.tapText(adm, new RegExp(SITIO), { wait: 5000 });
      await ui.tap(adm, /^Personal y puestos/, { wait: 1500 }); await ui.tap(adm, /^Puestos/, { wait: 3000 });
      await lee(adm, 'Garita 1'); await lee(adm, 'Garita 2');
      return base;
    });
    if (!S) throw new Error('sin el sitio no se puede seguir');
    await paso('C320 "De turno ahora": el nombre de quien está en Garita 1 y "Garita 2 sin guarda", sin contar cupo', [adm, sup], async () => {
      await admin.rpc('set_site_guards', { p_site: S.id, p_items: [{ guard_id: ga.id, post_id: S.posts[0].id }] });
      await admin.rpc('set_site_supervisors', { p_site: S.id, p_supervisor_ids: [yoSup.id] });
      // El supervisor ve un solo sitio: así "Abrir el sitio" en su Inicio abre este.
      for (const x of await admin.get('sites?name=in.("PRUEBA Sitio A","PRUEBA Sitio B")&select=id')) await admin.rpc('set_site_supervisors', { p_site: x.id, p_supervisor_ids: [] });
      await ga.iniciar(S.id); await ga.puesto(S.posts[0].id); await ga.conSenal();
      await pantalla(adm, /^Sitios/); await ui.tapText(adm, new RegExp(SITIO), { wait: 5000 });
      await ui.recargar(sup); await pantalla(sup, /Inicio/); await ui.tap(sup, /^Abrir el sitio$/, { wait: 6000 });
      for (const p of [adm, sup]) { await lee(p, 'Garita 2 sin guarda'); await lee(p, ga.nombre); await noLee(p, /nadie · 0 de|\b\d de 1\b/); }
    });
    await paso('C303 Un APK viejo que manda 2 guardas a la vez lee qué pasó y qué hacer, y no se guarda nada', [], async () => {
      const antes = sql(`select string_agg(name || guards_on_duty, ',' order by sort_order) from public.site_posts where site_id = '${S.id}'`);
      const dijo = await admin.rpc('save_site', { p_site_id: S.id, p_submit: false, p_payload: { name: `${SITIO} cambiado`, ...GEO, radius_m: 100,
        posts: S.posts.map((x, i) => ({ id: x.id, name: x.name, cover_from: '07:00', cover_to: '07:00', shift_hours: 12, guards_required: 2, guards_on_duty: i + 1 })) } })
        .then(() => 'lo aceptó', (e) => e.message);
      if (!dijo.includes('El puesto «Garita 2» lleva un solo guarda a la vez.') || !dijo.includes('agregue otro puesto, por ejemplo Garita 1 y Garita 2.')) throw new Error(dijo.slice(0, 400));
      const ahora = sql(`select string_agg(name || guards_on_duty, ',' order by sort_order) from public.site_posts where site_id = '${S.id}'`);
      if (ahora !== antes || sql(`select name from public.sites where id = '${S.id}'`) !== SITIO) throw new Error(`cambió algo: ${ahora}`);
      return dijo.slice(0, 300);
    });
  } finally {
    if (S) await limpiar(admin, S, [ga]).catch((e) => aud.anota(`  - limpieza: ${e.message.slice(0, 200)}`));
    await soltarTelefonos(admin, [ga]);
  }
  const malos = resultados.filter((r) => !r.bien).length;
  aud.anota(`\n**${resultados.length - malos} bien, ${malos} mal.**`);
  if (malos) process.exitCode = 1;
};
