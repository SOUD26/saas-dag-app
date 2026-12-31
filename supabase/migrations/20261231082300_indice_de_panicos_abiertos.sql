-- La app pregunta una sola vez por los pánicos sin cerrar, primero los que nadie atiende (docs/disenos/una-sola-pregunta-de-panicos.md).
-- El índice lleva ese mismo orden, también en dónde van los vacíos (la app pide `created_at.desc.nullslast`): la base lee los primeros y para, sin recorrer los cerrados ni ordenar los abiertos.
-- El del 5 de diciembre para "sin cerrar" nunca se creó: su nombre ya era de otro y "if not exists" lo saltó sin avisar. Por eso aquí el
-- nombre es nuevo y no lleva "if not exists".
-- Mientras se crea nadie escribe un pánico: se pide el paso por 800 ms y, si no se puede, se suelta y se repite. Ningún SOS queda formado.
do $$
begin
  for i in 1..40 loop
    begin
      set local lock_timeout = '800ms';
      create index panic_events_unclosed_idx on public.panic_events (attended_at desc nulls first, created_at desc nulls last) where closed_at is null;
      set local lock_timeout = 0;
      return;
    exception when lock_not_available then perform pg_sleep(0.5); end;
  end loop;
  raise exception 'La tabla de pánicos estuvo ocupada todo el tiempo: no se cambió nada. Vuelva a publicar.' using errcode = '55P03';
end $$;
