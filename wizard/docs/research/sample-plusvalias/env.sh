#!/usr/bin/env bash
# =============================================================================
# Plusvalía municipal · asistente de instalación, al estilo del env.sh de SensIA
#
#   ./env.sh          (make configure)       la instalación completa: dominio y puertos, certificado HTTPS
#                                            (autofirmado, propio o Let's Encrypt), administrador inicial,
#                                            modelo (Ollama local con su aceleración o Google Cloud Run),
#                                            claves (generadas), correo y observabilidad
#   ./env.sh correo   (make configure-mail)  solo el correo saliente
#   ./env.sh obs      (make configure-obs)   solo la observabilidad: Grafana, Loki y Alloy
#
# Lee .env.example (los valores por defecto, sin las claves) y, si existe, el .env de ahora (punto de partida);
# pregunta, genera las claves que falten y escribe el .env definitivo por secciones (600; el anterior, en
# .env.bak.<fecha>). El certificado del dominio queda en local/certificados/publico/ (la CA interna del autofirmado, en
# local/certificados/ca/, que no se monta en ningún contenedor). Las claves se consultan en el .env y Compose se las pasa a cada servicio como variables, como en
# SensIA. Las de una instalación anterior (0.11) que solo estén en local/secretos/ se conservan. Es la
# configuración de producción (make up); el desarrollo (make run) usa el
# .env de cada subproyecto (make dev-env), como en SensIA. Con make up, si no hay .env, se lanza solo.
# Pruebas: ENV_FILE=… SECRETOS_DIR=… CERTIFICADOS_DIR=… CERTBOT=… DOCKER_SOCKET=… DISPOSITIVOS=… ./env.sh [correo|obs]
# =============================================================================
# Variables leídas y escritas por nombre (${!clave}, printf -v)
# shellcheck disable=SC2034
set -Eeuo pipefail
umask 077
cd "$(dirname "$0")"  # raíz del repositorio

ENV_FILE="${ENV_FILE:-.env}"
EJEMPLO_FILE=".env.example"
DOCKER_SOCKET="${DOCKER_SOCKET:-/var/run/docker.sock}"
SECRETOS_DIR="${SECRETOS_DIR:-local/secretos}"
SECRETO="$SECRETOS_DIR/correo"
CLAVE_NUBE="$SECRETOS_DIR/cloud_run_invoker.json"
DISPOSITIVOS="${DISPOSITIVOS:-/dev}"  # donde se buscan kfd y dri (las pruebas usan otra carpeta)
# Certificados, como la PKI de SensIA: ca/ no se monta nunca; publico/, solo en el proxy
CERTIFICADOS_DIR="${CERTIFICADOS_DIR:-local/certificados}"
DIR_CA="$CERTIFICADOS_DIR/ca"
DIR_PUBLICO="$CERTIFICADOS_DIR/publico"
CA_INTERNA="ca_interna"
CERTBOT="${CERTBOT:-scripts/certbot.sh}"

VERDE='\033[0;32m'; ROJO='\033[0;31m'; AMARILLO='\033[1;33m'; CIAN='\033[0;36m'; NC='\033[0m'
titulo() { echo -e "\n${CIAN}--- $* ---${NC}"; }
info()   { echo -e "${CIAN}[*] $*${NC}"; }
ok()     { echo -e "${VERDE}✅ $*${NC}"; }
aviso()  { echo -e "${AMARILLO}⚠️  $*${NC}"; }
error()  { echo -e "${ROJO}[!] $*${NC}" >&2; }
fallo()  { error "$*"; exit 1; }

trap 'error "Error inesperado en la línea $LINENO. No se ha cambiado nada."' ERR
trap 'echo; error "Cancelado. No se ha cambiado nada."; exit 1' INT

# Todas las del .env, por secciones (escribir_env). Una nueva va aquí, en su sección y en .env.example.
SECCION_ACCESO=(PLUSVALIA_DOMINIO PLUSVALIA_PUERTO_HTTP PLUSVALIA_PUERTO_HTTPS PLUSVALIA_URL_PUBLICA PLUSVALIA_CERTIFICADO
  PLUSVALIA_DIR_CERTIFICADOS PLUSVALIA_GID_CERTIFICADOS PLUSVALIA_PUERTO_LOCAL)
SECCION_ADMIN=(PLUSVALIA_ADMIN_USUARIO PLUSVALIA_ADMIN_NOMBRE)
SECCION_MODELO=(COMPOSE_FILE PLUSVALIA_ACELERACION PLUSVALIA_MODELO PLUSVALIA_CLOUD_RUN_URL PLUSVALIA_GID_VIDEO
  PLUSVALIA_GID_RENDER)
SECCION_ANALISIS=(PLUSVALIA_LLM PLUSVALIA_CONVERSOR PLUSVALIA_LOG_NIVEL)
SECCION_REVISION=(PLUSVALIA_CUATRO_OJOS PLUSVALIA_SESION_MINUTOS PLUSVALIA_MAX_BYTES PLUSVALIA_COOKIE_SEGURA)
SECCION_CORREO=(
  PLUSVALIA_CORREO_MODO PLUSVALIA_CORREO_SERVIDOR PLUSVALIA_CORREO_PUERTO PLUSVALIA_CORREO_TLS
  PLUSVALIA_CORREO_USUARIO PLUSVALIA_CORREO_REMITENTE PLUSVALIA_CORREO_NOMBRE
  PLUSVALIA_CORREO_OAUTH_CONCESION PLUSVALIA_CORREO_OAUTH_URL PLUSVALIA_CORREO_OAUTH_CLIENTE
  PLUSVALIA_CORREO_OAUTH_SCOPE PLUSVALIA_CORREO_CLAVE PLUSVALIA_CORREO_OAUTH_SECRETO PLUSVALIA_CORREO_OAUTH_REFRESCO
)
SECCION_PERFILES=(COMPOSE_PROFILES PLUSVALIA_PUERTO_GRAFANA PLUSVALIA_GID_DOCKER)
# Solo para make backup (backend-db/scripts/copia_seguridad.sh): ./env.sh no la pregunta, la conserva
SECCION_COPIAS=(PLUSVALIA_COPIA_DESTINATARIO)
# Las claves generadas: PLUSVALIA_CLAVE_<NOMBRE>; Compose se las pasa a cada servicio como variables
CLAVES=(
  PLUSVALIA_CLAVE_PG_SUPERUSUARIO PLUSVALIA_CLAVE_PG_ADMIN PLUSVALIA_CLAVE_PG_API PLUSVALIA_CLAVE_PG_WORKER
  PLUSVALIA_CLAVE_PG_EXTRACCION PLUSVALIA_CLAVE_PG_CORREO PLUSVALIA_CLAVE_TESTIGO_SISTEMA
  PLUSVALIA_CLAVE_ADMIN_INICIAL PLUSVALIA_CLAVE_GRAFANA_ADMIN
)
VARIABLES_ENV=("${SECCION_ACCESO[@]}" "${SECCION_ADMIN[@]}" "${SECCION_MODELO[@]}" "${SECCION_ANALISIS[@]}"
  "${SECCION_REVISION[@]}" "${SECCION_CORREO[@]}" "${SECCION_PERFILES[@]}" "${SECCION_COPIAS[@]}" "${CLAVES[@]}")
