// modo: simular
// PR 226, regla N9 del contrato de alertas: el guarda contesta la llamada y dice que se quedó sin internet. El supervisor
// elige cuánto esperar y escribe qué acordaron; los tres roles ven por qué y hasta qué hora; si el teléfono vuelve,
// termina sola; si se cumple el tiempo, vuelve a sonar. Tiempos reales, salvo la hora elegida, que se adelanta en esta
// base desechable para no esperar una hora.
module.exports = async (aud) => {
  const { execFileSync } = require('child_process');
  const { dormir, persona, esperar, paso, guarda, sitio, alertas, limpiar, soltarTelefonos, pantalla, resultados } = require('../pendientes')(aud);
  const { ui } = aud;
  const admin = persona('company_admin'), supervisor = persona('supervisor');
  const ga = guarda(1), gb = guarda(2);
  for (const g of [ga, gb]) await g.preparar(admin);
  const idSup = (await supervisor.ya()).id;
  const S = await sitio(admin, 'PRUEBA Pendientes', ['Garita principal'], [ga.id], [idSup]);
  const R = await sitio(admin, 'PRUEBA Relevo', ['Garita principal'], [gb.id], [idSup]);
  const sql = (q) => execFileSync('psql', [process.env.E2E_DB_URL, '-At', '-v', 'ON_ERROR_STOP=1', '-c', q], { encoding: 'utf8' }).trim();
  const fila = async (id) => (await admin.get(`alerts?id=eq.${id}&select=severity,case_state,attend_state,attend_eta,call_reason,detail`))[0];
  const abrir = async (p) => {
    await pantalla(p, p.role === 'monitoreo' ? null : /Alertas/);
    await ui.tapText(p, /Sin señales del guarda/, { wait: 5000 });
  };
  const marcar = async (sup, minutos, nota) => {
    await ui.tap(sup, /Hablé con él: está en el puesto/, { wait: 2500 });
    await ui.tap(sup, /Se quedó sin internet/, { wait: 1200 });
    await ui.tap(sup, new RegExp(`^${minutos} min`), { wait: 800 });
    await ui.tap(sup, /^Confirmar$/, { wait: 1500 });
    await ui.see(sup, /Escriba qué le dijo y qué acordaron/, { timeout: 10000 });
    await sup.page.getByRole('textbox').last().click(); await sup.page.keyboard.type(nota, { delay: 15 });
    await aud.captura(sup, `hoja-sin-internet-${minutos}`);
    await ui.tap(sup, /^Confirmar$/, { wait: 5000 });
  };
  try {
    await ga.iniciar(S.id); await ga.puesto(S.puesto('Garita principal')); await ga.conSenal();
    await gb.iniciar(R.id); await gb.puesto(R.puesto('Garita principal')); await gb.conSenal();
    const adm = await aud.entrar('company_admin'), sup = await aud.entrar('supervisor'), mon = await aud.entrar('monitoreo');
    for (const p of [adm, sup, mon]) await ui.tap(p, /^Activar sonido/, { timeout: 8000 }).catch(() => {});
    const abierta = (X) => async () => (await alertas(admin, X, '&case_state=neq.closed')).find((a) => a.title === 'Sin señales del guarda' && !a.reviewed_at);

    let a1, a2;
    // Primero uno y después el otro: así la lista tiene una sola "Sin señales" mientras se mira la pantalla.
    await paso('226-1 El guarda se queda sin internet: nace "Sin señales" y dice que no se sabe la causa', [], async () => {
      ga.sinSenal();
      a1 = await esperar('nace Sin señales', abierta(S), { max: 660, cada: 10 });
      if (!/No se sabe la causa: llame al guarda/.test(a1.detail || '')) throw new Error(a1.detail);
      return a1.detail;
    });
    await paso('226-2 [C269] El supervisor marca "Se quedó sin internet": sin comentario no lo deja; con 45 min y comentario la alerta queda en espera', [sup], async () => {
      await abrir(sup); await marcar(sup, 45, 'Se queda en el sitio, le recargo saldo');
      const t = await ui.see(sup, /Sin internet, confirmado por llamada\.[\s\S]*Se espera a su teléfono hasta las/, { timeout: 30000 });
      await aud.captura(sup, 'espera-supervisor');
      const f = await fila(a1.id), m = (new Date(f.attend_eta) - Date.now()) / 60e3;
      if (f.severity !== 'yellow' || f.case_state !== 'open' || f.call_reason !== 'sin_internet' || m < 40 || m > 46) throw Object.assign(new Error(JSON.stringify(f)), { screen: t });
      return `espera ${m.toFixed(1)} min más`;
    });
    await paso('226-3 Monitoreo y administración ven por qué se espera, hasta qué hora y el comentario', [mon, adm], async () => {
      for (const p of [mon, adm]) {
        await abrir(p);
        await ui.see(p, /Se espera a su teléfono hasta las/, { timeout: 30000 });
        await ui.see(p, /Se queda en el sitio, le recargo saldo/, { timeout: 20000 });
        await aud.captura(p, `espera-${p.role}`);
      }
      const d = (await esperar('la alerta dice la causa', async () => { const f = await fila(a1.id); return /se quedó sin internet/.test(f.detail) && f; }, { max: 150, cada: 5 })).detail;
      return d;
    });
    await paso('226-4 El teléfono vuelve a reportar: la alerta termina sola, sin esperar la hora elegida', [sup], async () => {
      await ga.conSenal(); await ga.latido();
      await pantalla(sup, /Alertas/);
      const r = (await ui.see(sup, /Volvió sola[^\n]*|volvió sola[^\n]*/, { timeout: 90000 })).match(/[^\n]*olvió sola[^\n]*/)[0];
      await abrir(sup);
      const t = await ui.see(sup, /Expediente/, { timeout: 20000 });
      await aud.captura(sup, 'volvio-supervisor');
      if (/Sin internet, confirmado por llamada\./.test(t)) throw Object.assign(new Error('dice que se espera a un teléfono que ya volvió'), { screen: t });
      return r;
    });
    await limpiar(admin, S, [ga]).catch(() => {});

    gb.sinSenal();
    a2 = await esperar('nace la otra Sin señales', abierta(R), { max: 660, cada: 10 });
    await paso('226-5 [C270] Se cumple el tiempo y el teléfono sigue mudo: vuelve a rojo, lo dice, y ya no ofrece esperar otra vez', [sup, mon], async () => {
      await abrir(sup); await marcar(sup, 60, 'Sin datos, le pago el internet');
      await ui.see(sup, /Se espera a su teléfono hasta las/, { timeout: 30000 });
      sql(`update public.alerts set attend_eta = now() - interval '1 second' where id = '${a2.id}'`);
      await esperar('vuelve a rojo', async () => { const f = await fila(a2.id); return f.severity === 'red' && f.attend_state === 'tarde'; }, { max: 180, cada: 5 });
      for (const p of [sup, mon]) {
        await abrir(p);
        const t = await ui.see(p, /está en el puesto sin internet, pero su teléfono sigue sin reportar/, { timeout: 30000 });
        await aud.captura(p, `vencida-${p.role}`);
        if (/Hablé con él: está en el puesto/.test(t)) throw Object.assign(new Error('ofrece confirmar por llamada otra vez'), { screen: t });
      }
    });
    await dormir(1000);
  } finally {
    await limpiar(admin, S, [ga]).catch((e) => aud.anota(`- limpieza: ${e.message.slice(0, 200)}`));
    await limpiar(admin, R, [gb]).catch((e) => aud.anota(`- limpieza: ${e.message.slice(0, 200)}`));
    await soltarTelefonos(admin, [ga, gb]);
  }
  const malos = resultados.filter((r) => !r.bien).length;
  aud.anota(`\n**${resultados.length - malos} bien, ${malos} mal.**`);
  if (malos) process.exitCode = 1;
};
