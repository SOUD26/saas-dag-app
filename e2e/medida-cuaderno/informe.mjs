// Junta lo que vio el teléfono (medir.mjs) con lo que quedó en la base (revisar.sql) y dice si la medida pasa. Sale con 1 si no.
import { readFileSync } from "node:fs";
const [m, b, antes, despues] = process.argv.slice(2, 6).map((f) => JSON.parse(readFileSync(f, "utf8")));
const puntos = [
  [`Suben las ${m.total} anotaciones de ${m.telefonos} teléfonos, una vez cada una y a nombre de su dueño (${b.recibidas} recibidas, ${b.aplicadas} aplicadas, ${b.registros} registros; ${m.repetidasAProposito} mandadas dos veces a propósito)${b.otras ? " " + JSON.stringify(b.otras) : ""}`,
    // Además, la visita y su foto pesada; la foto no tiene registro propio.
    b.recibidas === m.total + 2 && b.aplicadas === m.total + 2 && b.registros === m.total + 1],
  [`Todo sube en menos de 30 minutos: ${m.tardo} s, con ${m.reintentos} "otra vez"`, m.subidas === m.total && m.tardo < 1800],
  ...[["El pánico", m.panico, b.panicos], ['El "Voy"', m.voy, b.voy]].map(([q, x, n]) =>
    [`${q}: ${x.veces} veces, la mitad en ${x.medio} ms, 95 de cada 100 en ${x.p95} ms y el peor en ${x.peor} ms; ${n} guardados`, x.p95 < 1000 && x.peor <= 3000 && n === x.veces]),
  [`La foto más pesada que su cajón acepta (${m.foto.kb} KB) sube en ${m.foto.ms} ms y queda en su visita (${m.foto.respuestas.join(", ")}; en el cajón, ${b.foto_kb} KB)`,
    m.foto.guardada && m.foto.respuestas.every((r) => r === "aplicada") && b.foto_kb === m.foto.kb],
  [`Ningún latido falla: ${m.latidos} mandados, ${m.latidosMal} fallidos, ${b.latidos} guardados`, m.latidos >= m.telefonos && m.latidosMal === 0 && b.latidos === m.latidos],
  [`Ningún aviso pudo salir: ${b.telefonos_con_aviso} teléfonos anotados en la empresa de la medida`, b.telefonos_con_aviso === 0]];
console.log("### Vuelta de la señal para muchos a la vez, por internet (C22)\n");
for (const [t, ok] of puntos) console.log(`- ${ok ? "ok" : "**FALLA**"}: ${t}`);
if (Object.keys(m.fallos).length) { console.log("\nRespuestas malas que vio el teléfono:"); for (const [k, n] of Object.entries(m.fallos)) console.log(`- ${n} × ${k}`); }
const gasto = Object.entries(despues).map(([k, x]) => ({ q: x.q, n: x.n - (antes[k]?.n || 0), ms: x.ms - (antes[k]?.ms || 0) })).filter((x) => x.n > 0).sort((x, y) => y.ms - x.ms);
console.log(`\nEn qué se fue el tiempo de la base (${Math.round(gasto.reduce((t, x) => t + x.ms, 0) / 1000)} s en total):`);
for (const x of gasto.slice(0, 20)) console.log(`- ${(x.ms / 1000).toFixed(1)} s, ${x.n} veces, ${(x.ms / x.n).toFixed(1)} ms cada una: ${x.q.replace(/[|`]/g, " ")}`);
process.exit(puntos.every(([, ok]) => ok) ? 0 : 1);