# De versiones anteriores y ya sin uso: no se conservan en «Otras» (PLUSVALIA_MUNICIPIO, desde la 0.12.0)
OBSOLETAS=(PLUSVALIA_MUNICIPIO)
# Nunca se toman de .env.example: las claves, lo que depende de este equipo y la dirección (sale del dominio)
VARIABLES_NO_EJEMPLO=(
  "${CLAVES[@]}" PLUSVALIA_CORREO_CLAVE PLUSVALIA_CORREO_OAUTH_SECRETO PLUSVALIA_CORREO_OAUTH_REFRESCO
  PLUSVALIA_GID_VIDEO PLUSVALIA_GID_RENDER PLUSVALIA_GID_DOCKER PLUSVALIA_GID_CERTIFICADOS PLUSVALIA_URL_PUBLICA
)
ACELERACIONES="rocm vulkan nvidia cpu"
MODELO_GRAFICA="gemma4:12b"  # el de la línea base del banco de extracción
MODELO_CPU="gemma4:e4b"      # pequeño, para equipos sin gráfica
MODELO_NUBE="gemma4:26b"     # el del Ollama de Cloud Run (cloud-run/config.sh)

# Por si .env.example falta o no trae alguna variable
valores_por_defecto() {
  local clave
  for clave in "${VARIABLES_ENV[@]}"; do printf -v "$clave" '%s' ""; done
  PLUSVALIA_DOMINIO="valia.tuorganismo.es"; PLUSVALIA_PUERTO_HTTP="80"; PLUSVALIA_PUERTO_HTTPS="443"
  PLUSVALIA_CERTIFICADO="autofirmado"; PLUSVALIA_DIR_CERTIFICADOS="./local/certificados/publico"
  PLUSVALIA_PUERTO_LOCAL="9090"; PLUSVALIA_ADMIN_USUARIO="admin"; PLUSVALIA_ADMIN_NOMBRE="Administrador"
  PLUSVALIA_MODELO="$MODELO_GRAFICA"; PLUSVALIA_LLM="ollama"; PLUSVALIA_CONVERSOR="pymupdf"; PLUSVALIA_LOG_NIVEL="INFO"
  PLUSVALIA_CORREO_MODO="ninguno"; PLUSVALIA_CORREO_PUERTO="587"; PLUSVALIA_CORREO_NOMBRE="Plusvalía municipal"
  PLUSVALIA_PUERTO_GRAFANA="9092"
  # Los mismos que el código (y que docker-compose.yml)
  PLUSVALIA_CUATRO_OJOS="0"; PLUSVALIA_SESION_MINUTOS="60"; PLUSVALIA_MAX_BYTES="52428800"; PLUSVALIA_COOKIE_SEGURA="0"
  COMPOSE_FILE="docker-compose.yml"; PLUSVALIA_ACELERACION="cpu"
}

leer_valor() {  # leer_valor fichero CLAVE: el último valor, sin comillas
  local linea
  [[ -f "$1" ]] || return 0
  linea=$(grep -E "^$2=" "$1" | tail -n 1) || return 0
  linea="${linea#*=}"
  if [[ "$linea" == \'*\' || "$linea" == \"*\" ]]; then linea="${linea:1:${#linea}-2}"; fi
  printf '%s' "$linea"
}

preguntar() {  # preguntar "mensaje" VARIABLE [defecto]
  local respuesta defecto="${3-}"
  while true; do
    if [[ -n "$defecto" ]]; then
      read -r -p "🔹 $1 [$defecto]: " respuesta; respuesta="${respuesta:-$defecto}"
    else
      read -r -p "🔹 $1: " respuesta
    fi
    if [[ "$respuesta" == *"'"* ]]; then error "No se admiten comillas simples."; continue; fi
    printf -v "$2" '%s' "$respuesta"; return 0
  done
}

preguntar_obligatorio() {
  while true; do
    preguntar "$1" "$2" "${3-}"
    [[ -n "${!2}" ]] && return 0
    error "Este dato es obligatorio."
  done
}

preguntar_puerto() {
  while true; do
    preguntar_obligatorio "$1" "$2" "${!2}"
    if [[ "${!2}" =~ ^[0-9]+$ ]] && (( ${!2} >= 1 && ${!2} <= 65535 )); then return 0; fi
    error "Puerto no válido."
  done
}

preguntar_publicacion() {  # [IP:]puerto, como lo entiende Docker Compose
  local puerto ip
  while true; do
    preguntar_obligatorio "$1" "$2" "${!2}"
    puerto="${!2##*:}"; ip=""
    [[ "${!2}" != *:* ]] || ip="${!2%:*}"
    if [[ "$puerto" =~ ^[0-9]+$ ]] && (( puerto >= 1 && puerto <= 65535 )) \
       && [[ -z "$ip" || "$ip" =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]]; then return 0; fi
    error "Puerto no válido: un número o IP:puerto (p. ej. 443 o 192.168.1.10:443)."
  done
}

preguntar_secreto() {  # sin eco; Enter mantiene el de ahora
  local respuesta actual="${!2-}"
  while true; do
    if [[ -n "$actual" ]]; then
      read -r -s -p "🔹 $1 [Enter para mantener el de ahora]: " respuesta
    else
      read -r -s -p "🔹 $1: " respuesta
    fi
    echo
    respuesta="${respuesta:-$actual}"
    if [[ -z "$respuesta" ]]; then error "Este dato es obligatorio."; continue; fi
    if [[ "$respuesta" == *$'\n'* ]]; then error "Sin saltos de línea."; continue; fi
    # Como en preguntar: el .env va entre comillas simples (I-39)
    if [[ "$respuesta" == *"'"* ]]; then
      error "No se admiten comillas simples: el .env las usa para delimitar los valores (cámbiala en el servidor)."
      continue
    fi
    printf -v "$2" '%s' "$respuesta"; return 0
  done
}

confirmar() {  # confirmar "mensaje" [s|n]
  local respuesta opciones="s/N" defecto="${2:-n}"
  [[ "$defecto" == "s" ]] && opciones="S/n"
  read -r -p "🔹 $1 ($opciones): " respuesta
  [[ "${respuesta:-$defecto}" =~ ^[sS]$ ]]
}

# openssl, con su salida solo si falla
ossl() {
  local salida
  if ! salida="$(openssl "$@" 2>&1)"; then error "openssl $1 ha fallado:"; echo "$salida" >&2; exit 1; fi
}

url_derivada() {  # https://dominio, con el puerto si no es el 443
  local puerto="${PLUSVALIA_PUERTO_HTTPS##*:}"
  if [[ "$puerto" == 443 ]]; then echo "https://$PLUSVALIA_DOMINIO"
  else echo "https://$PLUSVALIA_DOMINIO:$puerto"; fi
}

# Un certificado aportado, como en SensIA: formato, pareja con la clave, caducidad, nombre y cadena
validar_certificado() {  # validar_certificado certificado clave: 1 si no vale (y dice por qué)
  local cert="$1" clave="$2" pub_cert pub_clave
  openssl x509 -noout -in "$cert" 2>/dev/null || { error "«$cert» no es un certificado PEM."; return 1; }
  pub_cert="$(openssl x509 -noout -pubkey -in "$cert" | openssl sha256)"
  pub_clave="$(openssl pkey -pubout -in "$clave" -passin pass: 2>/dev/null | openssl sha256)" \
    || { error "No se puede leer la clave «$clave» (¿con contraseña? Hace falta sin ella)."; return 1; }
  [[ "$pub_cert" == "$pub_clave" ]] || { error "La clave privada no es la del certificado."; return 1; }
  openssl x509 -noout -checkend 0 -in "$cert" >/dev/null || { error "El certificado ha caducado."; return 1; }
  openssl x509 -noout -checkend 2592000 -in "$cert" >/dev/null || aviso "El certificado caduca en menos de 30 días."
  [[ "$(openssl x509 -noout -checkhost "$PLUSVALIA_DOMINIO" -in "$cert")" == *"does match"* ]] \
    || aviso "El certificado no incluye $PLUSVALIA_DOMINIO entre sus nombres: el navegador avisará."
  [[ "$(grep -c "BEGIN CERTIFICATE" "$cert")" -ge 2 ]] \
    || aviso "Solo trae un certificado: si lo emite una CA intermedia, añade los intermedios al final (cadena)."
  return 0
}

limpiar_oauth() {
  PLUSVALIA_CORREO_OAUTH_CONCESION=""; PLUSVALIA_CORREO_OAUTH_URL=""; PLUSVALIA_CORREO_OAUTH_CLIENTE=""
  PLUSVALIA_CORREO_OAUTH_SCOPE=""; PLUSVALIA_CORREO_OAUTH_SECRETO=""; PLUSVALIA_CORREO_OAUTH_REFRESCO=""
}

paso_correo() {
  titulo "Correo saliente: los enlaces para elegir la contraseña (altas y contraseñas olvidadas)"
  echo "  1) Servidor SMTP con usuario y contraseña"
  echo "  2) Relay del organismo sin autenticación (autoriza por IP)"
  echo "  3) SMTP con OAuth2 (Microsoft 365, Google Workspace u otro proveedor)"
  echo "  4) Sin correo: el administrador copia el mensaje y lo envía él"
  local opcion defecto
  case "$PLUSVALIA_CORREO_MODO" in smtp) defecto=1 ;; relay) defecto=2 ;; oauth2) defecto=3 ;; *) defecto=4 ;; esac
  while true; do
    preguntar "Elige una opción" opcion "$defecto"
    [[ "$opcion" =~ ^[1-4]$ ]] && break
    error "Opción no válida."
  done
  case "$opcion" in
    1)
      PLUSVALIA_CORREO_MODO="smtp"; limpiar_oauth
      preguntar_obligatorio "Servidor SMTP" PLUSVALIA_CORREO_SERVIDOR "$PLUSVALIA_CORREO_SERVIDOR"
      PLUSVALIA_CORREO_PUERTO="${PLUSVALIA_CORREO_PUERTO:-587}"
      preguntar_puerto "Puerto (587 = STARTTLS, 465 = TLS)" PLUSVALIA_CORREO_PUERTO
      preguntar_obligatorio "Usuario SMTP" PLUSVALIA_CORREO_USUARIO "$PLUSVALIA_CORREO_USUARIO"
      preguntar_secreto "Contraseña SMTP" PLUSVALIA_CORREO_CLAVE
      ;;
    2)
      PLUSVALIA_CORREO_MODO="relay"; limpiar_oauth
      aviso "El relay debe aceptar correo de la IP de este equipo."
      preguntar_obligatorio "Servidor relay del organismo" PLUSVALIA_CORREO_SERVIDOR "$PLUSVALIA_CORREO_SERVIDOR"
      PLUSVALIA_CORREO_PUERTO="${PLUSVALIA_CORREO_PUERTO:-25}"
      preguntar_puerto "Puerto" PLUSVALIA_CORREO_PUERTO
      PLUSVALIA_CORREO_USUARIO=""; PLUSVALIA_CORREO_CLAVE=""
      ;;
    3)
      paso_oauth
      ;;
    4)
      PLUSVALIA_CORREO_MODO="ninguno"; limpiar_oauth
      PLUSVALIA_CORREO_SERVIDOR=""; PLUSVALIA_CORREO_PUERTO=""; PLUSVALIA_CORREO_TLS=""
      PLUSVALIA_CORREO_USUARIO=""; PLUSVALIA_CORREO_REMITENTE=""; PLUSVALIA_CORREO_CLAVE=""
      aviso "Sin correo, quien olvide la contraseña tendrá que pedir un enlace a un administrador."
      return 0
      ;;
  esac
  # 465: TLS desde el principio; el resto, STARTTLS (el relay, si lo admite)
  if [[ "$PLUSVALIA_CORREO_PUERTO" == "465" ]]; then
    PLUSVALIA_CORREO_TLS="tls"
  elif [[ "$PLUSVALIA_CORREO_MODO" == "relay" ]] && ! confirmar "¿El relay admite STARTTLS (cifrado)?" s; then
    PLUSVALIA_CORREO_TLS="ninguno"
  else
    PLUSVALIA_CORREO_TLS="starttls"
  fi
  preguntar_obligatorio "Remitente de los correos (dirección)" PLUSVALIA_CORREO_REMITENTE \
    "${PLUSVALIA_CORREO_REMITENTE:-${PLUSVALIA_CORREO_USUARIO:-}}"
  preguntar_obligatorio "Nombre del remitente" PLUSVALIA_CORREO_NOMBRE "$PLUSVALIA_CORREO_NOMBRE"
}

