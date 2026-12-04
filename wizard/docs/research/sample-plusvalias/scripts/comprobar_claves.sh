#!/usr/bin/env bash
# make up (configurado): que el .env tenga todas las claves que pide .env.example (las PLUSVALIA_CLAVE_*), como hace
# SensIA con «${VAR:?}» en Compose. Aquí no puede ser en Compose: en desarrollo cada subproyecto trae solo las suyas.
# Compose las pasa a cada servicio como variables; este paso solo comprueba, nunca las muestra.
#   scripts/comprobar_claves.sh .env [.env.example]
set -euo pipefail
ENV=$1
EJEMPLO=${2:-$(dirname "$ENV")/.env.example}
[ -f "$ENV" ] || { echo "Falta $ENV: ./env.sh (producción) o make dev-env (desarrollo)" >&2; exit 1; }
[ -f "$EJEMPLO" ] || exit 0

leer_valor() {  # leer_valor fichero CLAVE: el último valor, sin comillas
  local linea
  linea=$(grep -E "^$2=" "$1" | tail -n 1) || return 0
  linea="${linea#*=}"
  if [[ "$linea" == \'*\' || "$linea" == \"*\" ]]; then linea="${linea:1:${#linea}-2}"; fi
  printf '%s' "$linea"
}

faltan=()
while read -r v; do
  [[ -n "$(leer_valor "$ENV" "$v")" ]] || faltan+=("$v")
done < <(sed -n 's/^\(PLUSVALIA_CLAVE_[A-Z_]*\)=.*/\1/p' "$EJEMPLO" | sort -u)
if (( ${#faltan[@]} )); then
  echo "Faltan claves en $ENV: ${faltan[*]}" >&2
  echo "Las genera ./env.sh (producción) o make dev-env (desarrollo)." >&2
  exit 1
fi
