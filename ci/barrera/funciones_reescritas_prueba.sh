#!/usr/bin/env bash
# Prueba de ci/barrera/funciones_reescritas.py en un repositorio de juguete: qué frena y qué deja pasar.
# Uso: bash ci/barrera/funciones_reescritas_prueba.sh
set -u
GUION="${GUION:-$(cd "$(dirname "$0")" && pwd)/funciones_reescritas.py}"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mal=0
M=supabase/migrations

base() {  # repositorio con una migración ya "aplicada" en la rama base
  rm -rf "$T/r"; mkdir -p "$T/r/$M"; cd "$T/r" || exit 1
  git init -q -b base . && git config user.email p@p && git config user.name p
  cat > $M/20270101000000_inicio.sql <<'SQL'
create or replace function public.cerrar_turno(p_turno uuid) returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_guarda uuid;
begin
  select guard_id into v_guarda from public.shifts where id = p_turno and active;
  if v_guarda is null then raise exception 'no existe'; end if;
  update public.shifts set ended_at = now() where id = p_turno;
  insert into public.audit_log (action, target) values ('cerrar_turno', p_turno);
end $$;
SQL
  git add -A && git commit -qm base && git checkout -qb pr
}
# caso <nombre> <salida esperada> <texto que debe salir, o ''>   (la migración nueva llega por stdin)
caso() {
  local nombre="$1" espera="$2" busca="$3"
  cat > "$M/20270102000000_nueva.sql"; git add -A; git commit -qm pr
  python3 "$GUION" base > "$T/out" 2>&1; local dio=$?
  if [ "$dio" != "$espera" ]; then echo "MAL  $nombre: salió $dio y se esperaba $espera"; sed 's/^/       /' "$T/out"; mal=1
  elif [ -n "$busca" ] && ! grep -qF -- "$busca" "$T/out"; then echo "MAL  $nombre: no dijo '$busca'"; sed 's/^/       /' "$T/out"; mal=1
  else echo "ok   $nombre"; fi
}

base; caso "Reescrita igual, con otro sangrado y un comentario: pasa" 0 "no quitan ni cambian" <<'SQL'
create or replace function public.cerrar_turno(p_turno uuid) returns void language plpgsql security definer set search_path to '' as $$
declare v_guarda uuid;
begin
    -- igual que antes
    select guard_id into v_guarda from public.shifts where id = p_turno and active;
    if v_guarda is null then raise exception 'no existe'; end if;
    update public.shifts set ended_at = now() where id = p_turno;
    insert into public.audit_log (action, target) values ('cerrar_turno', p_turno);
end $$;
SQL
base; sed -i 's/replace function public.cerrar_turno(p_turno uuid) returns void/replace procedure public.cerrar_turno(p_turno uuid)/' $M/20270101000000_inicio.sql
git add -A; git commit -qm x; git branch -qf base
caso "Un procedimiento que pierde una línea: frena igual que una función" 1 "insert into public.audit_log" <<'SQL'
create or replace procedure public.cerrar_turno(p_turno uuid) language plpgsql security definer set search_path = ''
as $$
declare
  v_guarda uuid;
begin
  select guard_id into v_guarda from public.shifts where id = p_turno and active;
  if v_guarda is null then raise exception 'no existe'; end if;
  update public.shifts set ended_at = now() where id = p_turno;
end $$;
SQL
base; caso "Se perdió la línea de la bitácora: frena y la nombra" 1 "insert into public.audit_log" <<'SQL'
create or replace function public.cerrar_turno(p_turno uuid) returns void language plpgsql security definer set search_path to '' as $$
declare v_guarda uuid;
begin
  select guard_id into v_guarda from public.shifts where id = p_turno and active;
  if v_guarda is null then raise exception 'no existe'; end if;
  update public.shifts set ended_at = now(), closed_by = auth.uid() where id = p_turno;
end $$;
SQL
base; caso "La misma pérdida, dicha a propósito en la migración: pasa y lo muestra" 0 "Quitadas a propósito" <<'SQL'
-- barrera: quita líneas de public.cerrar_turno: la bitácora la escribe ahora el disparador de shifts
create or replace function public.cerrar_turno(p_turno uuid) returns void language plpgsql security definer set search_path to '' as $$
declare v_guarda uuid;
begin
  select guard_id into v_guarda from public.shifts where id = p_turno and active;
  if v_guarda is null then raise exception 'no existe'; end if;
  update public.shifts set ended_at = now() where id = p_turno;
end $$;
SQL
base; caso "Un 'a propósito' sin motivo no vale" 1 "desaparecieron 1 trozo" <<'SQL'
-- barrera: quita líneas de public.cerrar_turno: ok
create or replace function public.cerrar_turno(p_turno uuid) returns void language plpgsql security definer set search_path to '' as $$
declare v_guarda uuid;
begin
  select guard_id into v_guarda from public.shifts where id = p_turno and active;
  if v_guarda is null then raise exception 'no existe'; end if;
  update public.shifts set ended_at = now() where id = p_turno;