# El testigo lo pide el servicio correo al enviar; aquí solo se guardan los datos del cliente.
paso_oauth() {
  local proveedor defecto=1 tenant=""
  PLUSVALIA_CORREO_MODO="oauth2"; PLUSVALIA_CORREO_CLAVE=""
  echo "  Proveedor: 1) Microsoft 365   2) Google Workspace   3) Otro (Keycloak, etc.)"
  [[ "$PLUSVALIA_CORREO_OAUTH_URL" == *googleapis* ]] && defecto=2
  [[ -n "$PLUSVALIA_CORREO_OAUTH_URL" && "$PLUSVALIA_CORREO_OAUTH_URL" != *microsoftonline* \
     && "$PLUSVALIA_CORREO_OAUTH_URL" != *googleapis* ]] && defecto=3
  while true; do
    preguntar "Proveedor" proveedor "$defecto"
    [[ "$proveedor" =~ ^[1-3]$ ]] && break
    error "Opción no válida."
  done
  case "$proveedor" in
    1)
      aviso "Microsoft 365: aplicación en Entra ID con el permiso SMTP.SendAsApp y el buzón autorizado en Exchange."
      PLUSVALIA_CORREO_SERVIDOR="smtp.office365.com"; PLUSVALIA_CORREO_PUERTO="587"
      PLUSVALIA_CORREO_OAUTH_CONCESION="client_credentials"
      PLUSVALIA_CORREO_OAUTH_SCOPE="https://outlook.office365.com/.default"; PLUSVALIA_CORREO_OAUTH_REFRESCO=""
      if [[ "$PLUSVALIA_CORREO_OAUTH_URL" =~ login\.microsoftonline\.com/([^/]+)/ ]]; then tenant="${BASH_REMATCH[1]}"; fi
      preguntar_obligatorio "ID del tenant (directorio) de Entra ID" tenant "$tenant"
      PLUSVALIA_CORREO_OAUTH_URL="https://login.microsoftonline.com/${tenant}/oauth2/v2.0/token"
      ;;
    2)
      aviso "Google Workspace: cliente OAuth y un testigo de refresco del buzón con el scope https://mail.google.com/."
      PLUSVALIA_CORREO_SERVIDOR="smtp.gmail.com"; PLUSVALIA_CORREO_PUERTO="587"
      PLUSVALIA_CORREO_OAUTH_CONCESION="refresh_token"
      PLUSVALIA_CORREO_OAUTH_URL="https://oauth2.googleapis.com/token"; PLUSVALIA_CORREO_OAUTH_SCOPE=""
      ;;
    3)
      preguntar_obligatorio "Servidor SMTP" PLUSVALIA_CORREO_SERVIDOR "$PLUSVALIA_CORREO_SERVIDOR"
      PLUSVALIA_CORREO_PUERTO="${PLUSVALIA_CORREO_PUERTO:-587}"
      preguntar_puerto "Puerto (587 = STARTTLS, 465 = TLS)" PLUSVALIA_CORREO_PUERTO
      while true; do
        preguntar "Tipo de concesión (client_credentials o refresh_token)" PLUSVALIA_CORREO_OAUTH_CONCESION \
          "${PLUSVALIA_CORREO_OAUTH_CONCESION:-client_credentials}"
        [[ "$PLUSVALIA_CORREO_OAUTH_CONCESION" == client_credentials \
           || "$PLUSVALIA_CORREO_OAUTH_CONCESION" == refresh_token ]] && break
        error "Opción no válida."
      done
      preguntar_obligatorio "URL del testigo (https://…)" PLUSVALIA_CORREO_OAUTH_URL "$PLUSVALIA_CORREO_OAUTH_URL"
      preguntar "Scope (Enter si no hace falta)" PLUSVALIA_CORREO_OAUTH_SCOPE "$PLUSVALIA_CORREO_OAUTH_SCOPE"
      ;;
  esac
  preguntar_obligatorio "Buzón que envía (usuario SMTP)" PLUSVALIA_CORREO_USUARIO "$PLUSVALIA_CORREO_USUARIO"
  preguntar_obligatorio "ID de cliente (client_id)" PLUSVALIA_CORREO_OAUTH_CLIENTE "$PLUSVALIA_CORREO_OAUTH_CLIENTE"
  preguntar_secreto "Secreto de cliente (client_secret)" PLUSVALIA_CORREO_OAUTH_SECRETO
  if [[ "$PLUSVALIA_CORREO_OAUTH_CONCESION" == "refresh_token" ]]; then
    preguntar_secreto "Testigo de refresco (refresh token)" PLUSVALIA_CORREO_OAUTH_REFRESCO
  else
    PLUSVALIA_CORREO_OAUTH_REFRESCO=""
  fi
  # Con OAuth2 el remitente suele tener que ser el propio buzón (o un alias suyo)
  PLUSVALIA_CORREO_REMITENTE="${PLUSVALIA_CORREO_REMITENTE:-$PLUSVALIA_CORREO_USUARIO}"
}

