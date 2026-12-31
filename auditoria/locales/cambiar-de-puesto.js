// modo: simular
// docs/disenos/el-puesto-lo-cambia-quien-manda.md en la web, con dos roles: el administrador pasa a un guarda a un puesto libre (C1) y el
// supervisor intercambia a dos (C4). Se mira lo que lee cada uno antes de confirmar, después, y mientras el guarda no se pasa.
module.exports = async (aud) => {
  const { GEO, dormir, persona, paso, guarda, sitio, limpiar, soltarTelefonos, pantalla, resultados } = require('../pendientes')(aud);
  const { ui } = aud;
  const admin = persona('company_admin'), supervisor = persona('supervisor');
  const ga = guarda(1), gb = guarda(2);
  await ga.preparar(admin); await gb.preparar(admin);
  const yoSup = await supervisor.ya(), { company_id } = await admin.ya();
  const NOMBRE = 'PRUEBA Cambio de puesto';
  const mal = (texto, t) => Object.assign(new Error(texto), { screen: t });
  const corta = (t) => t.replace(/\s+/g, ' ');
  const lee = async (p, frase) => { for (let i = 0; i < 14; i++) { if (corta(await ui.text(p)).includes(frase)) return frase; await dormir(700); } throw mal(`no se lee "${frase}"`, await ui.text(p)); };
  const boton = async (p, nombre, espera = 1500) => {
    const b = p.page.getByRole('button', { name: nombre, exact: true }).last();
    await b.waitFor({ timeout: 15000 });
    const c = await b.boundingBox();
    await p.page.mouse.click(c.x + c.width / 2, c.y + c.height / 2);
    await p.page.waitForTimeout(espera);
  };
  const escoge = async (p, puesto) => { await ui.tapText(p, new RegExp(`^${puesto}`), { wait: 1500 }); };
  let S = null;
  try {
    S = await sitio(admin, NOMBRE, ['Garita', 'Portón', 'Bodega'], [ga.id, gb.id], [yoSup.id]);
    // El supervisor ve un solo sitio: así "Abrir el sitio" en su Inicio abre este.
    for (const x of await admin.get('sites?name=in.("PRUEBA Sitio A","PRUEBA Sitio B")&select=id')) await admin.rpc('set_site_supervisors', { p_site: x.id, p_supervisor_ids: [] });
    const turno = (g, puesto) => admin.post('shifts', { company_id, site_id: S.id, guard_id: g.id, post_id: S.puesto(puesto), notes: 'Prueba de Claude',
      starts_at: new Date(Date.now() - 60e3).toISOString(), ends_at: new Date(Date.now() + 6 * 3600e3).toISOString() });
    await turno(ga, 'Garita'); await turno(gb, 'Portón');
    for (const [g, puesto] of [[ga, 'Garita'], [gb, 'Portón']]) { await g.iniciar(S.id); await g.puesto(S.puesto(puesto)); await g.conSenal(); }
    const adm = await aud.entrar('company_admin', 'sg', { geo: GEO }), sup = await aud.entrar('supervisor', 'sg', { geo: GEO });
    await adm.page.setViewportSize({ width: 1280, height: 2400 });
    const dePuesto = async (g) => (await admin.get(`shifts?site_id=eq.${S.id}&guard_id=eq.${g.id}&cancelled=eq.false&order=starts_at.desc&limit=1&select=post_id`))[0].post_id;
    const abrirAdm = async () => { await pantalla(adm, /^Sitios/); await ui.tapText(adm, new RegExp(NOMBRE), { wait: 5000 }); };
    const abrirSup = async () => { await pantalla(sup, /Inicio/); await ui.tap(sup, /^Abrir el sitio$/, { wait: 6000 }); await ui.tapText(sup, new RegExp(ga.nombre), { wait: 2500 }); };

    await paso('C1 El administrador pasa a un guarda a un puesto libre: lee qué va a pasar, confirma, y el guarda sigue donde está hasta recibir', [adm], async () => {
      await abrirAdm(); await lee(adm, ga.nombre);
      await ui.tap(adm, /^Cambiar de puesto$/, { wait: 1500 });
      const titulo = corta(await ui.text(adm)).match(/¿A qué puesto pasa (.+?)\?/);
      if (!titulo) throw mal('no pregunta a qué puesto', await ui.text(adm));
      const [mueve, de] = titulo[1] === ga.nombre ? [ga, 'Garita'] : [gb, 'Portón'];
      await escoge(adm, 'Bodega');
      await lee(adm, `${mueve.nombre} pasa de ${de} a Bodega. Tiene 5 minutos para recibirlo: si no, Bodega va a sonar.`);
      await aud.captura(adm, 'C1-antes-de-confirmar');
      await boton(adm, 'Cambiar', 0);
      await lee(adm, `Listo. A ${mueve.nombre} le llegó el aviso.`);
      if (await dePuesto(mueve) !== S.puesto('Bodega')) throw new Error('el turno no quedó en Bodega');
      await abrirAdm(); await lee(adm, 'Su puesto ahora es Bodega. Todavía no lo recibe.');
      const ctx = await mueve.rpc('guard_context', {});
      if (!JSON.stringify(ctx).includes(S.puesto('Bodega'))) throw new Error('al teléfono del guarda no le llega su puesto nuevo');
      await mueve.puesto(S.puesto('Bodega'));
      // Vuelve a su puesto, para el paso que sigue.
      const [t] = await admin.get(`shifts?site_id=eq.${S.id}&guard_id=eq.${mueve.id}&cancelled=eq.false&order=starts_at.desc&limit=1&select=id`);
      await admin.rpc('post_move', { p_shift: t.id, p_post: S.puesto(de), p_swap: false });
      await mueve.puesto(S.puesto(de));
      return `${mueve.nombre}: ${de} a Bodega y de vuelta`;
    });
    await paso('C4 El supervisor escoge un puesto ocupado: se le pregunta si los intercambia, y con el sí cambian los dos', [sup], async () => {
      await abrirSup();
      await ui.tap(sup, /^Cambiar de puesto$/, { wait: 1500 });
      await escoge(sup, 'Portón');
      await lee(sup, `Portón lo tiene ${gb.nombre}.`);
      await boton(sup, 'Cambiar', 0);
      await lee(sup, `Portón es de ${gb.nombre} a esa hora. ¿Los intercambia?`);
      if (await dePuesto(ga) !== S.puesto('Garita')) throw new Error('cambió sin que dijera que sí');
      await aud.captura(sup, 'C4-pregunta-si-los-intercambia');
      await boton(sup, 'Intercambiar', 0);
      await lee(sup, 'Listo. A los dos les llegó el aviso.');
      if (await dePuesto(ga) !== S.puesto('Portón') || await dePuesto(gb) !== S.puesto('Garita')) throw new Error('no quedaron intercambiados');
      await abrirSup(); await lee(sup, 'Portón. Todavía no lo recibe.');
      await ga.puesto(S.puesto('Portón')); await gb.puesto(S.puesto('Garita'));
      const falsas = await admin.get(`alerts?site_id=eq.${S.id}&kind=eq.relevo_sin_entrega&select=title,detail`);
      if (falsas.length) throw new Error(`salió "Relevo sin entrega": ${JSON.stringify(falsas).slice(0, 300)}`);
    });
  } finally {
    if (S) await limpiar(admin, S, [ga, gb]).catch((e) => aud.anota(`  - limpieza: ${e.message.slice(0, 200)}`));
    await soltarTelefonos(admin, [ga, gb]);
  }
  const malos = resultados.filter((r) => !r.bien).length;
  aud.anota(`\n**${resultados.length - malos} bien, ${malos} mal.**`);
  if (malos) process.exitCode = 1;
};
