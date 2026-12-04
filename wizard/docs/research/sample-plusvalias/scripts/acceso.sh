#!/usr/bin/env bash
# make up y make run, al terminar: dónde entrar y con qué usuario. La contraseña no se muestra: es
# PLUSVALIA_CLAVE_ADMIN_INICIAL del .env (se cambia al entrar por primera vez).
#   scripts/acceso.sh                producción: la dirección del dominio y el .env de la raíz
#   scripts/acceso.sh <dirección>    desarrollo (make run): esa dirección y backend-app/.env
set -euo pipefail
cd "$(dirname "$0")/.."
ENV=.env; [ -z "${1-}" ] || ENV=backend-app/.env
valor() { sed -n "s/^$1=//p" "$ENV" 2>/dev/null | tail -n 1 | tr -d "'\""; }
puerto=$(valor PLUSVALIA_PUERTO_LOCAL); usuario=$(valor PLUSVALIA_ADMIN_USUARIO); url=$(valor PLUSVALIA_URL_PUBLICA)
direccion=${1:-${url:-https://valia.tuorganismo.es}}
echo
echo "  Aplicación:     ${direccion%/}/revision/"
[ -n "${1-}" ] || echo "  Herramientas:   http://127.0.0.1:${puerto:-9090} (solo en este equipo: make api, check-*)"
echo "  Primer acceso:  ${usuario:-admin} · contraseña: PLUSVALIA_CLAVE_ADMIN_INICIAL en $ENV (se cambia al entrar)"
echo