# Cuatro ojos (M-04): quien ha revisado un expediente no puede aprobarlo. Se propone lo de ahora (no, en una
# instalación nueva, como el código)
paso_cuatro_ojos() {
  titulo "Aprobación: cuatro ojos"
  echo "  Con cuatro ojos, quien ha revisado un expediente no puede aprobarlo: lo aprueba otra persona con rol"
  echo "  aprobador. Recomendado si el organismo tiene dos aprobadores o más; con uno solo, no podría aprobar lo que"
  echo "  revise él."
  local defecto=n
  [[ "$PLUSVALIA_CUATRO_OJOS" == 1 ]] && defecto=s
  if confirmar "¿Activar cuatro ojos?" "$defecto"; then PLUSVALIA_CUATRO_OJOS=1; else PLUSVALIA_CUATRO_OJOS=0; fi
}

con_perfil() {  # con_perfil nombre: ¿está en COMPOSE_PROFILES?
  [[ ",${COMPOSE_PROFILES:-}," == *",$1,"* ]]
}

perfil() {  # perfil nombre si|no: COMPOSE_PROFILES con ese perfil puesto o quitado, sin tocar los demás
  local p salida=() lista=()
  IFS=',' read -r -a lista <<< "${COMPOSE_PROFILES:-}"
  for p in "${lista[@]}"; do [[ -n "$p" && "$p" != "$1" ]] && salida+=("$p"); done
  [[ "$2" == si ]] && salida+=("$1")
  COMPOSE_PROFILES="$(IFS=','; printf '%s' "${salida[*]}")"
}

paso_obs() {
  titulo "Observabilidad (opcional): los registros de los servicios en Grafana"
  echo "  Grafana, Loki y Alloy en este equipo. Grafana solo escucha en 127.0.0.1 y nada sale del equipo; los"
  echo "  registros no llevan texto de los documentos. Ocupa unos 1,5 GB de memoria como mucho."
  local defecto=n
  con_perfil obs && defecto=s
  if ! confirmar "¿Activar la observabilidad?" "$defecto"; then
    perfil obs no
    return 0
  fi
  if [[ ! -e "$DOCKER_SOCKET" ]]; then
    error "No existe $DOCKER_SOCKET (¿Docker sin root?): Alloy lee los registros a través de él. Queda desactivada."
    perfil obs no
    return 0
  fi
  PLUSVALIA_GID_DOCKER="$(stat -c %g "$DOCKER_SOCKET")"
  PLUSVALIA_PUERTO_GRAFANA="${PLUSVALIA_PUERTO_GRAFANA:-9092}"
  preguntar_puerto "Puerto de Grafana en 127.0.0.1" PLUSVALIA_PUERTO_GRAFANA
  perfil obs si
}

cargar_fichero() {  # cargar_fichero fichero [sin_secretos]: las variables que trae con valor
  local fichero="$1" modo="${2-}" clave valor
  for clave in "${VARIABLES_ENV[@]}"; do
    if [[ "$modo" == sin_secretos && " ${VARIABLES_NO_EJEMPLO[*]} " == *" $clave "* ]]; then continue; fi
    valor="$(leer_valor "$fichero" "$clave")"
    [[ -z "$valor" ]] || printf -v "$clave" '%s' "$valor"
  done
}

# Las claves de una instalación anterior (0.11 y antes) que estaban solo en local/secretos/: se conservan
cargar_anteriores() {
  local clave nombre
  for clave in "${CLAVES[@]}"; do
    nombre="${clave#PLUSVALIA_CLAVE_}"; nombre="${nombre,,}"
    if [[ -z "${!clave}" && -r "$SECRETOS_DIR/$nombre" ]]; then printf -v "$clave" '%s' "$(tr -d '\r\n' < "$SECRETOS_DIR/$nombre")"; fi
  done
  if [[ -f "$SECRETO" ]] && ! grep -qE '^PLUSVALIA_CORREO_(CLAVE|OAUTH_SECRETO|OAUTH_REFRESCO)=' "$ENV_FILE" 2>/dev/null; then
    PLUSVALIA_CORREO_CLAVE="$(leer_valor "$SECRETO" clave)"
    PLUSVALIA_CORREO_OAUTH_SECRETO="$(leer_valor "$SECRETO" oauth_secreto)"
    PLUSVALIA_CORREO_OAUTH_REFRESCO="$(leer_valor "$SECRETO" oauth_refresco)"
  fi
}

cargar() {
  valores_por_defecto
  [[ ! -f "$EJEMPLO_FILE" ]] || cargar_fichero "$EJEMPLO_FILE" sin_secretos
  # Lo que había elegido el paso «Modelo» (vacío en una instalación nueva: propone lo que detecta)
  ACELERACION_ANTES="$(leer_valor "$ENV_FILE" PLUSVALIA_ACELERACION)"
  [[ ! -f "$ENV_FILE" ]] || cargar_fichero "$ENV_FILE"
  cargar_anteriores
  # Los nombres de la 0.11 (compose.yml) en COMPOSE_FILE, con los de ahora (docker-compose.yml)
  COMPOSE_FILE="$(sed -E 's#(^|:|/)compose\.yml#\1docker-compose.yml#g' <<< "$COMPOSE_FILE")"
  # Los grupos que abren /dev/kfd y /dev/dri, de este equipo (el paso «Modelo» los vuelve a mirar)
  PLUSVALIA_GID_VIDEO="${PLUSVALIA_GID_VIDEO:-$(getent group video | cut -d: -f3)}"
  PLUSVALIA_GID_RENDER="${PLUSVALIA_GID_RENDER:-$(getent group render | cut -d: -f3)}"
  # La dirección de los enlaces sale del dominio (paso 1); la de antes, para saber si se había cambiado a mano
  URL_ANTES="$(url_derivada)"
  PLUSVALIA_URL_PUBLICA="${PLUSVALIA_URL_PUBLICA:-$URL_ANTES}"
  CLAVE_NUBE_ORIGEN=""; REGENERADAS=""; CERT_ORIGEN=""; CLAVE_ORIGEN=""; LE_CORREO=""; LE_PRUEBAS=""; CERT_NUEVO=""
}

