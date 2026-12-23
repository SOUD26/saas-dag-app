// modo: simular
// Pasos de "Solo tú puedes" de los PR 202 (un fallo de carga no dice "todo bien") y 206 (QR de la entrada) que se ven en la web.
module.exports = async (aud) => {
  const { dormir, persona, paso, guarda, sitio, limpiar, soltarTelefonos, pantalla, resultados } = require('../pendientes')(aud);
  const { ui } = aud;
  const admin = persona('company_admin'), supervisor = persona('supervisor');
  const ga = guarda(1);
  await ga.preparar(admin);
  const idSup = (await supervisor.ya()).id, nombreSup = (await supervisor.ya()).nombre;
  const S = await sitio(admin, 'PRUEBA Pendientes', ['Garita principal'], [ga.id], [idSup]);
  const mal = (texto, t) => Object.assign(new Error(texto), { screen: t });
  const FRANJA = /No se pudo actualizar[^\n]*Lo que ve es de las [^\n]*/;
  const red = (p, si) => p.ctx.setOffline(!si);
  const apagado = (p, re) => p.page.evaluate((src) => [...document.querySelectorAll('flt-semantics[aria-label], flt-semantics[role=button]')]
    .filter((e) => new RegExp(src).test((e.getAttribute('aria-label') || e.textContent || '').trim())).map((e) => e.getAttribute('aria-disabled')), re.source);
  const conf = async (p) => {
    await pantalla(p, /^Sitios/); await ui.tapText(p, /PRUEBA Pendientes/, { wait: 5000 }); await ui.tap(p, /^Configuración/, { wait: 2500 });
  };
  try {
    await ga.iniciar(S.id); await ga.puesto(S.puesto('Garita principal')); await ga.conSenal();
    const adm = await aud.entrar('company_admin'), sup = await aud.entrar('supervisor'), mon = await aud.entrar('monitoreo');

    // ---- 202 ----
    await paso('202-6 Administrador sin internet, "Actualizar": el Panel lo dice con la hora y no muestra "Todo revisado"', [adm], async () => {
      await pantalla(adm); await dormir(4000); await aud.captura(adm, '202-6-antes');
      await red(adm, false); await ui.tap(adm, /^Actualizar/, { wait: 3000 });
      const t = await ui.see(adm, FRANJA, { timeout: 60000 });
      if (/Todo revisado|Todo atendido/.test(t)) throw mal('dice que todo está bien sin haber podido cargar', t);
      return t.match(FRANJA)[0];
    });
    await paso('202-7 Sin internet, Personal, el supervisor: "Sitios que supervisa" avisa y "Asignar" está apagado', [adm], async () => {
      await ui.tap(adm, /Personal/, { wait: 3000 }); await ui.tap(adm, /^Supervisores/, { wait: 2000 }); await ui.tapText(adm, new RegExp(nombreSup), { wait: 6000 });
      const t = await ui.see(adm, /No se pudo actualizar/, { timeout: 60000 });
      await adm.page.mouse.wheel(0, 600); await dormir(1500);
      const e = await apagado(adm, /^Asignar$/);
      if (e.some((x) => x !== 'true')) throw mal('"Asignar" se puede tocar', t);
      return e.length ? '"Asignar" apagado' : 'la ficha no llega a mostrar "Asignar"';
    });
    // Cada tarjeta se renueva a su ritmo (lo más lento, una vez por minuto): se mide cuánto tarda la última en dejar de decir
    // que todo está bien desde que se cortó el internet. Más de 2 minutos es falla.
    const BIEN = /\bEn orden\b|Todo atendido|Nada por atender/;
    const medir = async (p, listo, max) => {
      const t0 = Date.now(); let t = '';
      while (Date.now() - t0 < max * 1000) { t = await ui.text(p); if (listo(t)) return Math.round((Date.now() - t0) / 1000); await dormir(1000); }
      throw mal(`pasaron ${max} s y sigue igual`, t);
    };
    for (const [p, n] of [[sup, 'Supervisor'], [mon, 'Monitoreo']]) {
      await paso(`202-3/4 ${n} sin internet: dice que no se pudo actualizar y deja de decir "En orden" o "Todo atendido"`, [p], async () => {
        await pantalla(p); await ui.see(p, BIEN, { timeout: 30000 }); await dormir(3000); await red(p, false);
        const aviso = medir(p, (t) => /No se pudo actualizar|no logra preguntar/.test(t), 150);
        const fin = medir(p, (t) => /No se pudo actualizar/.test(t) && !BIEN.test(t), 150);
        const [x, y] = await Promise.all([aviso, fin]);
        let nota = `primer aviso a los ${x} s; nada dice que esté bien desde los ${y} s`;
        if (p === sup) {
          await aud.captura(sup, '202-3-supervisor-inicio'); await ui.tap(sup, /Alertas/, { wait: 2000 });
          nota += `; en Alertas, a los ${await medir(sup, (t) => /No se pudo actualizar/.test(t) && !BIEN.test(t), 90)} s de abrirla`;
        }
        return nota;
      });
    }
    await paso('202-5 Vuelve el internet, "Reintentar": la franja se va', [sup, mon], async () => {
      const notas = [];
      for (const [p, n] of [[sup, 'supervisor'], [mon, 'monitoreo']]) {
        await red(p, true); await dormir(3000);
        // La pantalla también se actualiza sola: si ya volvió, no queda botón que tocar, y está bien.
        const boton = await ui.tap(p, /^Reintentar/, { wait: 0, timeout: 20000 }).then(() => true, () => false);
        const s = await medir(p, (t) => !/No se pudo actualizar/.test(t), 120);
        notas.push(boton ? `${n}: sin franjas a los ${s} s de tocar "Reintentar"` : `${n}: volvió sola antes de tocar "Reintentar"`);
      }
      return notas.join('; ');
    });
    await red(adm, true); await red(mon, true);

    // ---- 206 ----
    await paso('206-0 Con el GPS exigido, la ficha no ofrece "QR de la entrada"', [adm], async () => {
      await conf(adm); const t = await ui.see(adm, /Tiempos de alertas/); if (/QR de la entrada/.test(t)) throw mal('ya sale', t);
    });
    await paso('206-1a Apaga "Guarda sin ubicación" y "Guarda fuera del puesto" con motivo', [adm], async () => {
      await ui.tapText(adm, /^Tiempos de alertas/, { wait: 4000 });
      for (let i = 0; i < 2; i++) {
        await ui.tap(adm, /^Apagar esta alerta$/, { wait: 2500 }); await adm.page.getByRole('textbox').last().click();
        await adm.page.keyboard.type('Prueba de Claude: túnel sin señal', { delay: 15 }); await ui.tap(adm, /^Apagar$/, { wait: 4000 });
      }
      const r = await admin.rpc('site_alert_timings', { p_site: S.id });
      const off = r.filter((x) => x.enabled === false).map((x) => x.title);
      if (off.length !== 2) throw new Error(JSON.stringify(off));
      return off.join(' y ');
    });
    await paso('206-1b Aparece "QR de la entrada": Crear QR', [adm], async () => {
      await conf(adm); await ui.tapText(adm, /QR de la entrada/, { wait: 4000 }); await ui.see(adm, /Todavía no hay QR/);
      await ui.tap(adm, /^Crear QR$/, { wait: 5000 }); await ui.see(adm, /Creado el [^\n]* por /);
      await ui.see(adm, /^Imprimir$/m);
    });
    await paso('206-1c Imprimir abre la hoja con el QR', [], async () => {
      const [hoja] = await Promise.all([adm.ctx.waitForEvent('page', { timeout: 20000 }), ui.tap(adm, /^Imprimir$/, { wait: 1000 })]);
      await hoja.waitForSelector('.card svg', { timeout: 15000 });
      await aud.captura({ ...adm, page: hoja }, '206-1c-hoja-impresa');
      const t = await hoja.innerText('.card'); if (!/Entrada[\s\S]*PRUEBA Pendientes/.test(t)) throw new Error(t);
      await hoja.close();
    });
    await paso('206-1d Al supervisor esa tarjeta no le sale, ni la base le da el código', [sup], async () => {
      await pantalla(sup, /Inicio/); await ui.tap(sup, /^Abrir el sitio$/, { wait: 5000 }).catch(() => ui.tapText(sup, /PRUEBA Pendientes/, { wait: 5000 }));
      await ui.tap(sup, /^Configuración/, { wait: 2500 });
      const t = await ui.text(sup); if (/QR de la entrada/.test(t)) throw mal('el supervisor ve la tarjeta', t);
      const no = await supervisor.rpc('site_entry_qr', { p_site: S.id }).then((r) => r, () => null);
      if (no && no.code) throw new Error('la base le dio el código al supervisor');
    });
    await paso('206-7 Vuelve a encender las dos: la tarjeta del QR desaparece', [adm], async () => {
      await conf(adm); await ui.tapText(adm, /^Tiempos de alertas/, { wait: 4000 });
      for (let i = 0; i < 2; i++) await ui.tap(adm, /^Volver a encender$/, { wait: 4000 });
      await conf(adm); const t = await ui.see(adm, /Tiempos de alertas/); if (/QR de la entrada/.test(t)) throw mal('sigue saliendo', t);
    });
  } finally {
    await limpiar(admin, S, [ga]).catch((e) => aud.anota(`- limpieza: ${e.message.slice(0, 200)}`));
    await soltarTelefonos(admin, [ga]);
  }
  const malos = resultados.filter((r) => !r.bien).length;
  aud.anota(`\n**${resultados.length - malos} bien, ${malos} mal.**`);
  if (malos) process.exitCode = 1;
};
