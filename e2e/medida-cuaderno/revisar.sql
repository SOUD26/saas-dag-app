-- Qué quedó guardado de la medida. Solo lectura. Variable (psql -v): empresa.
\set ON_ERROR_STOP on
select json_build_object(
  'recibidas', count(*),
  'aplicadas', count(*) filter (where i.answer = 'aplicada'),
  'otras', (select json_object_agg(k, c) from (select coalesce(answer, 'sin respuesta') || ' ' || coalesce(reason, '') as k, count(*) as c
              from private.note_inbox where company_id = :'empresa' and answer is distinct from 'aplicada' group by 1) x),
  -- El registro de verdad de cada anotación, y a nombre de quien la escribió.
  'registros', (select count(*) from private.note_inbox n join public.site_log l on l.id = n.id and l.author_id = n.person_id where n.company_id = :'empresa')
             + (select count(*) from private.note_inbox n join public.access_entries e on e.id = n.id where n.company_id = :'empresa')
             + (select count(*) from private.note_inbox n join public.location_evidence v on v.id = n.id where n.company_id = :'empresa'),
  -- La foto pesada: el archivo está entero y la visita lo tiene.
  'foto_kb', (select max((o.metadata ->> 'size')::bigint) / 1024 from public.access_entries e join storage.objects o on o.bucket_id = 'visitor_docs' and o.name = e.doc_photo_path where e.company_id = :'empresa'),
  'panicos', (select count(*) from public.panic_events where company_id = :'empresa'),
  'voy', (select count(*) from public.panic_responders where company_id = :'empresa'),
  'latidos', (select count(*) from public.guard_beats b join public.profiles p on p.id = b.guard_id where p.company_id = :'empresa'),
  -- Nadie de la empresa tiene un teléfono anotado: los avisos que la base prepara no tienen a dónde salir.
  'telefonos_con_aviso', (select count(*) from public.device_tokens d join public.profiles p on p.id = d.user_id where p.company_id = :'empresa'))
from private.note_inbox i where i.company_id = :'empresa';