comprobar_dependencias() {
  info "Comprobando dependencias..."
  local cmd falta=0 v
  for cmd in docker make python3 openssl getent stat grep sed; do
    command -v "$cmd" >/dev/null 2>&1 || { error "Falta el comando «$cmd»."; falta=1; }
  done
  if command -v docker >/dev/null 2>&1; then
    v="$(docker compose version --short 2>/dev/null || true)"
    [[ -n "$v" ]] || { error "Falta Docker Compose v2 («docker compose»)."; falta=1; }
    if ! docker info >/dev/null 2>&1; then
      error "No hay acceso a Docker. ¿Has cerrado la sesión tras añadirte al grupo docker?"; falta=1
    else
      v="$(docker version --format '{{.Server.Version}}' 2>/dev/null || true)"
      [[ "${v%%.*}" -ge 28 ]] 2>/dev/null || { error "Docker ${v:-?}: hace falta el 28 o posterior (redes «isolated»)."; falta=1; }
    fi
  fi
  [[ "$falta" -eq 0 ]] || fallo "Instala lo que falta y vuelve a lanzar ./env.sh."
  ok "Dependencias correctas."
}

paso_dominio() {
  titulo "1. Dominio y puertos"
  echo "  El nombre con el que los usuarios abren la aplicación (https://dominio/revision/), como en SensIA; debe"
  echo "  resolver a este equipo (DNS del organismo). El proxy publica HTTPS y HTTP (este solo redirige a HTTPS)."
  local propuesto="$PLUSVALIA_DOMINIO"
  while true; do
    preguntar_obligatorio "Dominio de la aplicación" PLUSVALIA_DOMINIO "$propuesto"
    PLUSVALIA_DOMINIO="${PLUSVALIA_DOMINIO,,}"
    [[ "$PLUSVALIA_DOMINIO" =~ ^[a-z0-9]([a-z0-9.-]*[a-z0-9])?$ ]] && break
    error "Dominio no válido (p. ej. valia.tuorganismo.es)."
  done
  echo "  Los puertos se publican en todas las interfaces; IP:puerto (p. ej. 192.168.1.10:443) lo limita a una."
  preguntar_publicacion "Puerto HTTP publicado" PLUSVALIA_PUERTO_HTTP
  preguntar_publicacion "Puerto HTTPS publicado" PLUSVALIA_PUERTO_HTTPS
  preguntar_puerto "Puerto de las herramientas de este equipo (solo en 127.0.0.1)" PLUSVALIA_PUERTO_LOCAL
  # La dirección de los enlaces, del dominio; salvo que se hubiera cambiado a mano en el .env
  if [[ -z "$PLUSVALIA_URL_PUBLICA" || "$PLUSVALIA_URL_PUBLICA" == "$URL_ANTES" \
        || "$PLUSVALIA_URL_PUBLICA" =~ ^http://(127\.0\.0\.1|localhost)(:|$) ]]; then
    PLUSVALIA_URL_PUBLICA="$(url_derivada)"
  else
    aviso "Dirección de los enlaces cambiada a mano en el .env: se mantiene ($PLUSVALIA_URL_PUBLICA)."
  fi
  info "La aplicación: $PLUSVALIA_URL_PUBLICA/revision/"
}

# ¿Vale el autofirmado de ahora? De la CA interna, para este dominio y con más de 30 días por delante
autofirmado_vigente() {
  [[ -f "$DIR_PUBLICO/certificado.pem" && -f "$DIR_CA/$CA_INTERNA.crt" ]] \
    && openssl verify -CAfile "$DIR_CA/$CA_INTERNA.crt" "$DIR_PUBLICO/certificado.pem" >/dev/null 2>&1 \
    && openssl x509 -noout -checkend 2592000 -in "$DIR_PUBLICO/certificado.pem" >/dev/null 2>&1 \
    && [[ "$(openssl x509 -noout -checkhost "$PLUSVALIA_DOMINIO" -in "$DIR_PUBLICO/certificado.pem")" == *"does match"* ]]
}

paso_certificado() {
  titulo "2. Certificado HTTPS del dominio (en $DIR_PUBLICO)"
  echo "  1) Autofirmado con una CA interna (pruebas o intranet: hay que importar la CA en los equipos)"
  echo "  2) Del organismo (ficheros propios, en PEM)"
  echo "  3) Let's Encrypt (el dominio, en el DNS público, y el puerto 80 accesible desde Internet)"
  # Se propone el de ahora, para no sustituir por error un certificado de verdad
  local opcion defecto=1
  case "$PLUSVALIA_CERTIFICADO" in propio) defecto=2;; letsencrypt) defecto=3;; esac
  while true; do
    preguntar "Elige una opción" opcion "$defecto"
    case "$opcion" in
      1) PLUSVALIA_CERTIFICADO=autofirmado
         if autofirmado_vigente; then ok "Se mantiene el autofirmado de ahora (vale para $PLUSVALIA_DOMINIO)."
         else CERT_NUEVO=1; info "Se generará al guardar, firmado por la CA interna ($DIR_CA/$CA_INTERNA.crt)."; fi
         return 0 ;;
      2) certificado_propio && return 0 ;;
      3) certificado_letsencrypt; return 0 ;;
      *) error "Opción no válida." ;;
    esac
  done
}

certificado_propio() {
  local cert clave defecto_cert="" defecto_clave=""
  if [[ "$PLUSVALIA_CERTIFICADO" == propio ]]; then
    defecto_cert="$DIR_PUBLICO/certificado.pem"; defecto_clave="$DIR_PUBLICO/clave.pem"
  fi
  echo "  En PEM: el certificado con la cadena intermedia detrás y la clave privada sin contraseña."
  preguntar_obligatorio "Certificado" cert "$defecto_cert"
  [[ -f "$cert" ]] || { error "No existe «$cert»."; return 1; }
  preguntar_obligatorio "Clave privada" clave "$defecto_clave"
  [[ -f "$clave" ]] || { error "No existe «$clave»."; return 1; }
  validar_certificado "$cert" "$clave" || return 1
  CERT_ORIGEN="$cert"; CLAVE_ORIGEN="$clave"; PLUSVALIA_CERTIFICADO=propio
  ok "Certificado válido: se copia al guardar."
}

certificado_letsencrypt() {
  [[ "${PLUSVALIA_PUERTO_HTTP##*:}" == 80 ]] \
    || aviso "Let's Encrypt comprueba por el puerto 80: con HTTP en $PLUSVALIA_PUERTO_HTTP, hace falta reenviar el 80 hasta aquí."
  aviso "El dominio debe resolver a este servidor y el puerto 80 debe ser accesible desde Internet."
  aviso "Solo para pedir y renovar el certificado sale un contenedor de certbot a Internet (sin datos)."
  preguntar_obligatorio "Correo de contacto para Let's Encrypt" LE_CORREO "${LE_CORREO:-admin@$PLUSVALIA_DOMINIO}"
  LE_PRUEBAS=""
  if confirmar "¿Entorno de pruebas (staging)? Su certificado no lo aceptan los navegadores" n; then LE_PRUEBAS=1; fi
  PLUSVALIA_CERTIFICADO=letsencrypt
  info "Se pide al guardar."
}

