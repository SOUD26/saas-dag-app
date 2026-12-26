-- ¿Cambió algo en este caso? Una sola pregunta en vez de volver a pedirlo todo (docs/disenos/el-caso-abierto-no-se-pide-solo.md).
-- Devuelve una huella corta de todo lo que enseña la conversación y el expediente de una alerta. Si la huella es la misma, la app no
-- pide nada más. Solo lee: no cambia tablas, permisos ni alertas.
--   · Usa las mismas funciones que la pantalla y no repite ninguna regla: un dato nuevo del expediente se agrega también aquí
--     (lo vigilan test/caso_abierto_test.dart y supabase/tests/huella_del_caso.sql).
--   · Corre con los permisos de quien pregunta: cada persona compara solo lo que ella puede ver, y quien no ve la alerta recibe vacío.
--   · Del pánico mira solo la cuenta de SMS. La posición de quien pidió ayuda se mueve cada 20 segundos y el expediente no la enseña.
create or replace function public.alert_case_stamp(p_alert uuid) returns text
language sql stable set search_path = '' as $$
  select md5(jsonb_build_array(
    to_jsonb(a),
    public.alert_card(a), public.alert_view_role(a), public.alert_admin_only(a), public.alert_own_panic(a),
    public.alert_rings(a.id),
    public.alert_return_info(a.id),
    (select jsonb_agg(to_jsonb(m) order by m.created_at, m.id) from public.alert_messages m where m.alert_id = a.id),
    (select jsonb_agg(to_jsonb(e) order by e.created_at, e.id) from public.alert_case_events e where e.alert_id = a.id),
    (select jsonb_agg(to_jsonb(c) order by c.id) from public.case_consequences c where c.alert_id = a.id),
    (select jsonb_agg(to_jsonb(ce) order by ce.created_at, ce.id) from public.case_consequence_events ce where ce.alert_id = a.id),
    (select jsonb_build_array(p.sms_total, p.sms_confirmed, p.sms_sending, p.sms_missing, p.sms_unknown, p.sms_told_at)
       from public.panic_events p where a.source = 'panic' and p.id = a.source_id)
  )::text)
  from public.alerts a where a.id = p_alert
$$;
comment on function public.alert_case_stamp(uuid) is
  'Huella de todo lo que enseña un caso abierto en pantalla. Igual huella = nada cambió = la app no vuelve a pedir nada.';
revoke all on function public.alert_case_stamp(uuid) from public, anon;
grant execute on function public.alert_case_stamp(uuid) to authenticated;
