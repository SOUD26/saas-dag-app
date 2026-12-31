-- Al terminar la medida: cierra con nota lo que quedó abierto y da de baja a su gente y a su empresa. No borra nada.
-- Alcanza a toda empresa de la medida, también la de una corrida que se cortó. A ninguna otra.
\set ON_ERROR_STOP on
set statement_timeout = '5min';
begin;
create temp table suyas on commit drop as select id from public.companies where name = 'PRUEBA carga del cuaderno (borrar)';
update public.shifts set cancelled = true where company_id in (select id from suyas) and ends_at > now() and not cancelled;
update public.profiles set active = false where company_id in (select id from suyas) and active;
update public.alerts set case_state = 'closed', reviewed_at = now(), review_outcome = 'justified', closed_at = now(), review_note = 'Medida del cuaderno'
 where company_id in (select id from suyas) and case_state <> 'closed';
update public.companies set active = false where id in (select id from suyas) and active;
select 'Empresas de la medida: ' || count(*) || ', sin nada abierto' from suyas;
commit;
