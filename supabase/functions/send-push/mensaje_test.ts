import assert from "node:assert/strict";
import { type Fila, mensaje } from "./mensaje.ts";

const CREADA = "2026-12-27T18:19:03.123456+00:00";
const fila = (f: Partial<Fila>): Fila => ({
  kind: "alert", title: "T", body: "B", dedupe_key: "d1", created_at: CREADA, data: {}, ...f,
});

Deno.test("C28: el cierre de un pánico lleva la hora de su fila", () => {
  assert.deepEqual(mensaje(fila({ kind: "panic_closed", data: { event_id: "e1", company: null } })), {
    type: "panic_closed", kind: "panic_closed", key: "d1", title: "T", body: "B", queued_at: CREADA, event_id: "e1",
  });
});

Deno.test("C28: lo demás sale igual que antes", () => {
  for (const k of ["panic", "panic_attended", "panic_closed", "wake"]) assert.equal(mensaje(fila({ kind: k })).type, k);
  assert.equal(mensaje(fila({ kind: "relief" })).type, "notice");
  assert.equal(mensaje(fila({ data: { notice_key: "alerta-7" } })).key, "alerta-7");
  assert.equal(mensaje(fila({ data: { notice_key: "" } })).key, "d1");
  assert.equal(mensaje(fila({ data: null })).key, "d1");
  // Todo viaja como texto, sin vacíos, y lo de la fila no se pisa con lo de `data`.
  const m = mensaje(fila({ kind: "panic", data: { n: 3, si: true, nada: null, type: "otro", title: "otro", queued_at: "otra" } }));
  assert.deepEqual([m.n, m.si, "nada" in m, m.type, m.title, m.queued_at], ["3", "true", false, "panic", "T", CREADA]);
});