end $$;
SQL
base; caso "Línea cambiada por otra (no borrada): pasa y la muestra" 0 "Trozos cambiados por otros" <<'SQL'
create or replace function public.cerrar_turno(p_turno uuid) returns void language plpgsql security definer set search_path to '' as $$
declare v_guarda uuid;
begin
  select guard_id into v_guarda from public.shifts where id = p_turno and active;
  if v_guarda is null then raise exception 'no existe'; end if;
  update public.shifts set ended_at = clock_timestamp(), closed_by = auth.uid() where id = p_turno;
  insert into public.audit_log (action, target) values ('cerrar_turno', p_turno);
end $$;
SQL
base; caso "Solo deja de declarar una variable: pasa" 0 "" <<'SQL'
create or replace function public.cerrar_turno(p_turno uuid) returns void language plpgsql security definer set search_path = '' as $$
begin
  select guard_id into v_guarda from public.shifts where id = p_turno and active;
  if v_guarda is null then raise exception 'no existe'; end if;
  update public.shifts set ended_at = now() where id = p_turno;
  insert into public.audit_log (action, target) values ('cerrar_turno', p_turno);
end $$;
SQL
base; caso "Parámetro nuevo y de paso pierde protección y una condición: frena" 1 "security definer" <<'SQL'
create or replace function public.cerrar_turno(p_turno uuid, p_motivo text) returns void language plpgsql as $$
declare v_guarda uuid;
begin
  select guard_id into v_guarda from public.shifts where id = p_turno;
  if v_guarda is null then raise exception 'no existe'; end if;
  update public.shifts set ended_at = now(), reason = p_motivo where id = p_turno;
  insert into public.audit_log (action, target) values ('cerrar_turno', p_turno);
end $$;
SQL
base; caso "Parámetro nuevo: dice contra qué firma comparó" 1 "tenía 1 parámetro(s) y ahora 2" <<'SQL'
create or replace function public.cerrar_turno(p_turno uuid, p_motivo text) returns void language plpgsql security definer set search_path = '' as $$
begin
  update public.shifts set ended_at = now() where id = p_turno;
end $$;
SQL
base; caso "Parámetro nuevo sin perder nada: pasa" 0 "" <<'SQL'
create or replace function public.cerrar_turno(p_turno uuid, p_motivo text) returns void language plpgsql security definer set search_path = '' as $$
declare v_guarda uuid;
begin
  select guard_id into v_guarda from public.shifts where id = p_turno and active;
  if v_guarda is null then raise exception 'no existe'; end if;
  update public.shifts set ended_at = now(), reason = p_motivo where id = p_turno;
  insert into public.audit_log (action, target) values ('cerrar_turno', p_turno);
end $$;
SQL
base; caso "Función nueva y tabla nueva: pasa" 0 "no quitan ni cambian" <<'SQL'
create table public.cosas (id uuid primary key);
create function private.otra() returns int language sql as $f$ select 1 $f$;
SQL
base; caso "Sin esquema es public: frena igual" 1 "public.cerrar_turno" <<'SQL'
CREATE OR REPLACE FUNCTION cerrar_turno(p_turno uuid) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $fn$
begin
  update public.shifts set ended_at = now() where id = p_turno;
end $fn$;
SQL
base; caso "Pierde security definer en la cabecera: frena" 1 "security definer" <<'SQL'
create or replace function public.cerrar_turno(p_turno uuid) returns void language plpgsql set search_path = '' as $$
declare v_guarda uuid;
begin
  select guard_id into v_guarda from public.shifts where id = p_turno and active;
  if v_guarda is null then raise exception 'no existe'; end if;
  update public.shifts set ended_at = now() where id = p_turno;
  insert into public.audit_log (action, target) values ('cerrar_turno', p_turno);
end $$;
SQL
base; caso "Pierde una condición corta (and active): frena" 1 "and active" <<'SQL'
create or replace function public.cerrar_turno(p_turno uuid) returns void language plpgsql security definer set search_path = '' as $$
declare v_guarda uuid;
begin
  select guard_id into v_guarda from public.shifts where id = p_turno;
  if v_guarda is null then raise exception 'no existe'; end if;
  update public.shifts set ended_at = now() where id = p_turno;
  insert into public.audit_log (action, target) values ('cerrar_turno', p_turno);
end $$;
SQL
base
sed -i 's/no existe/no hay turno/' $M/20270101000000_inicio.sql
caso "Cambiar una migración que ya está en la base: frena" 1 "ya está en base" <<'SQL'
select 1;
SQL
base
git mv $M/20270101000000_inicio.sql $M/20270101000001_inicio.sql
caso "Renombrar una migración que ya está en la base: frena" 1 "borra o renombra" <<'SQL'
select 1;
SQL
[ "$mal" = 0 ] && echo "Funciones reescritas: todos los casos como se esperaba."
exit "$mal"
