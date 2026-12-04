#!/usr/bin/env bash
# Prueba de certbot.sh sin Docker: si paró el proxy para validar el dominio, lo vuelve a arrancar pase lo que pase; y
# «renovar» (el del cron) copia el par nuevo y recarga nginx, o deja entero el anterior si la copia falla.
# Uso: bash ci/prueba-certbot.sh
set -uo pipefail
RAIZ="$(cd "$(dirname "$0")/.." && pwd)" || exit 1
FALLOS=0

ok()    { echo "  ok    $1"; }
falla() { echo "  FALLA $1"; FALLOS=$((FALLOS + 1)); }

TMP="$(mktemp -d)" || exit 1
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/bin"
# docker falso: apunta cada orden y falla donde se le pide. Con EJECUTAR_COPIA=1, la copia del certificado se ejecuta
# de verdad, con las rutas del contenedor (-v carpeta:ruta) cambiadas por las carpetas de la prueba
cat > "$TMP/bin/docker" <<'FALSO'
#!/usr/bin/env bash
echo "$*" >> "$REGISTRO"
case "$*" in
  "compose ps -q proxy"|"compose ps -q --status running proxy") [[ "$PROXY_EN_MARCHA" == 1 ]] && echo 0123abcd ;;
  *" certonly "*) exit "$FALLA_CERTBOT" ;;
  *"--entrypoint sh "*)
    [[ "${EJECUTAR_COPIA:-0}" == 1 ]] || exit "$FALLA_COPIA"
    args=("$@")
    orden="${args[-1]}"
    for ((i = 0; i < ${#args[@]} - 1; i++)); do
      if [[ "${args[i]}" == "-v" ]]; then
        IFS=: read -r carpeta ruta _ <<<"${args[i + 1]}"
        orden="${orden//"$ruta"/"$carpeta"}"
      fi
    done
    exec sh -c "$orden" ;;
esac
exit 0
FALSO
chmod 755 "$TMP/bin/docker"

# caso <descripción> <proxy en marcha> <falla certbot> <falla la copia> <veces que debe arrancar el proxy>
caso() {
  local nombre="$1" registro="$TMP/registro" arranques
  : > "$registro"
  rm -rf "$TMP/pki"
  PATH="$TMP/bin:$PATH" PKI_DIR="$TMP/pki" REGISTRO="$registro" \
    PROXY_EN_MARCHA="$2" FALLA_CERTBOT="$3" FALLA_COPIA="$4" \
    bash "$RAIZ/certbot.sh" chatbot.prueba.example admin@prueba.example >/dev/null 2>&1 </dev/null
  arranques=$(grep -cx "compose start proxy" "$registro")
  if [[ "$arranques" == "$5" ]]; then ok "$nombre"; else falla "$nombre (arranca el proxy $arranques veces; se esperaban $5)"; fi
}

# renovar <descripción> <certificado de Let's Encrypt> <clave (vacía: no se puede leer)> <certificado que debe quedar>
#         <clave que debe quedar> <veces que debe recargar nginx>
# En una copia de certbot.sh en la carpeta de la prueba, que lee su .env (no el del repositorio)
renovar() {
  local nombre="$1" registro="$TMP/registro" dir="$TMP/raiz" pki="$TMP/pki" recargas cert clave
  local vivo="$pki/letsencrypt/live/chatbot.prueba.example"
  : > "$registro"
  rm -rf "$pki" "$dir"
  mkdir -p "$dir" "$vivo" "$pki/publico"
  cp "$RAIZ/certbot.sh" "$dir/"
  echo "DOMAIN_NAME='chatbot.prueba.example'" > "$dir/.env"
  echo cert-viejo > "$pki/publico/fullchain.pem"
  echo clave-vieja > "$pki/publico/privkey.pem"
  echo "$2" > "$vivo/fullchain.pem"
  [[ -z "$3" ]] || echo "$3" > "$vivo/privkey.pem"
  PATH="$TMP/bin:$PATH" PKI_DIR="$pki" REGISTRO="$registro" PROXY_EN_MARCHA=1 FALLA_CERTBOT=0 FALLA_COPIA=0 \
    EJECUTAR_COPIA=1 bash "$dir/certbot.sh" renovar >/dev/null 2>&1 </dev/null
  recargas=$(grep -cx "compose exec -T proxy nginx -s reload" "$registro")
  cert=$(cat "$pki/publico/fullchain.pem" 2>/dev/null)
  clave=$(cat "$pki/publico/privkey.pem" 2>/dev/null)
  if [[ "$cert" != "$4" || "$clave" != "$5" ]]; then
    falla "$nombre (queda «$cert» con «$clave»; se esperaba «$4» con «$5»)"
  elif [[ "$recargas" != "$6" ]]; then
    falla "$nombre (recarga nginx $recargas veces; se esperaban $6)"
  elif compgen -G "$pki/publico/.*.nuevo" >/dev/null; then
    falla "$nombre (quedan temporales en la salida)"
  else
    ok "$nombre"
  fi
}

echo "certbot.sh:"
caso "todo bien: vuelve a arrancar el proxy"               1 0 0 1
caso "Let's Encrypt falla: vuelve a arrancar el proxy"     1 1 0 1
caso "la copia del certificado falla: vuelve a arrancarlo" 1 0 1 1
caso "con el proxy parado no lo arranca"                   0 0 0 0
renovar "renovar: copia el par nuevo y recarga nginx"            cert-nuevo cert-nueva-clave cert-nuevo cert-nueva-clave 1
renovar "renovar sin certificado nuevo: no recarga nginx"        cert-viejo clave-vieja      cert-viejo clave-vieja      0
renovar "renovar con la clave ilegible: queda el par anterior"   cert-nuevo ""               cert-viejo clave-vieja      0

[[ $FALLOS -eq 0 ]] && echo "certbot.sh: correcto" || echo "certbot.sh: $FALLOS fallos"
exit $(( FALLOS > 0 ))
