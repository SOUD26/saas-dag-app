// modo: simular
// El reloj que termina los latidos que quedaron a medias (docs/disenos/el-latido-se-guarda-primero.md), con pg_cron de verdad:
// private.beat_finish es un procedimiento que guarda cada latido por separado, y la réplica de las pruebas no corre relojes.
// Un guarda en su puesto manda su latido mientras otra operación tiene tomado su candado: entra por la puerta del teléfono, con
// el plazo de verdad de una llamada sin sesión, y queda pendiente. El reloj lo tiene que terminar solo.
module.exports = async (aud) => {
  const { execFileSync, spawn } = require('child_process');
  const { randomUUID } = require('crypto');
  const { http } = require('../../e2e/api');
  const { dormir, persona, paso, guarda, sitio, limpiar, soltarTelefonos, esperar, resultados } = require('../pendientes')(aud);
  const admin = persona('company_admin'), supervisor = persona('supervisor'), g = guarda(1);
  await g.preparar(admin);
  const S = await sitio(admin, 'PRUEBA Pendientes', ['Garita principal'], [g.id], [(await supervisor.ya()).id]);
  const sql = (q) => execFileSync('psql', [process.env.E2E_DB_URL, '-qAt', '-v', 'ON_ERROR_STOP=1', '-c', q], { encoding: 'utf8' }).trim();
  // Como lo manda el teléfono: solo con su boleto, sin sesión. Con sesión el plazo es de 8 s y no de 3.
  const latidoSinSesion = () => http('/rest/v1/rpc/guard_beat_ticket', { method: 'POST', body: {
    p_ticket: g.boleto, p_id: randomUUID(), p_at: new Date().toISOString(), p_lat: 14.6407, p_lng: -90.5133, p_accuracy_m: 8,
    p_battery: 80, p_charging: false, p_perms: { location: 'ok', gps_on: true, notifications: true, battery_ok: true },
    p_app_build: 'guion', p_phone_model: 'Guion', p_android: '14', p_power: { v: 1 } } });
  const pendientes = () => Number(sql(`select count(*) from public.guard_beats where guard_id = '${g.id}' and not settled`));
  try {
    await aud.entrar('company_admin');
    await g.iniciar(S.id); await g.puesto(S.puesto('Garita principal')); await g.latido();
    const desde = sql('select now()');
    await paso('Latido-1 Con el candado de la persona ocupado, el teléfono recibe que su latido quedó guardado', [], async () => {
      const otra = spawn('psql', [process.env.E2E_DB_URL, '-qAt', '-c', `begin; select private.post_person_lock('${g.id}'); select pg_sleep(8); commit;`]);
      const termino = new Promise((ok) => otra.on('close', ok));
      await dormir(1500);
      const r = await latidoSinSesion(); const quedan = pendientes(); await termino;
      if (!(r.ok && r.stored && r.kept) || quedan !== 1) throw new Error(`contestó ${JSON.stringify(r)} y quedaron ${quedan} pendientes`);
      return JSON.stringify(r);
    });
    await paso('Latido-2 El reloj lo termina solo, en menos de dos minutos', [], async () => {
      await esperar('el latido pendiente se termina', async () => pendientes() === 0, { max: 120, cada: 3 });
    });
    await paso('Latido-3 Todas las corridas del reloj terminaron bien', [], async () => {
      const corridas = await esperar('corridas del reloj', async () => sql(`select string_agg(distinct d.status || coalesce(' ' || nullif(d.return_message, ''), ''), ' / ') || ' en ' || count(*) || ' corridas'
        from cron.job_run_details d join cron.job j on j.jobid = d.jobid where j.jobname = 'beat-finish' and d.end_time > '${desde}'`), { max: 60 });
      if (!/^succeeded CALL en /.test(corridas)) throw new Error(corridas);
      return corridas;
    });
  } finally {
    await limpiar(admin, S, [g]).catch((e) => aud.anota(`  - limpieza: ${String(e.message).slice(0, 150)}`));
    await soltarTelefonos(admin, [g]);
  }
  const malos = resultados.filter((r) => !r.bien).length;
  aud.anota(`\n**${resultados.length - malos} bien, ${malos} mal.**`);
  if (malos) process.exitCode = 1;
};
