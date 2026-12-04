#!/usr/bin/env bash
# Certificado de Let's Encrypt (lo llama env.sh; la renovación es manual).
# ./certbot.sh <dominio> <correo> [--staging]
# ./certbot.sh renovar
set -Eeuo pipefail
umask 027

cd "$(dirname "$0")"
CERTBOT_IMG="certbot/certbot:v5.8.0@sha256:f70ad0adbb7e117f0fe42a63c553f28ea451edabc0148757b6efcd9735acaa20"
PKI_DIR="${PKI_DIR:-$(cd .. && pwd)/pki}"
LE_DIR="$PKI_DIR/letsencrypt"
SALIDA="${SALIDA:-$PKI_DIR/publico}"
PUERTO_HTTP="${PUERTO_HTTP:-80}"
VOL_ACME="minerva_acme-webroot"

fallo() { echo "[!] $*" >&2; exit 1; }

# Sin root: estado en LE_DIR; trabajo y logs, dentro del contenedor
USUARIO="$(id -u):$(id -g)"
DIRS_CERTBOT=(--work-dir /tmp/certbot --logs-dir /tmp/certbot/logs)

validar_dominio() {
  [[ "$1" =~ ^[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?$ ]] || fallo "Dominio no válido: '$1'."
}

# Las instalaciones antiguas tienen LE_DIR de root
comprobar_propietario() {
  [[ -d "$LE_DIR" ]] || return 0
  if [[ -n "$(find "$LE_DIR" ! -user "$(id -u)" -print -quit 2>/dev/null)" ]]; then
    fallo "Hay ficheros de otro usuario en $LE_DIR. Una sola vez: sudo chown -R $USUARIO '$LE_DIR'"
  fi
}

exec 9>.certbot.lock
flock -n 9 || fallo "Ya hay otro certbot.sh en marcha."

# Primero los dos a temporales y luego cada uno a su sitio con mv (un renombrado en la misma carpeta): si algo falla,
# queda el par anterior entero y no un certificado nuevo con la clave vieja, con el que nginx no arrancaría.
copiar() {
  local dom="$1"
  docker run --rm --user "$(id -u):$(stat -c %g "$PKI_DIR")" --entrypoint sh \
    -v "$LE_DIR:/etc/letsencrypt:ro" -v "$SALIDA:/salida" "$CERTBOT_IMG" -c \
    "cd /salida \
     && { cp -L '/etc/letsencrypt/live/$dom/fullchain.pem' .fullchain.pem.nuevo \
          && cp -L '/etc/letsencrypt/live/$dom/privkey.pem' .privkey.pem.nuevo \
          && chmod 640 .fullchain.pem.nuevo .privkey.pem.nuevo \
          || { rm -f .fullchain.pem.nuevo .privkey.pem.nuevo; exit 1; }; } \
     && mv -f .privkey.pem.nuevo privkey.pem \
     && mv -f .fullchain.pem.nuevo fullchain.pem"
}

obtener() {
  local dom="$1" correo="$2" staging="${3:-}" proxy=""
  validar_dominio "$dom"
  [[ -z "$staging" || "$staging" == "--staging" ]] || fallo "Tercer argumento desconocido: '$staging' (solo --staging)."
  comprobar_propietario
  mkdir -p "$LE_DIR" "$SALIDA"
  proxy=$(docker compose ps -q proxy 2>/dev/null || true)
  if [[ -n "$proxy" ]]; then
    echo "[*] Parando el proxy mientras se valida el dominio por el puerto $PUERTO_HTTP..."
    docker compose stop proxy
    # Vuelve a arrancar al salir, también si algo falla o se interrumpe
    trap 'docker compose start proxy' EXIT
  fi
  # shellcheck disable=SC2086
  docker run --rm --user "$USUARIO" -p "$PUERTO_HTTP:8080" -v "$LE_DIR:/etc/letsencrypt" "$CERTBOT_IMG" \
    "${DIRS_CERTBOT[@]}" certonly --standalone --http-01-port 8080 --non-interactive --agree-tos \
    -m "$correo" -d "$dom" --cert-name "$dom" $staging \
    || fallo "Let's Encrypt no ha emitido el certificado (ver arriba)."
  copiar "$dom"
  echo "[*] Certificado en $SALIDA (fullchain.pem y privkey.pem)."
}

renovar() {
  local dom antes despues
  [[ -f .env ]] || fallo "No hay .env en $(pwd)."
  dom=$(grep -E '^DOMAIN_NAME=' .env | tail -1 | cut -d= -f2- | tr -d "'\"")
  [[ -n "$dom" ]] || fallo "No encuentro DOMAIN_NAME en .env."
  validar_dominio "$dom"
  comprobar_propietario
  # La validación usa /.well-known/acme-challenge del proxy
  [[ -n "$(docker compose ps -q --status running proxy 2>/dev/null || true)" ]] \
    || fallo "El proxy no está en marcha: arráncalo (make up) o pide un certificado nuevo con $0 <dominio> <correo>."
  antes=$(sha256sum "$SALIDA/fullchain.pem" 2>/dev/null || true)
  # Docker crea el volumen del webroot como root
  docker run --rm --entrypoint chown -v "$VOL_ACME:/var/www/certbot" "$CERTBOT_IMG" "$USUARIO" /var/www/certbot
  docker run --rm --user "$USUARIO" -v "$LE_DIR:/etc/letsencrypt" -v "$VOL_ACME:/var/www/certbot" "$CERTBOT_IMG" \
    "${DIRS_CERTBOT[@]}" renew --webroot -w /var/www/certbot --non-interactive
  copiar "$dom"
  despues=$(sha256sum "$SALIDA/fullchain.pem")
  if [[ "$antes" != "$despues" ]]; then
    docker compose exec -T proxy nginx -s reload </dev/null
    echo "[*] Certificado renovado y nginx recargado."
  else
    echo "[*] El certificado no necesitaba renovarse."
  fi
}

case "${1:-}" in
  renovar) renovar ;;
  ""|-h|--help) sed -n '3,12p' "$0" ;;
  *) [[ $# -ge 2 ]] || fallo "Uso: $0 <dominio> <correo> [--staging] | $0 renovar"
     obtener "$1" "$2" "${3:-}" ;;
esac
