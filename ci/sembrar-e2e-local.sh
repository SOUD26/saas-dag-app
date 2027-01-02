#!/usr/bin/env bash
# Deja lista la empresa de prueba en la base LOCAL que levantó `supabase start` dentro de esta corrida del CI.
# Nunca toca staging ni la real: se niega si la dirección de la API no es de este mismo equipo.
# Necesita: curl, jq, psql; E2E_API_URL, E2E_SERVICE_KEY, E2E_DB_URL (de `supabase status -o env`) y E2E_PASSWORD
# (se inventa en cada corrida; no es ningún secreto del proyecto).
set -euo pipefail
for v in E2E_API_URL E2E_SERVICE_KEY E2E_DB_URL E2E_PASSWORD; do [ -n "${!v:-}" ] || { echo "::error::Falta $v"; exit 1; }; done
case "$E2E_API_URL" in http://127.0.0.1:*|http://localhost:*) ;; *) echo "::error::La API no es la local: $E2E_API_URL"; exit 1 ;; esac
case "$E2E_DB_URL" in *@127.0.0.1:*|*@localhost:*) ;; *) echo "::error::La base no es la local"; exit 1 ;; esac

# Cuentas de acceso con los mismos ids que usa supabase/local/seed-e2e-local.sql (id|correo)
CUENTAS='53d73eaf-1a27-4030-91e2-6d118a792ad8|claude.prueba@example.com
4684f5b2-cf09-4768-a6a5-67a213e2d01e|claude.supervisor@example.com
fad0adb4-2fab-4f96-9026-60cf11889264|claude.monitoreo@example.com
4e392aaf-dd98-4ae4-82cc-33dc55688577|claude.cliente@example.com
14166633-a63f-487a-bb33-9e5e507b8bf1|claude.condomino@example.com
c04d0e6f-8e6d-44fc-b87d-1e24a844395a|e2eguarda@ab3f3c.guardas.invalid'
while IFS='|' read -r id correo; do
  cuerpo=$(jq -n --arg id "$id" --arg e "$correo" --arg p "$E2E_PASSWORD" '{id:$id,email:$e,password:$p,email_confirm:true}')
  codigo=$(curl -sS -o /tmp/cuenta.json -w '%{http_code}' -X POST "$E2E_API_URL/auth/v1/admin/users" \
    -H "apikey: $E2E_SERVICE_KEY" -H "Authorization: Bearer $E2E_SERVICE_KEY" -H 'Content-Type: application/json' --data "$cuerpo")
  case "$codigo" in 200|201) ;; *) echo "::error::No se pudo crear la cuenta $correo ($codigo): $(jq -r '.msg // .message // empty' /tmp/cuenta.json)"; exit 1 ;; esac
done <<< "$CUENTAS"

psql "$E2E_DB_URL" -v ON_ERROR_STOP=1 -q -f supabase/local/seed-e2e-local.sql 2>&1 | sed 's/^psql:[^ ]* //'
