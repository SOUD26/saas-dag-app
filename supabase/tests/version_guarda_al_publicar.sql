-- La versión del guarda que ya estaba guardada cuando se publica (docs/disenos/version-del-guarda-en-la-conversacion.md, C17 y C18; regla base 36).
-- Devuelve la tabla a como estaba, guarda desacuerdos como los guardaba la app y corre el segundo paso de verdad, leído de su archivo.
-- Se corre desde la raíz del repositorio, sobre una copia de la réplica. Se deshace sola (INFORME). Esperado: todo "ok".
\set ON_ERROR_STOP on
\o /dev/null
begin;
\set sitio `sed -n '/^-- >>> SITIO DE PRUEBA/,/^-- <<< SITIO DE PRUEBA/p' supabase/tests/hecho_antes_y_despues.sql`
:sitio
create function pg_temp.t(r text, nombre text, cond boolean, sale text default null) returns text language sql as $f$
  select r || E'\n' || nombre || case when not coalesce(cond, false) and sale is not null then ' [' || sale || ']' else '' end || ': ' || case when coalesce(cond, false) then 'ok' else 'FALLA' end $f$;
create function pg_temp.guardado(p text) returns text language sql stable as $f$
  select c.state || ' ' || coalesce(c.guard_comment, 'vacía') || ' · ' || coalesce((select string_agg(e.note || ' ' || e.actor_name || ' ' || (e.actor_id = c.guard_id) || ' ' || (e.created_at = c.answered_at), ' / ' order by e.note)
           from public.case_consequence_events e where e.alert_id = c.alert_id and e.kind = 'disagreed'), '-')
    from public.case_consequences c where c.alert_id = prueba.u(p) $f$;
select prueba.mundo();
alter table public.case_consequences drop constraint case_consequences_guard_comment_empty;
insert into public.alerts (id, company_id, site_id, guard_id, source, source_id, kind, severity, title)
select prueba.u(x), prueba.u('empresa'), prueba.u('garita-sitio'), prueba.u('g1'), 'round', gen_random_uuid(), 'ronda_incompleta', 'orange', x from unnest(array['con', 'sin', 'firmada']) x;
insert into public.case_consequences (alert_id, company_id, site_id, guard_id, kind, note, state, guard_comment, decided_by, answered_at)
select prueba.u(x), prueba.u('empresa'), prueba.u('garita-sitio'), prueba.u('g1'), 'verbal', 'Nota', e, c, prueba.u('sup'), now() - interval '9 days'
  from (values ('con', 'disagreed', 'No fui yo'), ('sin', 'disagreed', 'Estaba enfermo'), ('firmada', 'signed', null)) z (x, e, c);
-- "sin" no la puede dejar la app: la columna y el historial los escribía la misma función. Se arma a mano, por si un dato se hubiera tocado por fuera.
insert into public.case_consequence_events (company_id, alert_id, site_id, guard_id, kind, actor_id, actor_name, actor_role, consequence_kind, note, created_at)
values (prueba.u('empresa'), prueba.u('con'), prueba.u('garita-sitio'), prueba.u('g1'), 'disagreed', prueba.u('g1'), 'Guarda Uno', 'guard', 'verbal', 'No fui yo', now() - interval '9 days');
-- El segundo paso, sin su espera inicial: aquí no hay nadie más adentro y esta misma transacción ya tiene las tablas.
\set paso `sed -n '/^-- .* 2\. Vaciar la copia/,$p' supabase/migrations/*_version_del_guarda_2.sql`
:paso
do $$
declare r text := ''; v text;
begin
  r := pg_temp.t(r, 'C17 un desacuerdo guardado antes: la copia queda vacía y el texto sigue una vez en el historial', pg_temp.guardado('con') = 'disagreed vacía · No fui yo Guarda Uno true true', pg_temp.guardado('con'));
  r := pg_temp.t(r, 'C17 uno que no estaba en el historial: se copia allí, con su autor y su hora, antes de vaciar', pg_temp.guardado('sin') = 'disagreed vacía · Estaba enfermo Guarda Uno true true', pg_temp.guardado('sin'));
  r := pg_temp.t(r, 'C17 una firmada queda igual', pg_temp.guardado('firmada') = 'signed vacía · -', pg_temp.guardado('firmada'));
  begin
    update public.case_consequences set guard_comment = 'Otra vez' where alert_id = prueba.u('con'); v := 'lo aceptó';
  exception when check_violation then v := sqlerrm; end;
  r := pg_temp.t(r, 'C18 volver a escribir la versión en la consecuencia: la base no lo acepta', v ~ 'case_consequences_guard_comment_empty', v);
  raise exception E'\nINFORME:%', r;
end $$;