# Tras «¿Guardar?»: la CA y el certificado (o la copia del propio, o Let's Encrypt) y sus permisos
aplicar_certificado() {
  titulo "Certificado"
  mkdir -p "$DIR_CA" "$DIR_PUBLICO"
  chmod 750 "$CERTIFICADOS_DIR" "$DIR_PUBLICO"; chmod 700 "$DIR_CA"
  case "$PLUSVALIA_CERTIFICADO" in
    autofirmado) [[ -z "$CERT_NUEVO" && -f "$DIR_PUBLICO/certificado.pem" ]] || certificado_autofirmado ;;
    propio)
      if [[ "$(realpath "$CERT_ORIGEN")" != "$(realpath -m "$DIR_PUBLICO/certificado.pem")" ]]; then
        cp "$CERT_ORIGEN" "$DIR_PUBLICO/certificado.pem"; cp "$CLAVE_ORIGEN" "$DIR_PUBLICO/clave.pem"
      fi
      ok "Certificado del organismo en $DIR_PUBLICO/." ;;
    letsencrypt)
      [[ -x "$CERTBOT" ]] || fallo "No encuentro $CERTBOT (o no es ejecutable)."
      SALIDA="$DIR_PUBLICO" CERTIFICADOS_DIR="$CERTIFICADOS_DIR" "$CERTBOT" "$PLUSVALIA_DOMINIO" "$LE_CORREO" ${LE_PRUEBAS:+--staging} \
        || fallo "Let's Encrypt no ha emitido el certificado. El .env no se ha modificado."
      ok "Certificado de Let's Encrypt${LE_PRUEBAS:+ (pruebas)} en $DIR_PUBLICO/." ;;
  esac
  # Como en SensIA: el proxy lee la carpeta con el grupo dueño de local/certificados/ (group_add)
  PLUSVALIA_GID_CERTIFICADOS="$(stat -c %g "$CERTIFICADOS_DIR")"
  chgrp -R "$PLUSVALIA_GID_CERTIFICADOS" "$DIR_PUBLICO" 2>/dev/null || aviso "No se pudo cambiar el grupo de $DIR_PUBLICO."
  find "$DIR_PUBLICO" -type f -exec chmod 640 {} +
  find "$DIR_CA" -type f -exec chmod 600 {} +
  ok "Permisos: $DIR_PUBLICO 750 y sus ficheros 640 (grupo $PLUSVALIA_GID_CERTIFICADOS); $DIR_CA solo para ti."
}

# La CA interna (si no existe) y el certificado del dominio firmado por ella, con extensiones explícitas (no dependen
# del openssl.cnf del sistema), como en SensIA
certificado_autofirmado() {
  local cfg csr ext
  if [[ ! -f "$DIR_CA/$CA_INTERNA.key" || ! -f "$DIR_CA/$CA_INTERNA.crt" ]]; then
    info "Generando la CA interna..."
    cfg="$(mktemp)"
    printf '%s\n' '[req]' 'distinguished_name=dn' '[dn]' '[ext]' 'basicConstraints=critical,CA:TRUE,pathlen:0' \
      'keyUsage=critical,keyCertSign,cRLSign' 'subjectKeyIdentifier=hash' > "$cfg"
    ossl genrsa -out "$DIR_CA/$CA_INTERNA.key" 4096
    ossl req -x509 -new -key "$DIR_CA/$CA_INTERNA.key" -sha256 -days 3650 \
      -subj "/O=Plusvalia municipal/CN=Plusvalia municipal CA interna" -config "$cfg" -extensions ext \
      -out "$DIR_CA/$CA_INTERNA.crt"
    rm -f "$cfg"
  else
    ok "Se reutiliza la CA interna ($DIR_CA/$CA_INTERNA.crt)."
  fi
  info "Generando el certificado de $PLUSVALIA_DOMINIO firmado por la CA interna..."
  csr="$(mktemp)"; ext="$(mktemp)"
  ossl genrsa -out "$DIR_PUBLICO/clave.pem" 2048
  ossl req -new -key "$DIR_PUBLICO/clave.pem" -subj "/O=Plusvalia municipal/CN=$PLUSVALIA_DOMINIO" -out "$csr"
  printf '%s\n' "basicConstraints=CA:FALSE" "subjectKeyIdentifier=hash" "authorityKeyIdentifier=keyid,issuer" \
    "keyUsage=critical,digitalSignature,keyEncipherment" "extendedKeyUsage=serverAuth" \
    "subjectAltName=DNS:$PLUSVALIA_DOMINIO" > "$ext"
  ossl x509 -req -in "$csr" -CA "$DIR_CA/$CA_INTERNA.crt" -CAkey "$DIR_CA/$CA_INTERNA.key" -CAcreateserial \
    -days 825 -sha256 -extfile "$ext" -out "$DIR_PUBLICO/certificado.pem"
  rm -f "$csr" "$ext"
  ok "Certificado autofirmado de $PLUSVALIA_DOMINIO (825 días)."
}

paso_claves() {
  titulo "4. Claves (generadas; se consultan en el .env)"
  local clave nombre hay=0
  for clave in "${CLAVES[@]}"; do [[ -z "${!clave}" ]] || hay=1; done
  if [[ "$hay" -eq 1 ]]; then
    echo "  Hay claves de una instalación anterior y se conservan. Si se regeneran, make up las aplica también en"
    echo "  PostgreSQL (hay que parar antes con make stop); la del administrador inicial solo cuenta con la base sin usuarios."
    if confirmar "¿Regenerar las claves?" n; then
      for clave in "${CLAVES[@]}"; do printf -v "$clave" '%s' ""; done
      REGENERADAS=1
    fi
  fi
  for clave in "${CLAVES[@]}"; do
    nombre="${clave#PLUSVALIA_CLAVE_}"; nombre="${nombre,,}"
    [[ -n "${!clave}" ]] || printf -v "$clave" '%s' "$(scripts/clave_nueva.sh "$nombre")"
  done
  ok "Claves listas: PostgreSQL (una por servicio), testigo de servicio, administrador inicial y Grafana."
}

# NVIDIA solo con el NVIDIA Container Toolkit (Docker con el runtime «nvidia»)
hay_nvidia() {
  command -v nvidia-smi >/dev/null 2>&1 && nvidia-smi -L >/dev/null 2>&1 \
    && docker info --format '{{json .Runtimes}}' 2>/dev/null | grep -q nvidia
}

detectar_aceleracion() {
  if hay_nvidia; then echo nvidia
  elif [[ -e "$DISPOSITIVOS/kfd" ]]; then echo rocm
  elif [[ -e "$DISPOSITIVOS/dri" ]]; then echo vulkan
  else echo cpu; fi
}

