#!/usr/bin/env bash
# Compila la vista de prueba (docs/disenos/vista-de-prueba.md) en build/vista. Es otra entrada de la app: no cambia la web de
# siempre ni el APK. VISTA_KEY es la llave pública de staging; sin ella la página abre, pero la base no deja entrar: así la recorren
# las pruebas, que contestan ellas mismas.
set -euo pipefail
cd "$(dirname "$0")/.."
SALIDA=build/vista
rm -rf "$SALIDA"
# Sin CDN: todo lo que la página ejecuta sale de su propia dirección, como exige su política de seguridad (_headers).
flutter build web --release --csp --pwa-strategy=none --no-web-resources-cdn --target lib/main_vista.dart --output "$SALIDA" \
  --dart-define=SUPABASE_KEY="${VISTA_KEY:-}"
rm -rf "$SALIDA/icons" "$SALIDA/manifest.json"
cp -r vista_web/. "$SALIDA/"
sed -i 's|\$FLUTTER_BASE_HREF|/|' "$SALIDA/index.html"
