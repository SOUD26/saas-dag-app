// Junta lo que vio el teléfono (medir.mjs) con lo que quedó en la base (revisar.sql) y dice si la medida pasa. Sale con 1 si no.
import { readFileSync } from "node:fs";
const [m, b] = process.argv.slice(2, 4).map((f) => JSON.parse(readFileSync(f, "utf8")));
const puntos = [
  [`Suben las ${m.total} anotaciones de ${m.telefonos} teléfonos, una vez cada una y a nombre de su dueño (${b.recibidas} recibidas, ${b.aplicadas} aplicadas, ${b.registros} registros; ${m.repetidasAProposito} mandadas dos veces a propósito)${b.otras ? " " + JSON.stringify(b.otras) : ""}`,
    b.recibidas === m.total && b.aplicadas === m.total && b.registros === m.total],
  [`Todo sube en menos de 30 minutos: ${m.tardo} s, con ${m.reintentos} "otra vez"`, m.subidas === m.total && m.tardo < 1800],
  ...[["El pánico", m.panico, b.panicos], ['El "Voy"', m.voy, b.voy]].map(([q, x, n]) =>
    [`${q}: ${x.veces} veces, la mitad en ${x.medio} ms, 95 de cada 100 en ${x.p95} ms y el peor en ${x.peor} ms; ${n} guardados`, x.p95 < 1000 && x.peor <= 3000 && n === x.veces]),
  [`Ningún latido falla: ${m.latidos} mandados, ${m.latidosMal} fallidos, ${b.latidos} guardados`, m.latidos >= m.telefonos && m.latidosMal === 0 && b.latidos === m.latidos],
  [`Ningún aviso pudo salir: ${b.telefonos_con_aviso} teléfonos anotados en la empresa de la medida`, b.telefonos_con_aviso === 0]];
console.log("### Vuelta de la señal para muchos a la vez, por internet (C22)\n");
for (const [t, ok] of puntos) console.log(`- ${ok ? "ok" : "**FALLA**"}: ${t}`);
if (Object.keys(m.fallos).length) { console.log("\nRespuestas malas que vio el teléfono:"); for (const [k, n] of Object.entries(m.fallos)) console.log(`- ${n} × ${k}`); }
process.exit(puntos.every(([, ok]) => ok) ? 0 : 1);
