// UNA sola vez: crea el guarda de prueba del simulacro en la empresa de prueba y lo asigna a "PRUEBA Sitio B"
// junto con el supervisor de prueba. Se puede volver a correr sin problema.
const { http, as, rest, rpc, COMPANY, SITE, GUARD_USER, password, URL_ } = require('./api');
(async () => {
  const admin = await as('admin');
  const sup = await as('supervisor');
  let g = await rest('admin', `profiles?username=eq.${GUARD_USER}&select=id`);
  if (!g.length) {
    const r = await http('/functions/v1/admin-users', { method: 'POST', token: admin.token,
      body: { action: 'create_user', role: 'guard', company_id: COMPANY, full_name: 'E2E Guarda', username: GUARD_USER, password: password() } });
    console.log('guarda creado', r.id);
    g = [{ id: r.id }];
  } else console.log('guarda ya existe', g[0].id);
  console.log('sitios supervisor ->', JSON.stringify(await rpc('admin', 'set_site_supervisors', { p_site: SITE, p_supervisor_ids: [sup.id] })).slice(0, 100));
  await rpc('admin','set_site_guards',{p_site:SITE,p_items:[{guard_id:g[0].id,post_id:null}]});
  await rpc('admin','save_site_emergency',{p_site_id:SITE,p_items:[{kind:'police',label:'Policía',phone:'110'},{kind:'fire',label:'Bomberos',phone:'123'}]});
  const gs = await rest('admin', `guard_sites?guard_id=eq.${g[0].id}&site_id=eq.${SITE}&select=*`);
  console.log('guard_sites', JSON.stringify(gs));
})().catch((e) => { console.error(e.message); process.exit(1); });