paso_modelo() {
  titulo "3. Modelo"
  echo "  1) Ollama en este equipo: nada sale del equipo (recomendado)"
  echo "  2) Google Cloud Run: un Ollama que ya existe en Google (se despliega aparte, con cloud-run/)"
  local opcion defecto=1 antes="$ACELERACION_ANTES" modelo_antes detectada propuesta url ruta
  modelo_antes="$(leer_valor "$ENV_FILE" PLUSVALIA_MODELO)"
  [[ "$antes" == cloud-run ]] && defecto=2
  while true; do
    preguntar "Elige una opción" opcion "$defecto"
    [[ "$opcion" =~ ^[12]$ ]] && break
    error "Opción no válida."
  done
  if [[ "$opcion" == 2 ]]; then
    aviso "Con Cloud Run, el texto de las escrituras que se manda al modelo sale a Google, que actúa como encargado"
    aviso "del tratamiento: hay que reflejarlo en el registro de actividades y, en su caso, en la evaluación de impacto."
    if ! confirmar "¿El organismo lo admite y quieres usar Cloud Run?" "$([[ "$antes" == cloud-run ]] && echo s || echo n)"; then
      paso_modelo; return 0
    fi
    while true; do
      preguntar_obligatorio "Dirección del servicio (https://….run.app)" url "$PLUSVALIA_CLOUD_RUN_URL"
      url="${url%/}"
      [[ "$url" =~ ^https://[a-z0-9.-]+\.run\.app$ ]] && break
      error "Es la dirección del servicio de Cloud Run: https://….run.app, sin ruta."
    done
    PLUSVALIA_CLOUD_RUN_URL="$url"
    while true; do
      if [[ -s "$CLAVE_NUBE" ]]; then
        preguntar "Ruta de la clave JSON de la cuenta invocadora [Enter para mantener la de ahora]" ruta ""
        [[ -z "$ruta" ]] && { CLAVE_NUBE_ORIGEN=""; break; }
      else
        preguntar_obligatorio "Ruta de la clave JSON de la cuenta invocadora (con permiso para llamar al servicio)" ruta
      fi
      ruta="${ruta/#\~/$HOME}"
      if [[ -r "$ruta" ]] && python3 -c 'import json, sys; d = json.load(open(sys.argv[1])); sys.exit(d.get("type") != "service_account" or "private_key" not in d)' "$ruta" 2>/dev/null; then
        CLAVE_NUBE_ORIGEN="$ruta"; break
      fi
      error "No es una clave JSON de cuenta de servicio legible."
    done
    PLUSVALIA_ACELERACION="cloud-run"
    propuesta="$MODELO_NUBE"
    [[ "$antes" == cloud-run && -n "$modelo_antes" ]] && propuesta="$modelo_antes"
    preguntar_obligatorio "Modelo (el del servicio de Cloud Run)" PLUSVALIA_MODELO "$propuesta"
    COMPOSE_FILE="docker-compose.yml:backend-llm/cloud-run.yml"
  else
    detectada="$(detectar_aceleracion)"
    echo "  Aceleración: rocm (Radeon con ROCm) · vulkan (gráfica integrada o AMD sin ROCm) ·"
    echo "               nvidia (CUDA, con el NVIDIA Container Toolkit) · cpu (sin gráfica, solo modelos pequeños)"
    info "En este equipo: $detectada."
    propuesta="$detectada"
    [[ " $ACELERACIONES " == *" $antes "* ]] && propuesta="$antes"
    [[ "$propuesta" == nvidia ]] && ! hay_nvidia && propuesta="$detectada"
    while true; do
      preguntar "Aceleración" PLUSVALIA_ACELERACION "$propuesta"
      if [[ " $ACELERACIONES " != *" $PLUSVALIA_ACELERACION "* ]]; then error "Elige rocm, vulkan, nvidia o cpu."; continue; fi
      if [[ "$PLUSVALIA_ACELERACION" == nvidia ]] && ! hay_nvidia; then
        error "Sin nvidia-smi o sin el NVIDIA Container Toolkit en Docker: instálalo o elige otra."; continue
      fi
      break
    done
    case "$PLUSVALIA_ACELERACION" in
      rocm)   [[ -e "$DISPOSITIVOS/kfd" && -e "$DISPOSITIVOS/dri" ]] || aviso "No hay /dev/kfd o /dev/dri: Ollama no arrancará con ROCm." ;;
      vulkan) [[ -e "$DISPOSITIVOS/dri" ]] || aviso "No hay /dev/dri: Ollama no arrancará con Vulkan." ;;
      cpu)    aviso "Sin gráfica, el análisis irá lento: solo con modelos pequeños." ;;
    esac
    PLUSVALIA_GID_VIDEO="$(getent group video | cut -d: -f3)"
    PLUSVALIA_GID_RENDER="$(getent group render | cut -d: -f3)"
    if [[ "$PLUSVALIA_ACELERACION" == "$antes" && -n "$modelo_antes" ]]; then propuesta="$modelo_antes"
    elif [[ "$PLUSVALIA_ACELERACION" == cpu ]]; then propuesta="$MODELO_CPU"
    else propuesta="$MODELO_GRAFICA"; fi
    preguntar_obligatorio "Modelo" PLUSVALIA_MODELO "$propuesta"
    PLUSVALIA_CLOUD_RUN_URL=""; CLAVE_NUBE_ORIGEN=""
    COMPOSE_FILE="docker-compose.yml:backend-llm/local/$PLUSVALIA_ACELERACION.yml"
  fi
  if [[ "$PLUSVALIA_MODELO" != "$MODELO_GRAFICA" ]]; then
    aviso "La línea base del banco de extracción es la de $MODELO_GRAFICA: con $PLUSVALIA_MODELO hay que medirlo"
    aviso "(make evals-extraction LLM=ollama MODELOS=$PLUSVALIA_MODELO)."
  fi
}

# El .env va entre comillas simples: un valor con una no se puede escribir (I-39). Antes de «¿Guardar?», para no
# tocar nada; dice cuál, nunca su valor (puede ser una clave de un .env o de local/secretos/ anteriores)
sin_comillas() {
  local clave
  for clave in "${VARIABLES_ENV[@]}"; do
    [[ "${!clave}" != *"'"* ]] \
      || fallo "$clave lleva una comilla simple ('): quítala del .env y vuelve a lanzar ./env.sh. No se ha cambiado nada."
  done
}

seccion_env() {  # seccion_env "título" VARIABLE…
  local clave
  printf '\n# --- %s ---\n' "$1"; shift
  for clave in "$@"; do printf "%s='%s'\n" "$clave" "${!clave}"; done
}

escribir_env() {
  titulo "Guardando"
  local tmp clave copia otras
  tmp="$(mktemp "$(dirname "$ENV_FILE")/.env.XXXXXX")"
  {
    echo "# Generado por ./env.sh el $(date '+%Y-%m-%d %H:%M') desde .env.example. Entre comillas simples, para que"
    echo "# Docker Compose no interprete caracteres como \$. Lleva las claves: solo para el administrador (600)."
    seccion_env "Dominio y certificado" "${SECCION_ACCESO[@]}"
    seccion_env "Administrador inicial" "${SECCION_ADMIN[@]}"
    seccion_env "Modelo" "${SECCION_MODELO[@]}"
    seccion_env "Análisis y registros" "${SECCION_ANALISIS[@]}"
    seccion_env "Revisión, sesiones y subidas" "${SECCION_REVISION[@]}"
    seccion_env "Correo saliente" "${SECCION_CORREO[@]}"
    seccion_env "Perfiles y observabilidad" "${SECCION_PERFILES[@]}"
    seccion_env "Copias de seguridad (make backup)" "${SECCION_COPIAS[@]}"
    seccion_env "Claves (generadas; cada servicio recibe solo las suyas)" "${CLAVES[@]}"
    # Las que no son del asistente (añadidas a mano), tal cual
    if [[ -f "$ENV_FILE" ]]; then
      otras="$(grep -E '^[A-Za-z_][A-Za-z0-9_]*=' "$ENV_FILE" \
        | grep -v -E "^($(IFS='|'; echo "${VARIABLES_ENV[*]} ${OBSOLETAS[*]}" | tr ' ' '|'))=" || true)"
      [[ -z "$otras" ]] || printf '\n# --- Otras (añadidas a mano; ./env.sh las conserva) ---\n%s\n' "$otras"
    fi
  } > "$tmp"
  for clave in "${VARIABLES_ENV[@]}"; do
    grep -q "^${clave}=" "$tmp" || { rm -f "$tmp"; fallo "Falta $clave en el .env (error del asistente)."; }
  done
  for clave in "${OBSOLETAS[@]}"; do
    ! grep -q "^${clave}=" "$ENV_FILE" 2>/dev/null || info "$clave ya no se usa: no pasa al nuevo .env."
  done
  if [[ -f "$ENV_FILE" ]]; then
    copia="$ENV_FILE.bak.$(date +%Y%m%d-%H%M%S)"
    cp -p "$ENV_FILE" "$copia" && chmod 600 "$copia"
    info "Copia del .env anterior: $copia"
  fi
  chmod 600 "$tmp"
  mv "$tmp" "$ENV_FILE"
  ok "$ENV_FILE escrito."
  if [[ -n "${CLAVE_NUBE_ORIGEN:-}" ]]; then
    mkdir -p "$SECRETOS_DIR" && chmod 700 "$SECRETOS_DIR"
    rm -f "$CLAVE_NUBE"
    install -m 444 "$CLAVE_NUBE_ORIGEN" "$CLAVE_NUBE"
    ok "Clave de la cuenta invocadora de Cloud Run en $CLAVE_NUBE (bórrala de $CLAVE_NUBE_ORIGEN)"
  fi
}

