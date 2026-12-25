// PR 237 y 254 en la copia de Seguridad Guatemala, SOLO LECTURA: lo que ya existía de antes. El administrador ve la lista de
// alertas, los contadores por color son los de la base, un caso viejo de "Puesto sin guarda" conserva su historial, y el
// personal y los clientes salen de la A a la Z. Lo que escribe se prueba aparte, en una base nueva (auditoria/locales).
module.exports = async (aud) => {
  const { ui } = aud; let mal = 0;
  const paso = async (n, p, f) => { try { const r = await f(); aud.anota(`- ✅ ${n}${r ? ` — ${r}` : ''}`); } catch (e) { mal++; aud.anota(`- ❌ ${n}: ${String(e.message).slice(0, 400)}`); } await aud.captura(p, n.slice(0, 40).replace(/[^\wáéíóúñ-]+/gi, '-')); };
  const yo = await aud.comoPersona('company_admin', 'sg');
  const adm = await aud.entrar('company_admin', 'sg');
  await adm.page.setViewportSize({ width: 1280, height: 1800 });
  // El nombre de la pestaña puede traer delante el número de pendientes ("10 Alertas").
  const abrir = async (p, pestana) => { await ui.recargar(p); await ui.tap(p, pestana, { wait: 6000 }); };
  await paso('1 Alertas: lista y contadores por color', adm, async () => {
    await abrir(adm, /Alertas(?! pendientes)/);
    const t = await ui.see(adm, /Rojas \(\d+\)/, { timeout: 30000 });
    const ve = Object.fromEntries([...t.matchAll(/(Rojas|Naranjas|Amarillas) \((\d+)\)/g)].map((m) => [m[1], Number(m[2])]));
    // Para el administrador son rojas las rojas y las que ya le pasaron, sea cual sea su color ("Rojas y las que te pasaron").
    const abiertas = await yo.get(`alerts?company_id=eq.${yo.company_id}&case_state=neq.closed&reviewed_at=is.null&select=severity,case_state`);
    const color = (a) => (a.case_state === 'escalated' ? 'red' : a.severity), n = (c) => abiertas.filter((a) => color(a) === c).length;
    const base = { Rojas: n('red'), Naranjas: n('orange'), Amarillas: n('yellow') };
    if (JSON.stringify(ve) !== JSON.stringify(base)) throw new Error(`la pantalla dice ${JSON.stringify(ve)} y la base ${JSON.stringify(base)}`);
    return `${JSON.stringify(ve)}, igual que la base (${abiertas.filter((a) => a.case_state === 'escalated' && a.severity !== 'red').length} naranjas ya pasadas al administrador cuentan como rojas)`;
  });
  await paso('2 Caso viejo de Puesto sin guarda con su historial', adm, async () => {
    const viejas = await yo.get(`alerts?company_id=eq.${yo.company_id}&title=ilike.*sin guarda*&order=created_at.asc&limit=5&select=id,title,kind,created_at,case_state`);
    if (!viejas.length) throw new Error('la copia no tiene ninguna alerta vieja de ese tipo');
    await abrir(adm, /Alertas(?! pendientes)/); await ui.tap(adm, /^Expedientes/, { wait: 6000 });
    await ui.tapText(adm, /[Ss]in guarda/, { wait: 5000 });
    return `${viejas.length} viejas en la base, la primera ${viejas[0].created_at.slice(0, 10)} · se ve: ${(await ui.text(adm)).replace(/\s+/g, ' ').slice(0, 300)}`;
  });
  for (const [n, tab, consulta, col] of [
    ['3 Personal de la A a la Z', /^Personal/, `profiles?company_id=eq.${yo.company_id}&role=eq.guard&active=is.true&select=full_name`, 'full_name'],
    ['4 Clientes de la A a la Z', /^Clientes/, `clients?company_id=eq.${yo.company_id}&select=name`, 'name'],
  ]) await paso(n, adm, async () => {
    await abrir(adm, tab);
    const nombres = [...new Set((await yo.get(consulta)).map((x) => x[col]))]; const t = await ui.text(adm);
    const vistos = nombres.filter((x) => t.includes(x)).sort((a, b) => t.indexOf(a) - t.indexOf(b));
    const orden = [...vistos].sort((a, b) => a.localeCompare(b, 'es', { sensitivity: 'base' }));
    if (vistos.length < 2) return `solo ${vistos.length} a la vista: no alcanza para ver un orden`;
    if (vistos.join('|') !== orden.join('|')) throw new Error(`${vistos.length} a la vista y no van de la A a la Z`);
    return `${vistos.length} nombres, en orden`;
  });
  aud.anota(`\n**${4 - mal} bien, ${mal} mal.**`);
  if (mal) process.exitCode = 1;
};
