// modo: simular
// PR 202, regla "si no cargó se dice y no se guarda encima", en la ficha del cliente: el administrador la abre sin internet,
// pierde el internet con ella abierta, y la abre cuando otra persona ya le cambió los sitios. Al final se mira qué ve el
// cliente sin internet (sus pantallas son de Condominios y el PR 202 no las cambió: se anota, no cuenta como falla).
module.exports = async (aud) => {
  const { dormir, persona, paso, sitio, limpiar, pantalla, resultados } = require('../pendientes')(aud);
  const { ui } = aud;
  const admin = persona('company_admin');
  const mal = (texto, t) => Object.assign(new Error(texto), { screen: t });
  const S = await sitio(admin, 'PRUEBA Pendientes', ['Garita principal'], [], []);
  const [A, B] = await admin.get('sites?name=in.("PRUEBA Sitio A","PRUEBA Sitio B")&select=id,name&order=name');
  const { company_id } = await admin.ya();
  const NOMBRE = 'PRUEBA Ficha Cliente';
  const datos = {
    company_id, name: NOMBRE, legal_name: 'Razon de Prueba SA', address: 'Calle de Prueba 1', department: 'Quetzaltenango',
    municipality: 'Quetzaltenango', contact_name: 'Contacto de Prueba', contact_role: 'Administrador', client_type: 'condominium', active: true,
  };
  // Lo que había, para dejarlo igual al terminar.
  const antes = await admin.get(`sites?id=in.(${[A.id, B.id, S.id].join(',')})&select=id,client_id`);
  const cliente = await admin.rpc('save_client', { p_id: null, p_data: datos });
  await admin.rpc('set_client_sites', { p_client: cliente, p_sites: [A.id] });
  const enBase = async () => {
    const [c] = await admin.get(`clients?id=eq.${cliente}&select=name,legal_name,address,department,municipality,contact_name,contact_role,client_type,active`);
    const s = await admin.get(`sites?client_id=eq.${cliente}&select=id&order=id`);
    return JSON.stringify([c, s.map((x) => x.id)]);
  };
  const apagadoOAusente = async (p, re) => (await p.page.evaluate((src) => [...document.querySelectorAll('flt-semantics[aria-label], flt-semantics[role=button]')]
    .filter((e) => new RegExp(src).test((e.getAttribute('aria-label') || e.textContent || '').trim())).map((e) => e.getAttribute('aria-disabled')), re.source))
    .every((x) => x === 'true');
  const adm = await aud.entrar('company_admin');
  const red = (p, si) => p.ctx.setOffline(!si);
  const lista = () => pantalla(adm, /^Clientes/);
  const abrir = () => ui.tapText(adm, new RegExp(NOMBRE), { wait: 6000 });
  const abajo = async (n = 2500) => { await adm.page.mouse.move(640, 400); await adm.page.mouse.wheel(0, n); await dormir(1500); };
  try {
    await paso('202-C1 Sin internet, abre la ficha del cliente: dice que no se pudo actualizar y no hay formulario ni nada que guardar', [adm], async () => {
      await lista(); const base = await enBase(); await red(adm, false); await abrir();
      const t = await ui.see(adm, /No se pudo actualizar[^\n]*/, { timeout: 60000 });
      if (/Datos del cliente|Contacto principal/.test(t)) throw mal('muestra el formulario vacío', t);
      for (const b of [/^Guardar cambios$/, /^Asignar$/]) if (!(await apagadoOAusente(adm, b))) throw mal(`se puede tocar ${b}`, t);
      if ((await enBase()) !== base) throw new Error('cambió algo en la base');
      return t.match(/No se pudo actualizar[^\n]*/)[0];
    });
    await paso('202-C2 Vuelve el internet, "Reintentar": sale completa, y guardar sin tocar nada no borra nada', [adm], async () => {
      const base = await enBase(); await red(adm, true); await dormir(2000); await ui.tap(adm, /^Reintentar/, { wait: 5000 });
      await ui.see(adm, /Datos del cliente/, { timeout: 30000 }); await ui.tap(adm, /^Guardar cambios$/, { wait: 1000 });
      await ui.see(adm, /Cambios guardados/, { timeout: 20000 });
      const ya = await enBase(); if (ya !== base) throw new Error(`antes ${base} · después ${ya}`);
    });
    await paso('202-C3 Con la ficha abierta se va el internet: "Guardar cambios" dice que no se guardó y la base queda igual', [adm], async () => {
      const base = await enBase(); await red(adm, false); await ui.tap(adm, /^Guardar cambios$/, { wait: 1000 });
      const t = await ui.see(adm, /No se guardó[^\n]*/, { timeout: 60000 }); if ((await enBase()) !== base) throw new Error('cambió algo en la base');
      return t.match(/No se guardó[^\n]*/)[0];
    });
    await paso('202-C4 Lo mismo con "Sitios del cliente": quita uno sin internet, dice que no se guardó y el sitio sigue asignado', [adm], async () => {
      const base = await enBase(); await abajo(); await ui.tap(adm, /^Asignar$/, { wait: 2500 });
      await ui.tapText(adm, new RegExp(A.name), { wait: 1000 }); await aud.captura(adm, '202-c4-ventana'); await ui.tap(adm, /^Guardar$/, { wait: 500 });
      await ui.see(adm, /No se guardó/, { timeout: 60000 });
      if ((await enBase()) !== base) throw new Error('cambió algo en la base');
      const t = await ui.text(adm); if (!new RegExp(A.name).test(t)) throw mal('la ficha ya no muestra el sitio que sigue asignado', t);
    });
    await red(adm, true);
    await paso('202-C5 Otra persona le da un sitio con el Panel ya abierto: la ficha lo trae y guardar otro no se lo quita', [adm], async () => {
      await lista(); await admin.rpc('set_client_sites', { p_client: cliente, p_sites: [A.id, B.id] });
      await abrir(); await ui.see(adm, /Datos del cliente/, { timeout: 30000 }); await abajo();
      await ui.see(adm, new RegExp(B.name), { timeout: 15000 }); await ui.tap(adm, /^Asignar$/, { wait: 2500 });
      await ui.tapText(adm, /PRUEBA Pendientes/, { wait: 1000 }); await ui.tap(adm, /^Guardar$/, { wait: 500 });
      await ui.see(adm, /Sitios del cliente guardados/, { timeout: 20000 });
      const s = (await admin.get(`sites?client_id=eq.${cliente}&select=name&order=name`)).map((x) => x.name);
      if (s.length !== 3) throw new Error(`quedó con: ${s.join(', ')}`);
      return s.join(', ');
    });
    // Cada sitio vuelve a su cliente de antes, y con eso el rol cliente tiene algo que mirar.
    for (const c of new Set(antes.map((x) => x.client_id).filter(Boolean))) {
      await admin.rpc('set_client_sites', { p_client: c, p_sites: antes.filter((x) => x.client_id === c).map((x) => x.id) });
    }
    // Solo se mira: queda anotado en el tablero como pendiente de Condominios.
    try {
      const cli = await aud.entrar('client'); await aud.captura(cli, '202-cliente-con-internet');
      await red(cli, false); await ui.tapText(cli, /PRUEBA Sitio/, { wait: 8000, timeout: 8000 });
      await ui.tapText(cli, /^Obras/, { wait: 6000, timeout: 8000 });
      await aud.captura(cli, '202-cliente-sin-internet');
      aud.anota(`- ℹ️ Rol cliente sin internet (pantallas de Condominios, sin cambios en el PR 202): ${(await ui.text(cli)).replace(/\s+/g, ' ').slice(0, 400)}`);
    } catch (e) { aud.anota(`- ℹ️ Rol cliente sin internet: no se pudo mirar (${e.message.slice(0, 150)})`); }
  } finally {
    await red(adm, true).catch(() => {});
    await admin.rpc('save_client', { p_id: cliente, p_data: { ...datos, active: false } }).catch(() => {});
    await limpiar(admin, S, []).catch((e) => aud.anota(`- limpieza: ${e.message.slice(0, 150)}`));
  }
  const malos = resultados.filter((r) => !r.bien).length;
  aud.anota(`\n**${resultados.length - malos} bien, ${malos} mal.**`);
  if (malos) process.exitCode = 1;
};
