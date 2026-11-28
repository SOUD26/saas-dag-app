-- Alerta roja de sitio sin Policía/Bomberos. Todo se deshace ("R: ..."). Esperado: E1 abiertas=1 sev=red; E2 filas=1; E3 abiertas=0; E4 abiertas=1.
do $$
declare
  s uuid := (select id from public.sites where name = 'Demo · Condominio Zona 15');
  co uuid := (select company_id from public.sites where name = 'Demo · Condominio Zona 15');
  r text := ''; n int; sev text;
begin
  delete from public.alerts where source='other' and source_id = s;
  update public.site_emergency_numbers set active=false where site_id = s;
  perform private.emergency_gap_tick();
  select count(*), max(severity) into n, sev from public.alerts where source='other' and source_id=s and reviewed_at is null;
  r := r || 'E1 abiertas=' || n || ' sev=' || coalesce(sev,'-') || '; ';
  perform private.emergency_gap_tick();
  select count(*) into n from public.alerts where source='other' and source_id=s;
  r := r || 'E2 filas=' || n || '; ';
  insert into public.site_emergency_numbers (company_id, site_id, kind, label, phone) values (co, s, 'police', 'PNC', '110'), (co, s, 'fire', 'Bomberos', '122');
  perform private.emergency_gap_tick();
  select count(*) into n from public.alerts where source='other' and source_id=s and reviewed_at is null;
  r := r || 'E3 abiertas=' || n || '; ';
  update public.site_emergency_numbers set active=false where site_id = s and kind='fire';
  perform private.emergency_gap_tick();
  select count(*) into n from public.alerts where source='other' and source_id=s and reviewed_at is null;
  r := r || 'E4 abiertas=' || n || '; ';
  raise exception 'R: %', r;
end $$;
