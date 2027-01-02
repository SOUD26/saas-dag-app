#!/usr/bin/env bash
# Lista los archivos que toca el PR respecto de su rama base, uno por renglón, con su nombre tal cual.
#   core.quotepath=off: un nombre con tilde (lib/señal.dart) sale como es; si no, git lo escribe entre comillas y con
#                       códigos, deja de empezar por su carpeta y el PR parecería no tocarla.
#   --no-renames:       un archivo movido cuenta en su lugar de origen y en el de destino; si no, mover un archivo
#                       fuera de lib/ solo mostraría el destino.
# (Segunda revisión del chequeo de la descripción, F10.)   Uso: ci/barrera/archivos_tocados.sh <rama o commit base>
set -euo pipefail
git -c core.quotepath=off diff --no-renames --name-only "${1:?Falta la base}...HEAD"
