// Corre contra el servidor de datos (PostgREST) TODAS las lecturas de tablas que la app escribe en lib/ con
// `.from('tabla')…select('…')`, tal cual están en el código, sin traer filas (limit=0).
//
// Por qué existe: la ficha del sitio pedía `profiles(full_name)` dentro de `site_log`. Cuando el PR 96 le agregó a
// `site_log` otras dos columnas que apuntan a `profiles`, el servidor empezó a responder "¿cuál de las tres?" (PGRST201)
// y la bitácora dejó de cargar para todos los roles, sin que ninguna prueba lo viera: el analizador de Dart no conoce
// la base y las pruebas SQL no pasan por este servidor. Aquí falla cualquier lectura que el servidor rechace por su
// forma: unión ambigua o inexistente, tabla o columna que no existe.
//
// No prueba permisos (usa la llave de servicio) ni las funciones (`rpc`). Una lectura armada con variables de Dart
// (`$algo` dentro del texto) no se puede reconstruir: se lista como "no revisada" y no cuenta como falla.
//
// Uso: E2E_SUPABASE_URL y E2E_SERVICE_KEY (o E2E_SUPABASE_KEY). Sale con 1 si alguna lectura falla.
// Con un PostgREST suelto (sin Supabase delante): E2E_REST_URL=http://localhost:3000 y sin llave.
const fs = require('fs');
const path = require('path');

const ROOT = path.join(__dirname, '..', 'lib');
const BASE = (process.env.E2E_SUPABASE_URL || process.env.E2E_API_URL || '').replace(/\/$/, '');
const REST = (process.env.E2E_REST_URL || (BASE ? `${BASE}/rest/v1` : '')).replace(/\/$/, '');
const KEY = process.env.E2E_SERVICE_KEY || process.env.E2E_SUPABASE_KEY || '';

function dartFiles(dir) {
  const out = [];
  for (const e of fs.readdirSync(dir, { withFileTypes: true })) {
    const p = path.join(dir, e.name);
    if (e.isDirectory()) out.push(...dartFiles(p));
    else if (e.name.endsWith('.dart')) out.push(p);
  }
  return out;
}

/// Desde `start` (justo después de un paréntesis que abre) devuelve el texto hasta el paréntesis que lo cierra,
/// saltando lo que va entre comillas y los comentarios de línea.
function argument(src, start) {
  let depth = 1;
  let i = start;
  while (i < src.length && depth > 0) {
    const c = src[i];
    if (c === "'" || c === '"') {
      i++;
      while (i < src.length && src[i] !== c) i += src[i] === '\\' ? 2 : 1;
    } else if (c === '/' && src[i + 1] === '/') {
      while (i < src.length && src[i] !== '\n') i++;
    } else if (c === '(') depth++;
    else if (c === ')') depth--;
    i++;
  }
  return src.slice(start, i - 1);
}

/// Une los textos entre comillas de un argumento (Dart pega solos los textos seguidos). `dynamic` = traía algo más
/// que textos fijos (una variable, una interpolación): no se puede saber qué pide.
function literal(arg) {
  let text = '';
  let rest = '';
  let i = 0;
  while (i < arg.length) {
    const c = arg[i];
    if (c === "'" || c === '"') {
      let j = i + 1;
      while (j < arg.length && arg[j] !== c) j += arg[j] === '\\' ? 2 : 1;
      text += arg.slice(i + 1, j);
      i = j + 1;
    } else if (c === '/' && arg[i + 1] === '/') {
      while (i < arg.length && arg[i] !== '\n') i++;
    } else {
      rest += c;
      i++;
    }
  }
  return { text, dynamic: rest.trim() !== '' || /\$/.test(text) };
}

/// Todas las lecturas `.from('tabla') … .select(…)` de un archivo. Lo de `storage.from('cubeta')` son archivos, no tablas.
function reads(file) {
  const src = fs.readFileSync(file, 'utf8');
  const found = [];
  const re = /\.from\(\s*'([a-z_0-9]+)'\s*\)/g;
  let m;
  while ((m = re.exec(src))) {
    if (/storage\s*$/.test(src.slice(Math.max(0, m.index - 40), m.index))) continue;
    const after = src.slice(re.lastIndex);
    // La lectura es la primera llamada de la cadena: `.from('x').select(` (con saltos de línea en medio).
    const s = /^\s*\.select\(/.exec(after);
    if (!s) continue;
    const arg = argument(src, re.lastIndex + s[0].length);
    const line = src.slice(0, m.index).split('\n').length;
    found.push({ file: path.relative(path.join(ROOT, '..'), file), line, table: m[1], ...literal(arg) });
  }
  return found;
}

async function main() {
  if (!REST) {
    console.error('Falta E2E_SUPABASE_URL: no hay servidor contra el cual correr las lecturas.');
    process.exit(2);
  }
  const all = dartFiles(ROOT).flatMap(reads);
  const skipped = all.filter((r) => r.dynamic);
  const todo = all.filter((r) => !r.dynamic);
  const headers = KEY ? { apikey: KEY, Authorization: `Bearer ${KEY}` } : {};
  const bad = [];
  let joins = 0;
  for (const r of todo) {
    if (r.text.includes('(')) joins++;
    const url = `${REST}/${r.table}?select=${encodeURIComponent(r.text || '*')}&limit=0`;
    const res = await fetch(url, { headers });
    if (res.ok) continue;
    let why = `HTTP ${res.status}`;
    try {
      const j = await res.json();
      why = `${j.code || res.status}: ${j.message || ''}${j.hint ? ` (${j.hint})` : ''}`;
    } catch (_) {}
    bad.push(`${r.file}:${r.line}  ${r.table}  select=${r.text}\n      ${why}`);
  }
  console.log(`Lecturas de tablas en lib/: ${all.length} (${joins} con uniones). Revisadas: ${todo.length}. ` +
      `No revisadas por llevar variables: ${skipped.length}.`);
  for (const r of skipped) console.log(`  no revisada: ${r.file}:${r.line}  ${r.table}`);
  if (todo.length < 50) {
    console.error(`FALLA: solo se hallaron ${todo.length} lecturas; el buscador dejó de entender el código.`);
    process.exit(1);
  }
  if (bad.length) {
    console.error(`FALLA: el servidor rechaza ${bad.length} lectura(s):`);
    for (const b of bad) console.error(`  ${b}`);
    process.exit(1);
  }
  console.log('Todas las lecturas revisadas responden: ok');
}

main().catch((e) => {
  console.error(`FALLA: ${e && e.message ? e.message : e}`);
  process.exit(1);
});
