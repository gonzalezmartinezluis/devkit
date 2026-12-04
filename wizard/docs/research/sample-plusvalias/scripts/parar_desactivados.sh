#!/usr/bin/env bash
# make up: para los servicios opcionales cuyo perfil (correo, obs) ya no está en COMPOSE_PROFILES. Compose no los
# para solo: «up» deja en marcha los de un perfil que se ha quitado. Sus volúmenes y datos se conservan.
set -euo pipefail
cd "$(dirname "$0")/.."
C="docker compose"

activos=" $($C config --services | tr '\n' ' ') "
parar=()
for s in $($C --profile '*' config --services); do
  case "$activos" in *" $s "*) ;; *) [ -n "$($C --profile '*' ps -q "$s")" ] && parar+=("$s") ;; esac
done
if [ "${#parar[@]}" -gt 0 ]; then
  echo "Parando lo desactivado en .env (./env.sh): ${parar[*]}"
  $C --profile '*' stop "${parar[@]}"
fi