verificar_compose() {
  titulo "Comprobando docker-compose.yml con el nuevo .env"
  local salida
  if ! salida="$(docker compose --env-file "$ENV_FILE" config --quiet 2>&1)"; then
    error "docker compose no acepta la configuración:"; echo "$salida" >&2; exit 1
  fi
  ok "Docker Compose acepta la configuración."
}

resumen() {
  titulo "Resumen"
  if [[ "${1-}" == todo ]]; then
    echo "  Aplicación:      $PLUSVALIA_URL_PUBLICA/revision/ (HTTP $PLUSVALIA_PUERTO_HTTP, HTTPS $PLUSVALIA_PUERTO_HTTPS)"
    case "$PLUSVALIA_CERTIFICADO" in
      autofirmado) echo "  Certificado:     autofirmado con la CA interna" ;;
      propio)      echo "  Certificado:     del organismo ($CERT_ORIGEN)" ;;
      letsencrypt) echo "  Certificado:     Let's Encrypt${LE_PRUEBAS:+ (pruebas)}, contacto $LE_CORREO" ;;
    esac
    echo "  Herramientas:    http://127.0.0.1:$PLUSVALIA_PUERTO_LOCAL (solo en este equipo)"
    echo "  Administrador:   $PLUSVALIA_ADMIN_USUARIO, se da de alta al arrancar con la base sin usuarios; su contraseña, en el .env"
    if [[ "$PLUSVALIA_ACELERACION" == cloud-run ]]; then
      echo "  Modelo:          $PLUSVALIA_MODELO en Google Cloud Run ($PLUSVALIA_CLOUD_RUN_URL): el texto sale a Google"
    else
      echo "  Modelo:          $PLUSVALIA_MODELO en este equipo (Ollama con $PLUSVALIA_ACELERACION)"
    fi
    echo "  Claves:          $([[ -n "$REGENERADAS" ]] && echo "nuevas" || echo "las de ahora y las que faltaban, generadas")"
    echo "  Cuatro ojos:     $([[ "$PLUSVALIA_CUATRO_OJOS" == 1 ]] && echo "sí (quien revisa no aprueba)" || echo "no")"
  fi
  if [[ "$PLUSVALIA_CORREO_MODO" == ninguno ]]; then
    echo "  Correo:          no (el administrador copia el mensaje y lo envía él)"
  else
    echo "  Correo:          $PLUSVALIA_CORREO_MODO · $PLUSVALIA_CORREO_SERVIDOR:$PLUSVALIA_CORREO_PUERTO ($PLUSVALIA_CORREO_TLS)"
    echo "  Remitente:       $PLUSVALIA_CORREO_NOMBRE <$PLUSVALIA_CORREO_REMITENTE>"
  fi
  echo "  Enlaces:         $PLUSVALIA_URL_PUBLICA/revision/enlace#…"
  if con_perfil obs; then
    echo "  Observabilidad:  sí · Grafana en http://127.0.0.1:$PLUSVALIA_PUERTO_GRAFANA (usuario admin)"
  else
    echo "  Observabilidad:  no"
  fi
}

aviso_final() {
  echo
  echo -e "${AMARILLO}=================================================================${NC}"
  echo -e "${AMARILLO} Las contraseñas generadas no se muestran por pantalla. Consúltalas en $ENV_FILE:${NC}"
  echo -e "   PLUSVALIA_CLAVE_ADMIN_INICIAL   la de «$PLUSVALIA_ADMIN_USUARIO» (se cambia al entrar por primera vez)"
  con_perfil obs && echo -e "   PLUSVALIA_CLAVE_GRAFANA_ADMIN   la del usuario admin de Grafana"
  if [[ "$PLUSVALIA_CERTIFICADO" == autofirmado ]]; then
    echo
    echo -e " Importa $DIR_CA/$CA_INTERNA.crt como CA de confianza en los equipos que usen la aplicación."
  fi
  if [[ "$PLUSVALIA_CERTIFICADO" == letsencrypt ]]; then
    echo -e " Let's Encrypt caduca a los 90 días: make cert-renew lo renueva si toca (prográmalo)."
  fi
  if [[ "$PLUSVALIA_ACELERACION" == cloud-run ]]; then
    echo
    echo -e "${AMARILLO} Modelo en Google Cloud Run: anota a Google como encargado del tratamiento.${NC}"
  fi
  echo
  if [[ -n "$REGENERADAS" ]]; then
    echo -e "${VERDE} Siguiente paso: make stop y make up (aplica las claves nuevas)${NC}"
  else
    echo -e "${VERDE} Siguiente paso: make up${NC}"
  fi
  echo -e "${AMARILLO}=================================================================${NC}"
}

main() {
  local que="${1:-todo}"
  [[ "$que" =~ ^(todo|correo|obs)$ ]] || { error "Uso: ./env.sh [correo|obs]"; exit 2; }
  if [[ "$que" == todo ]]; then
    echo -e "${CIAN}=================================================================${NC}"
    echo -e "${CIAN} PLUSVALÍA MUNICIPAL · ASISTENTE DE INSTALACIÓN${NC}"
    echo -e "${CIAN}=================================================================${NC}"
    echo "Enter acepta lo que va entre corchetes. Solo el proxy escucha (HTTPS); por defecto, nada sale del equipo."
    comprobar_dependencias
  else
    echo -e "${CIAN}Plusvalía municipal · configuración${NC}"
  fi
  cargar
  if [[ -f "$ENV_FILE" ]]; then info "Punto de partida: el $ENV_FILE de ahora (y .env.example para lo que falte)."
  else info "Valores por defecto tomados de .env.example."; fi
  if [[ "$que" == todo ]]; then
    paso_dominio
    paso_certificado
    paso_modelo
    paso_claves
  else
    # correo y obs no tocan las claves, pero el .env se escribe entero: las que falten, generadas
    local clave nombre
    for clave in "${CLAVES[@]}"; do
      nombre="${clave#PLUSVALIA_CLAVE_}"; nombre="${nombre,,}"
      [[ -n "${!clave}" ]] || printf -v "$clave" '%s' "$(scripts/clave_nueva.sh "$nombre")"
    done
  fi
  if [[ "$que" != obs ]]; then
    echo "El correo solo lleva el enlace para elegir la contraseña: nunca contraseñas ni datos de expedientes."
    paso_correo
    if [[ "$PLUSVALIA_CORREO_MODO" == ninguno ]]; then perfil correo no; else perfil correo si; fi
  fi
  [[ "$que" == correo ]] || paso_obs
  # Al final, antes de guardar: cada instalación completa lo decide
  [[ "$que" != todo ]] || paso_cuatro_ojos
  resumen "$que"
  sin_comillas
  confirmar "¿Guardar?" s || { aviso "No se ha cambiado nada."; exit 0; }
  [[ "$que" != todo ]] || aplicar_certificado
  escribir_env
  verificar_compose
  if [[ "$que" == todo ]]; then
    aviso_final
  else
    con_perfil obs && echo "La contraseña de Grafana (usuario admin): PLUSVALIA_CLAVE_GRAFANA_ADMIN en $ENV_FILE."
    echo -e "${VERDE}Siguiente paso: make up (arranca o para los servicios del correo y de la observabilidad).${NC}"
  fi
}

main "$@"
