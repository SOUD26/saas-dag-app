-- Dos hechos vivos a la vez y termina uno: ningún otro hecho queda sin su alerta (docs/disenos/una-alerta-no-se-calla-gratis.md).
-- Se corre desde la raíz del repositorio, sobre una copia de la réplica. Se deshace sola (INFORME). Esperado: todo "ok".
-- El sitio de prueba y las órdenes se leen de sus archivos, no se copian.
\set ON_ERROR_STOP on
\o /dev/null
begin;
\set sitio `sed -n '/^-- >>> SITIO DE PRUEBA/,/^-- <<< SITIO DE PRUEBA/p' supabase/tests/hecho_antes_y_despues.sql`
:sitio
\ir dos_conexiones/comun/turnos.sql
\set ordenes `sed -n '/^-- >>> ÓRDENES DE ALERTAS/,/^-- <<< ÓRDENES DE ALERTAS/p' supabase/tests/escalera_de_alertas.sql`
:ordenes

do $$
declare
  r text := ''; a uuid; b uuid; x public.alerts; y public.alerts; q text; v text; w text; n int; i int; j jsonb;
begin
  perform prueba.mundo();

  -- ══ Cada par de tipos que suenan, del mismo guarda y del mismo puesto: termina uno, o una persona lo cierra, y el otro queda igual.
  n := 0; q := '';
  for j in select jsonb_build_object('k', k.kind, 'c', k.level, 'k2', k2.kind, 'c2', k2.level, 'forma', f.forma) from public.alert_rules k join public.alert_rules k2 on k2.kind <> k.kind and k2.alarm and k2.kind not in ('panic', 'otro')
             cross join (values ('termina'), ('persona')) f(forma) where k.alarm and k.kind not in ('panic', 'otro') and exists (select 1 from private.alert_kinds z where z.kind = k.kind) and exists (select 1 from private.alert_kinds z where z.kind = k2.kind) order by k.kind, k2.kind, f.forma
  loop
    begin
      b := pg_temp.nace(j ->> 'k2', j ->> 'c2', 'garita-sitio', 'g1', 'garita'); a := pg_temp.nace(j ->> 'k', j ->> 'c', 'garita-sitio', 'g1', 'garita');
      set constraints all immediate; set constraints all deferred; perform prueba.pasa(1); v := to_jsonb(pg_temp.al(b))::text;
      if j ->> 'forma' = 'termina' then perform private.alert_cause_end(a, now() - interval '1 minute', now());
      else w := pg_temp.haz(format('adm: select public.case_close(%L, ''justified'', null, ''Ya lo vi'')', a)); end if;
      n := n + 1; y := pg_temp.al(a);
      if a = b or to_jsonb(pg_temp.al(b))::text <> v or not private.alert_unattended(pg_temp.al(b)) or not (y.case_state = 'closed' or y.cause_ended_at is not null) then q := q || format(' %s>%s %s', j ->> 'k', j ->> 'k2', j ->> 'forma'); end if;
      raise exception using errcode = 'P0F02';
    exception when sqlstate 'P0F02' then null; end;
  end loop;
  r := pg_temp.t(r, 'C74 ' || n || ' pares de tipos: termina uno o lo cierra una persona, y el otro sigue abierto, igual y sin que nadie lo lleve', n > 600 and q = '', left(q, 400));

  -- ══ Con los hechos de verdad, el teléfono y los relojes.
  begin
    perform prueba.haz(prueba.turno_porton('porton-2')); perform prueba.haz('g2: ' || prueba.inicia('g2', 'porton-sitio', 'porton-ini', 'dentro')); perform prueba.haz('g2: ' || prueba.recibe('porton', 'porton-rec', 'reception'));
    insert into public.guard_sites (guard_id, site_id, company_id) values (prueba.u('g3'), prueba.u('garita-sitio'), prueba.u('empresa')), (prueba.u('g3'), prueba.u('porton-sitio'), prueba.u('empresa'));
    a := pg_temp.vacia();
    perform pg_temp.lleva(2, 'dentro', 'g2'); w := pg_temp.lleva(12, 'callado', 'g2'); b := (pg_temp.del('sin_senales', 'g2')).id; x := pg_temp.al(b);
    r := pg_temp.t(r, 'C74 Garita vacía y, en el otro puesto, un guarda sin señales: dos alertas', a is not null and b is not null and a <> b and x.case_state = 'open', w);
    begin
      v := pg_temp.recibe('g3'); w := pg_temp.lleva(26, 'callado', 'g2'); x := pg_temp.al(b);
      q := pg_temp.t(r, 'C74 ... reciben Garita: la del teléfono sigue y le toca a monitoreo', x.case_state <> 'closed' and x.step >= 2 and w ~ 'mon', v || w || x.case_state || coalesce(x.step, 0));
      raise exception using errcode = 'P0F03';
    exception when sqlstate 'P0F03' then r := q; end;
    w := pg_temp.lleva(12, 'dentro', 'g2'); x := pg_temp.al(b); y := pg_temp.al(a);
    r := pg_temp.t(r, 'C74 ... vuelve el teléfono: la de Garita sigue y sube', x.case_state = 'closed' and y.case_state <> 'closed' and y.step >= 2, w || x.case_state || y.case_state || y.step);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  foreach q in array array['sin gps', 'lejos'] loop
    begin
      perform pg_temp.lleva(14, q); x := pg_temp.del(null); w := pg_temp.lleva(12, 'callado'); y := pg_temp.del('sin_senales');
      r := pg_temp.t(r, 'C74 guarda ' || q || ' y después callado: nunca queda sin alerta', x.id is not null and exists (select 1 from public.alerts z where z.guard_id = prueba.u('g1') and z.case_state <> 'closed' and z.cause_ended_at is null), x.kind || y.case_state || w);
      w := pg_temp.lleva(14, q); x := pg_temp.del(null);
      r := pg_temp.t(r, 'C74 ... el teléfono vuelve a hablar y el guarda sigue ' || q || ': queda la de ese hecho', exists (select 1 from public.alerts z where z.case_state <> 'closed' and z.cause_ended_at is null
             and z.kind in ('sin_ubicacion', 'fuera_del_puesto', 'puesto_sin_guarda', 'sitio_sin_guarda') and z.site_id = prueba.u('garita-sitio')), x.kind || x.case_state || w);
      raise exception using errcode = 'P0F02';
    exception when sqlstate 'P0F02' then null; end;
  end loop;

  begin
    perform pg_temp.lleva(14, 'sin gps'); a := (pg_temp.del('sin_ubicacion')).id; w := pg_temp.lleva(14, 'lejos');
    r := pg_temp.t(r, 'C74 sin ubicación, y al volver el GPS está lejos: se cierra una y queda la otra', (pg_temp.al(a)).case_state = 'closed'
           and exists (select 1 from public.alerts z where z.case_state <> 'closed' and z.cause_ended_at is null and z.kind in ('fuera_del_puesto', 'sitio_sin_guarda')), (pg_temp.al(a)).case_state || w);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  begin
    update public.site_posts set guards_required = 1 where id = prueba.u('porton'); perform prueba.haz(prueba.turno_porton('porton-2')); perform prueba.haz('g2: ' || prueba.inicia('g2', 'porton-sitio', 'porton-ini', 'dentro')); perform prueba.haz('g2: ' || prueba.recibe('porton', 'porton-rec', 'reception'));
    insert into public.guard_sites (guard_id, site_id, company_id) values (prueba.u('g3'), prueba.u('garita-sitio'), prueba.u('empresa')), (prueba.u('g3'), prueba.u('porton-sitio'), prueba.u('empresa'));
    perform pg_temp.entrega(); perform prueba.haz('g2: select * from public.record_handover(prueba.n(''dos1''), prueba.u(''porton''), ''delivery'', ''[]'')'); perform pg_temp.minutos(6);
    select count(*) into n from public.alerts z where z.kind in ('puesto_sin_guarda', 'sitio_sin_guarda') and z.case_state <> 'closed';
    v := pg_temp.recibe('g3'); w := pg_temp.minutos(20);
    select string_agg(sp.name || ' ' || z.step, ' ' order by sp.name) into q from public.alerts z join public.site_posts sp on sp.id = z.post_id where z.kind in ('puesto_sin_guarda', 'sitio_sin_guarda') and z.case_state <> 'closed' and private.alert_unattended(z);
    r := pg_temp.t(r, 'C74 dos puestos vacíos y llega guarda a uno: el otro sigue sonando y sube solo', n = 2 and q ~ '^\S+ [23]$' and w ~ 'mon', n || coalesce(q, 'ninguna') || v || w);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  raise exception E'\nINFORME:%', r;
end $$;
