#!/usr/bin/env bash
# Para los guiones de auditoria/locales/: después de ci/sembrar-e2e-local.sh agrega dos guardas y enciende el candado de
# teléfonos registrados (como en Seguridad Guatemala), y deja en GITHUB_ENV la lista de cuentas que el guion puede usar.
# Solo la base LOCAL de esta corrida: se niega con cualquier otra.
set -euo pipefail
for v in E2E_API_URL E2E_SERVICE_KEY E2E_DB_URL E2E_PASSWORD GITHUB_ENV; do [ -n "${!v:-}" ] || { echo "::error::Falta $v"; exit 1; }; done
case "$E2E_API_URL" in http://127.0.0.1:*|http://localhost:*) ;; *) echo "::error::La API no es la local"; exit 1 ;; esac
case "$E2E_DB_URL" in *@127.0.0.1:*|*@localhost:*) ;; *) echo "::error::La base no es la local"; exit 1 ;; esac
for u in 'a1d1f0e2-0000-4000-8000-000000000002|guardados|Guarda Dos' 'a1d1f0e2-0000-4000-8000-000000000003|guardatres|Guarda Tres'; do
  IFS='|' read -r id usuario nombre <<< "$u"
  jq -n --arg id "$id" --arg e "$usuario@ab3f3c.guardas.invalid" --arg p "$E2E_PASSWORD" '{id:$id,email:$e,password:$p,email_confirm:true}' |
    curl -sSf -o /dev/null -X POST "$E2E_API_URL/auth/v1/admin/users" -H "apikey: $E2E_SERVICE_KEY" \
      -H "Authorization: Bearer $E2E_SERVICE_KEY" -H 'Content-Type: application/json' --data @-
  psql "$E2E_DB_URL" -q -v ON_ERROR_STOP=1 -v id="$id" -v u="$usuario" -v n="$nombre" <<'SQL'
insert into public.profiles (id, company_id, role, full_name, username)
select :'id', id, 'guard', :'n', :'u' from public.companies where code = 'AB3F3C'
on conflict (id) do update set company_id = excluded.company_id, role = excluded.role, full_name = excluded.full_name, username = excluded.username;
SQL
done
psql "$E2E_DB_URL" -q -v ON_ERROR_STOP=1 -c "update public.companies set phones_required = true where code = 'AB3F3C'"
# "sg" es el nombre que usan los guiones para la empresa que se prueba; aquí es la única que hay.
echo "AUD_CUENTAS=$(psql "$E2E_DB_URL" -At -v ON_ERROR_STOP=1 -c "
  select json_agg(json_build_object('email', u.email, 'rol', p.role::text, 'nombre', p.full_name, 'company_id', p.company_id, 'empresa', 'sg')
                  order by p.role, u.email)::jsonb
    from public.profiles p join auth.users u on u.id = p.id where p.active and p.company_id is not null")" >> "$GITHUB_ENV"
