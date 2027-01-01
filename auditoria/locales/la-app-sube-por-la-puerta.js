// modo: simular
// Caso C35 de docs/disenos/la-app-sube-por-la-puerta.md, de punta a punta en la web: el guarda trabaja 10 minutos sin red desde su
// pantalla, cierra la app y la vuelve a abrir, entrega el puesto, y al volver la red todo entra solo, con la hora en que lo hizo. Su
// supervisor lo lee todo y nada dos veces.
module.exports = async (aud) => {
  const { GEO, dormir, persona, paso, guarda, sitio, entrar, limpiar, soltarTelefonos, pantalla, resultados } = require('../pendientes')(aud);
  const { ui } = aud;
  const MINUTOS = 10, GRACIA_S = 150;
  const admin = persona('company_admin'), supervisor = persona('supervisor');
  const gb = guarda(2);
  await gb.preparar(admin);
  const S = await sitio(admin, 'PRUEBA Sin red', ['Garita', 'Portón'], [gb.id], [(await supervisor.ya()).id]);
  const empieza = new Date(Date.now() - 1000).toISOString(), vez = empieza.slice(11, 19);
  const dicho = [['sin_novedad', null], ['novedad', `Portón golpeado, anotado sin red ${vez}`], ['mantenimiento', `Foco quemado, anotado sin red ${vez}`]];

  const lee = async (p) => (await ui.text(p)).replace(/\s*\n\s*/g, ' / ');
  const mal = (que, pantalla) => Object.assign(new Error(que), { screen: pantalla });
  const toca = async (p, re) => { await p.page.getByRole('button', { name: re }).first().click({ timeout: 15000 }); await dormir(1500); };
  const escribe = async (p, texto) => {
    await p.page.getByRole('textbox').last().click(); await dormir(800);
    await p.page.keyboard.type(texto, { delay: 15 }); await dormir(500);
  };
  const debe = async (p, re) => { const t = await ui.see(p, re, { timeout: 15000 }); return t; };
  const enLaBase = () => admin.get(`site_log?site_id=eq.${S.id}&author_id=eq.${gb.id}&created_at=gt.${empieza}&select=category,body,happened_at,created_at&order=happened_at`);

  const p = await aud.entrar('guard', 'sg', { n: 2, geo: GEO });
  let corte, entrega;
  try {
    await ui.tap(p, /^Entendido$/, { wait: 1500, timeout: 6000 }).catch(() => {});
    if (/Aceptar y continuar/.test(await ui.text(p))) { await p.page.getByRole('checkbox').click(); await ui.tap(p, /^Aceptar y continuar$/, { wait: 2500 }); }
    // El navegador de este guarda es el teléfono que el administrador le aprobó.
    await p.page.evaluate((k) => localStorage.setItem('flutter.phone_key1', JSON.stringify(k)), gb.telefono);
    await entrar(admin, S, gb, S.puesto('Garita'));
    await ui.recargar(p);

    await paso('C35-1 Sin red: anota tres cosas y la pantalla dice que están guardadas y sin enviar', [p], async () => {
      await debe(p, /En su puesto/);
      corte = Date.now();
      await p.ctx.setOffline(true);
      await toca(p, /^Novedad/);
      for (const [clase, texto] of dicho) {
        await toca(p, { sin_novedad: /^SIN NOVEDAD/, novedad: /^Novedad/, mantenimiento: /^Mantenimiento/ }[clase]);
        if (texto) { await escribe(p, texto); await toca(p, /^Guardar/); }
        await toca(p, /^Aceptar/);
      }
      const t = await lee(p);
      for (const [, texto] of dicho) if (texto && !t.includes(texto)) throw mal(`no se lee "${texto}" en sus últimas anotaciones`, t);
      const n = (t.match(/Sin enviar/g) || []).length;
      if (n !== 3) throw mal(`dice "Sin enviar" ${n} veces y son 3`, t);
      await toca(p, /^Inicio/);
      await debe(p, /3 guardados, sin enviar/);
    });
    await paso('C35-2 Cierra la app y la abre sin red: lo guardado sigue ahí', [p], async () => {
      // La página tiene que poder cargar; el servidor no contesta.
      await p.ctx.route(/:54321\//, (r) => r.abort('internetdisconnected'));
      await p.ctx.setOffline(false);
      await ui.recargar(p);
      await p.ctx.setOffline(true);
      await p.ctx.unroute(/:54321\//);
      await debe(p, /3 guardados, sin enviar/);
      if ((await enLaBase()).length) throw new Error('algo entró a la base sin red: no se probó lo que se quería');
    });
    await paso(`C35-3 A los ${MINUTOS} minutos sin red entrega el puesto`, [p], async () => {
      await dormir(Math.max(0, corte + MINUTOS * 60e3 - Date.now()));
      await toca(p, /^Entregar puesto/);
      await toca(p, /^Entregar/);
      entrega = Date.now();
      await toca(p, /^Entregar el puesto/);
      await toca(p, /^Aceptar/);
      await toca(p, /^No, sigo aquí/);
      await debe(p, /4 guardados, sin enviar/);
    });
    await paso('C35-4 Vuelve la red: todo se envía solo y la pantalla lo dice', [p], async () => {
      const vuelve = Date.now();
      await p.ctx.setOffline(false);
      await ui.see(p, /Todo enviado/, { timeout: GRACIA_S * 1000 });
      return `${Math.round((Date.now() - vuelve) / 1000)} s después de volver la red`;
    });
    await paso('C35-5 En la base está cada cosa una sola vez, con la hora en que la hizo', [], async () => {
      const filas = await enLaBase();
      for (const [clase, texto] of dicho) {
        const suyas = filas.filter((f) => f.category === clase && (!texto || f.body === texto));
        if (suyas.length !== 1) throw new Error(`${clase}: ${suyas.length} en la base y es 1 · ${JSON.stringify(filas)}`);
        const hora = new Date(suyas[0].happened_at).getTime();
        if (hora < corte - 5e3 || hora > corte + 3 * 60e3) throw new Error(`${clase}: quedó con la hora ${suyas[0].happened_at} y la hizo cerca de ${new Date(corte).toISOString()}`);
      }
      const e = await admin.get(`post_handovers?actor_id=eq.${gb.id}&post_id=eq.${S.puesto('Garita')}&kind=eq.delivery&created_at=gt.${empieza}&select=happened_at`);
      if (e.length !== 1) throw new Error(`hay ${e.length} entregas y es 1`);
      if (Math.abs(new Date(e[0].happened_at).getTime() - entrega) > 60e3) throw new Error(`la entrega quedó a las ${e[0].happened_at} y fue a las ${new Date(entrega).toISOString()}`);
    });
    const sup = await aud.entrar('supervisor', 'sg', { geo: GEO });
    await paso('C35-6 Su supervisor lo lee todo en la bitácora del sitio, y nada dos veces', [sup], async () => {
      await ui.tap(sup, /^Activar sonido/, { timeout: 8000 }).catch(() => {});
      await pantalla(sup, /Inicio/);
      // Cada sitio trae su "Abrir el sitio" y el orden cambia con sus alertas: se abren hasta dar con este.
      await ui.see(sup, /PRUEBA Sin red/, { timeout: 20000 });
      const cuantos = await sup.page.getByRole('button', { name: /^Abrir el sitio$/ }).count();
      let abierto = false;
      for (let i = 0; i < cuantos && !abierto; i++) {
        await ui.sinTooltip(sup);
        await sup.page.getByRole('button', { name: /^Abrir el sitio$/ }).nth(i).click(); await dormir(6000);
        abierto = (await ui.text(sup)).includes(S.nombre);
        if (!abierto) await ui.tap(sup, /^Atrás$/, { wait: 3000 });
      }
      if (!abierto) throw mal(`no encontró la ficha de ${S.nombre}`, await lee(sup));
      try { await ui.tapText(sup, /^Bitácora/, { wait: 4000, timeout: 6000 }); } catch (_) { await ui.tapText(sup, /^Registros$/, { wait: 3000 }); await ui.tapText(sup, /^Bitácora/, { wait: 4000 }); }
      const t = await ui.see(sup, /Bitácora de novedades/, { timeout: 20000 });
      for (const [, texto] of dicho) if (texto && t.split(texto).length !== 2) throw mal(`"${texto}" se lee ${t.split(texto).length - 1} veces y es 1`, t);
    });
  } finally {
    await p.ctx.setOffline(false).catch(() => {});
    await limpiar(admin, S, [gb]).catch((e) => aud.anota(`  - limpieza: ${String(e.message).slice(0, 150)}`));
    await soltarTelefonos(admin, [gb]);
  }
  const malos = resultados.filter((r) => !r.bien).length;
  aud.anota(`\n**${resultados.length - malos} bien, ${malos} mal.**`);
  if (malos) process.exitCode = 1;
};
