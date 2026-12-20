// Ejemplo (modo lectura): el administrador y el supervisor de la copia de Seguridad Guatemala abren su inicio
// y la pestaña de alertas; se guardan capturas y lo que dice la pantalla. Copiar este archivo para un guion nuevo.
// Ojo: en modo lectura, lo que la pantalla intente guardar se corta y sale en el informe ("Cortado por el modo lectura").
module.exports = async (aud) => {
  const admin = await aud.entrar('company_admin', 'sg');
  await aud.captura(admin, 'admin-panel');
  await aud.ui.tap(admin, 'Alertas').catch(() => aud.anota('- ⚠️ admin: no encontré la pestaña Alertas'));
  await aud.captura(admin, 'admin-alertas');
  aud.anota(`- admin ve: ${(await aud.ui.text(admin)).slice(0, 300)}`);

  const sup = await aud.entrar('supervisor', 'sg');
  await aud.captura(sup, 'supervisor-inicio');

  const yo = await aud.comoPersona('company_admin', 'sg');
  const abiertas = await yo.get(`alerts?company_id=eq.${yo.company_id}&case_state=neq.closed&select=id`);
  aud.anota(`- alertas abiertas de la empresa (API, como admin): ${abiertas.length}`);
};
