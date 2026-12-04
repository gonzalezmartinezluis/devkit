#!/usr/bin/env bash
# make dev-env de cada subproyecto: su .env de desarrollo desde su .env.example, como en SensIA. Copia el ejemplo y
# rellena lo que va vacío:
#   PLUSVALIA_CLAVE_*                  la que ya tenía (si se regenera), la del .env de la raíz (la misma instalación),
#                                      la de local/secretos/ (la que usa Docker ahora) o una nueva (scripts/clave_nueva.sh)
#   PLUSVALIA_GID_VIDEO, _GID_RENDER   el grupo de este equipo (getent group video / render)
#   PLUSVALIA_GID_CERTIFICADOS         el grupo de quien lo usa (id -g), dueño del certificado de desarrollo
# El anterior queda en .env.bak (600, como el nuevo).
#   scripts/env_desarrollo.sh .env.example .env
# Pruebas: RAIZ_ENV=… SECRETOS_DIR=…
set -euo pipefail
EJEMPLO=$1 DESTINO=$2
RAIZ=$(cd "$(dirname "$0")/.." && pwd)
RAIZ_ENV=${RAIZ_ENV:-$RAIZ/.env}
SECRETOS_DIR=${SECRETOS_DIR:-$RAIZ/local/secretos}
umask 077

leer_valor() {  # leer_valor fichero CLAVE: el último valor, sin comillas
  local linea
  [[ -f "$1" ]] || return 0
  linea=$(grep -E "^$2=" "$1" | tail -n 1) || return 0
  linea="${linea#*=}"
  if [[ "$linea" == \'*\' || "$linea" == \"*\" ]]; then linea="${linea:1:${#linea}-2}"; fi
  printf '%s' "$linea"
}

ANTERIOR=""
if [[ -f "$DESTINO" ]]; then
  cp -p "$DESTINO" "$DESTINO.bak" && chmod 600 "$DESTINO.bak" && ANTERIOR="$DESTINO.bak"
  echo "♻️  $EJEMPLO ha cambiado: se regenera $DESTINO (el anterior, en $DESTINO.bak)"
fi
tmp=$(mktemp "$(dirname "$DESTINO")/.env.XXXXXX")
while IFS= read -r linea || [[ -n "$linea" ]]; do
  if [[ "$linea" =~ ^(PLUSVALIA_CLAVE_[A-Z_]+)=$ ]]; then
    v=${BASH_REMATCH[1]}; nombre=${v#PLUSVALIA_CLAVE_}; nombre=${nombre,,}
    valor=$(leer_valor "$ANTERIOR" "$v")
    [[ -n "$valor" ]] || valor=$(leer_valor "$RAIZ_ENV" "$v")
    [[ -n "$valor" || ! -r "$SECRETOS_DIR/$nombre" ]] || valor=$(tr -d '\r\n' < "$SECRETOS_DIR/$nombre")
    [[ -n "$valor" ]] || valor=$("$RAIZ/scripts/clave_nueva.sh" "$nombre")
    linea="$v='$valor'"
  elif [[ "$linea" =~ ^PLUSVALIA_GID_(VIDEO|RENDER)=$ ]]; then
    grupo=${BASH_REMATCH[1],,}
    linea="${linea}$(getent group "$grupo" | cut -d: -f3)"
  elif [[ "$linea" == "PLUSVALIA_GID_CERTIFICADOS=" ]]; then
    linea="${linea}$(id -g)"
  fi
  printf '%s\n' "$linea"
done < "$EJEMPLO" > "$tmp"
chmod 600 "$tmp" && mv "$tmp" "$DESTINO"
echo "$DESTINO listo (desde $EJEMPLO; las claves, en él)"
