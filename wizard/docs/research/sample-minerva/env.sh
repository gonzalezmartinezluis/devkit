#!/usr/bin/env bash
# Asistente de instalación: genera la PKI en ../pki y el .env. Se puede repetir sin regenerar secretos.
# Uso: ./env.sh (pruebas: PKI_DIR=… ENV_FILE=… ./env.sh)

# Variables leídas y escritas por nombre (${!clave}, printf -v)
# shellcheck disable=SC2034
set -Eeuo pipefail
umask 027                         # ficheros 640 y directorios 750 desde su creación

cd "$(dirname "$0")"
REPO_DIR="$(pwd)"

PKI_DIR="${PKI_DIR:-$(cd .. && pwd)/pki}"
DIR_CA="$PKI_DIR/ca"              # clave de la CA interna (700). No se monta en ningún contenedor
DIR_PUBLICO="$PKI_DIR/publico"    # certificado del dominio → proxy
ENV_FILE="${ENV_FILE:-$REPO_DIR/.env}"
EJEMPLO_FILE="$REPO_DIR/.env.example"
CA_INTERNA="ca_interna"

MODO_SSL=""; CORREO_TEXTO=""

VERDE='\033[0;32m'; ROJO='\033[0;31m'; AMARILLO='\033[1;33m'; CIAN='\033[0;36m'; NC='\033[0m'
titulo() { echo -e "\n${CIAN}--- $* ---${NC}"; }
info()   { echo -e "${CIAN}[*] $*${NC}"; }
ok()     { echo -e "${VERDE}✅ $*${NC}"; }
aviso()  { echo -e "${AMARILLO}⚠️  $*${NC}"; }
error()  { echo -e "${ROJO}[!] $*${NC}" >&2; }
fallo()  { error "$*"; exit 1; }

trap 'error "Error inesperado en la línea $LINENO. El .env no se ha modificado."' ERR
trap 'echo; error "Cancelado por el usuario. El .env no se ha modificado."; exit 1' INT

# Copias del .env anterior que se conservan (llevan secretos)
COPIAS_ENV=3

# Una variable nueva del compose va aquí, en escribir_env y en .env.example.
VARIABLES_ENV=(
  DOMAIN_NAME CERT_FILE KEY_FILE PORT_PROXY_HTTP PORT_PROXY_HTTPS PROXY_DELANTE PROXY_ESCUCHA_HTTP PROXY_ESCUCHA_HTTPS
  PKI_DIR CERTS_GID
  APP_KEY APP_URL LOG_LEVEL ZONA_HORARIA CONSERVACION_DIAS CONSERVACION_ACCESOS_DIAS
  DB_DATABASE DB_USERNAME DB_PASSWORD
  REVERB_APP_ID REVERB_APP_KEY REVERB_APP_SECRET
  ADMIN_NAME ADMIN_EMAIL ADMIN_PASSWORD
  WIDGET_FRAME_ANCESTORS CORS_ALLOWED_ORIGINS
  MAIL_MAILER MAIL_SCHEME MAIL_HOST MAIL_PORT MAIL_USERNAME MAIL_PASSWORD MAIL_FROM_ADDRESS MAIL_FROM_NAME
  MAIL_OAUTH_GRANT MAIL_OAUTH_TOKEN_URL MAIL_OAUTH_CLIENT_ID MAIL_OAUTH_CLIENT_SECRET MAIL_OAUTH_REFRESH_TOKEN MAIL_OAUTH_SCOPE
  DOBLE_FACTOR
  LLM_ACTIVO OLLAMA_URL OLLAMA_AUTH GCP_KEY_FILE LLM_MODEL LLM_CONTEXT_TOKENS LLM_REASONING_EFFORT LLM_CONCURRENT_TOTAL EMBEDDINGS_MODEL LLM_API_TOKEN LLM_SUBRED
  OLLAMA_GPU OLLAMA_IGPU VIDEO_GID RENDER_GID
  GENERADOR_ACTIVO GENERADOR_TOKEN GENERADOR_REDES_INTERNAS GENERADOR_IGNORAR_ROBOTS GENERADOR_RETENCION_DIAS
  COMPOSE_PROFILES COMPOSE_FILE GRAFANA_PASSWORD DOCKER_GID
)

# Ya no se usan: se quitan del .env al reconfigurar (no pasan a «otras variables»)
RETIRADAS_ENV=(OLLAMA_VERSION)

# Nunca se toman de .env.example: los calcula el asistente
VARIABLES_NO_EJEMPLO=(
  PKI_DIR CERTS_GID APP_KEY DB_PASSWORD REVERB_APP_ID REVERB_APP_KEY REVERB_APP_SECRET
  ADMIN_PASSWORD MAIL_PASSWORD MAIL_OAUTH_CLIENT_SECRET MAIL_OAUTH_REFRESH_TOKEN LLM_API_TOKEN GCP_KEY_FILE GRAFANA_PASSWORD
  GENERADOR_TOKEN
)

limpiar_oauth() {
  MAIL_OAUTH_GRANT=""; MAIL_OAUTH_TOKEN_URL=""; MAIL_OAUTH_CLIENT_ID=""
  MAIL_OAUTH_CLIENT_SECRET=""; MAIL_OAUTH_REFRESH_TOKEN=""; MAIL_OAUTH_SCOPE=""
}

valores_por_defecto() {
  DOMAIN_NAME="chatbot.tuorganismo.es"
  CERT_FILE=""; KEY_FILE=""
  PORT_PROXY_HTTP="80"; PORT_PROXY_HTTPS="443"
  PROXY_DELANTE="no"; PROXY_ESCUCHA_HTTP=""; PROXY_ESCUCHA_HTTPS=""
  CERTS_GID=""
  APP_KEY=""; APP_URL=""; LOG_LEVEL="info"; ZONA_HORARIA="Europe/Madrid"; CONSERVACION_DIAS=""; CONSERVACION_ACCESOS_DIAS=""
  DB_DATABASE="chatbot"; DB_USERNAME="chatbot"; DB_PASSWORD=""
  REVERB_APP_ID=""; REVERB_APP_KEY=""; REVERB_APP_SECRET=""
  ADMIN_NAME="Administrador"; ADMIN_EMAIL=""; ADMIN_PASSWORD=""
  WIDGET_FRAME_ANCESTORS=""; CORS_ALLOWED_ORIGINS=""
  MAIL_MAILER="log"; MAIL_SCHEME=""; MAIL_HOST=""; MAIL_PORT=""
  MAIL_USERNAME=""; MAIL_PASSWORD=""; MAIL_FROM_ADDRESS=""; MAIL_FROM_NAME="Chatbot"
  limpiar_oauth
  DOBLE_FACTOR="true"
  LLM_ACTIVO="true"; OLLAMA_URL="http://host.docker.internal:11434"; LLM_MODEL="gemma4:12b"; LLM_CONTEXT_TOKENS="16384"; LLM_REASONING_EFFORT="none"; LLM_CONCURRENT_TOTAL="4"
  EMBEDDINGS_MODEL="qwen3-embedding:0.6b"; LLM_API_TOKEN=""
  # Sin pregunta: el valor por defecto del compose, para que quede a la vista en el .env
  LLM_SUBRED="172.31.250.0/24"
  OLLAMA_AUTH="ninguna"; GCP_KEY_FILE=""
  OLLAMA_GPU=""; OLLAMA_IGPU="0"; VIDEO_GID=""; RENDER_GID=""
  GENERADOR_ACTIVO="true"; GENERADOR_RETENCION_DIAS="7"
  COMPOSE_PROFILES="llm,generador,obs"; COMPOSE_FILE="docker-compose.yml"; GRAFANA_PASSWORD=""; DOCKER_GID=""
}

leer_valor() {
  local fichero="$1" clave="$2" linea
  linea=$(grep -E "^${clave}=" "$fichero" | tail -n 1) || return 0
  linea="${linea#*=}"
  if [[ "$linea" == \'*\' || "$linea" == \"*\" ]]; then
    linea="${linea:1:${#linea}-2}"
  fi
  printf '%s' "$linea"
}

# Del .env de la instalación se toma también lo vacío (p. ej. EMBEDDINGS_MODEL= sin modelo): solo una clave ausente
# conserva el valor por defecto. De .env.example (modo sin_secretos), un vacío no pisa los valores por defecto.
cargar_fichero() {
  local fichero="$1" modo="${2-}" clave valor
  for clave in "${VARIABLES_ENV[@]}"; do
    if [[ "$modo" == "sin_secretos" && " ${VARIABLES_NO_EJEMPLO[*]} " == *" $clave "* ]]; then
      continue
    fi
    valor=$(leer_valor "$fichero" "$clave")
    if [[ -n "$valor" ]] || { [[ "$modo" != "sin_secretos" ]] && grep -qE "^${clave}=" "$fichero"; }; then
      printf -v "$clave" '%s' "$valor"
    fi
  done
}

preguntar() {
  local mensaje="$1" destino="$2" defecto="${3-}" respuesta
  while true; do
    if [[ -n "$defecto" ]]; then
      read -r -p "🔹 $mensaje [$defecto]: " respuesta
      respuesta="${respuesta:-$defecto}"
    else
      read -r -p "🔹 $mensaje: " respuesta
    fi
    if [[ "$respuesta" == *"'"* ]]; then
      error "No se admiten comillas simples."
      continue
    fi
    printf -v "$destino" '%s' "$respuesta"
    return 0
  done
}

preguntar_obligatorio() {
  local mensaje="$1" destino="$2" defecto="${3-}"
  while true; do
    preguntar "$mensaje" "$destino" "$defecto"
    [[ -n "${!destino}" ]] && return 0
    error "Este dato es obligatorio."
  done
}

preguntar_puerto() {
  local mensaje="$1" destino="$2"
  while true; do
    preguntar_obligatorio "$mensaje" "$destino" "${!destino}"
    if [[ "${!destino}" =~ ^[0-9]+$ ]] && (( ${!destino} >= 1 && ${!destino} <= 65535 )); then
      return 0
    fi
    error "Puerto no válido."
  done
}

preguntar_secreto() {
  local mensaje="$1" destino="$2" respuesta
  local actual="${!destino-}"
  while true; do
    if [[ -n "$actual" ]]; then
      read -r -s -p "🔹 $mensaje [Enter para mantener el actual]: " respuesta
    else
      read -r -s -p "🔹 $mensaje: " respuesta
    fi
    echo
    respuesta="${respuesta:-$actual}"
    if [[ -z "$respuesta" ]]; then error "Este dato es obligatorio."; continue; fi
    if [[ "$respuesta" == *"'"* ]]; then error "No se admiten comillas simples."; continue; fi
    printf -v "$destino" '%s' "$respuesta"
    return 0
  done
}

preguntar_fichero() {
  local mensaje="$1" destino="$2" defecto="${3-}"
  while true; do
    preguntar "$mensaje" "$destino" "$defecto"
    [[ -f "${!destino}" ]] && return 0
    error "No existe el fichero '${!destino}'."
  done
}

confirmar() {
  local mensaje="$1" defecto="${2:-n}" respuesta opciones="s/N"
  [[ "$defecto" == "s" ]] && opciones="S/n"
  read -r -p "🔹 $mensaje ($opciones): " respuesta
  respuesta="${respuesta:-$defecto}"
  [[ "$respuesta" =~ ^[sS]$ ]]
}

generar_hex()      { openssl rand -hex "$1"; }
generar_password() { openssl rand -base64 24 | tr -d '/+=\n'; }

ossl() {
  local salida
  if ! salida=$(openssl "$@" 2>&1); then
    error "openssl $1 ha fallado:"
    echo "$salida" >&2
    exit 1
  fi
}

copiar_si_distinto() {
  if [[ "$(realpath "$1")" != "$(realpath -m "$2")" ]]; then
    cp "$1" "$2"
  fi
}

validar_certificado() {
  local cert="$1" key="$2" pub_cert pub_key comprobacion
  openssl x509 -noout -in "$cert" 2>/dev/null || fallo "'$cert' no es un certificado PEM válido."
  pub_cert=$(openssl x509 -noout -pubkey -in "$cert" | openssl sha256)
  pub_key=$(openssl pkey -pubout -in "$key" 2>/dev/null | openssl sha256) \
    || fallo "No se puede leer la clave '$key' (¿está protegida con contraseña?)."
  [[ "$pub_cert" == "$pub_key" ]] || fallo "La clave privada no corresponde al certificado."
  if ! openssl x509 -noout -checkend 2592000 -in "$cert" >/dev/null; then
    aviso "El certificado caduca en menos de 30 días o ya ha caducado."
  fi
  comprobacion=$(openssl x509 -noout -checkhost "$DOMAIN_NAME" -in "$cert")
  if [[ "$comprobacion" != *"does match"* ]]; then
    aviso "El certificado no incluye ${DOMAIN_NAME} entre sus nombres."
  fi
  if [[ $(grep -c "BEGIN CERTIFICATE" "$cert") -lt 2 ]]; then
    aviso "El fichero solo contiene un certificado. Si lo emite una CA intermedia, añade los intermedios al final."
  fi
}

comprobar_dependencias() {
  info "Comprobando dependencias..."
  local cmd falta=0
  for cmd in openssl docker grep sed cut tr stat realpath mktemp; do
    if ! command -v "$cmd" >/dev/null 2>&1; then
      error "Falta el comando '$cmd'."
      falta=1
    fi
  done
  if ! docker compose version >/dev/null 2>&1; then
    error "Falta Docker Compose v2 ('docker compose')."
    falta=1
  fi
  if ! docker info >/dev/null 2>&1; then
    error "No hay acceso a Docker. ¿Has cerrado sesión tras añadirte al grupo docker?"
    falta=1
  fi
  [[ "$falta" -eq 0 ]] || fallo "Instala lo que falta y vuelve a ejecutar el asistente."
  ok "Dependencias correctas."
}

paso_dominio() {
  titulo "1. Dominio y puertos"
  while true; do
    preguntar_obligatorio "Dominio de la aplicación" DOMAIN_NAME "$DOMAIN_NAME"
    [[ "$DOMAIN_NAME" =~ ^[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?$ ]] && break
    error "Dominio no válido."
  done
  preguntar_puerto "Puerto HTTP público (el que usa el navegador)" PORT_PROXY_HTTP
  preguntar_puerto "Puerto HTTPS público (el que usa el navegador)" PORT_PROXY_HTTPS
  local delante=n
  [[ "$PROXY_DELANTE" != "si" ]] || delante=s
  if confirmar "¿Hay otro proxy en este servidor que ocupa los puertos 80 y 443 y reparte por dominio?" "$delante"; then
    PROXY_DELANTE="si"
    while true; do
      preguntar_obligatorio "Dirección interna para HTTP (a la que ese proxy envía este dominio)" PROXY_ESCUCHA_HTTP "${PROXY_ESCUCHA_HTTP:-127.0.0.1:11080}"
      preguntar_obligatorio "Dirección interna para HTTPS (con protocolo PROXY)" PROXY_ESCUCHA_HTTPS "${PROXY_ESCUCHA_HTTPS:-127.0.0.1:11443}"
      [[ "$PROXY_ESCUCHA_HTTP" =~ ^127\.0\.0\.1:[0-9]{1,5}$ && "$PROXY_ESCUCHA_HTTPS" =~ ^127\.0\.0\.1:[0-9]{1,5}$ ]] && break
      error "Deben ser 127.0.0.1:<puerto>: así solo llega el proxy del servidor."
    done
  else
    PROXY_DELANTE="no"; PROXY_ESCUCHA_HTTP=""; PROXY_ESCUCHA_HTTPS=""
  fi
  while true; do
    preguntar "Zona horaria del organismo (Europe/Madrid; en Canarias, Atlantic/Canary)" ZONA_HORARIA "$ZONA_HORARIA"
    if [[ "$ZONA_HORARIA" =~ ^[A-Za-z_]+(/[A-Za-z0-9_+-]+)+$ ]] \
       && { [[ ! -d /usr/share/zoneinfo ]] || [[ -f "/usr/share/zoneinfo/$ZONA_HORARIA" ]]; }; then
      break
    fi
    error "Zona horaria no válida."
  done
  while true; do
    preguntar "Días de conservación de las conversaciones (vacío: sin plazo; lo fija el organismo con su DPD)" CONSERVACION_DIAS "$CONSERVACION_DIAS"
    [[ -z "$CONSERVACION_DIAS" || "$CONSERVACION_DIAS" =~ ^[1-9][0-9]{0,4}$ ]] && break
    error "Debe ser un número de días (1 a 99999) o vacío."
  done
  while true; do
    preguntar "Días de conservación del historial de accesos al panel (vacío: sin plazo; lo fija el organismo con su DPD)" \
      CONSERVACION_ACCESOS_DIAS "$CONSERVACION_ACCESOS_DIAS"
    [[ -z "$CONSERVACION_ACCESOS_DIAS" || "$CONSERVACION_ACCESOS_DIAS" =~ ^[1-9][0-9]{0,4}$ ]] && break
    error "Debe ser un número de días (1 a 99999) o vacío."
  done
  if [[ "$PORT_PROXY_HTTPS" == "443" ]]; then
    APP_URL="https://${DOMAIN_NAME}"
  else
    APP_URL="https://${DOMAIN_NAME}:${PORT_PROXY_HTTPS}"
  fi
}

preparar_directorios() {
  mkdir -p "$DIR_PUBLICO" "$DIR_CA"
  chmod 750 "$PKI_DIR" "$DIR_PUBLICO"
  chmod 700 "$DIR_CA"
  # Grupo CERTS_GID, nunca el de root
  [[ "$(stat -c %g "$PKI_DIR")" != 0 ]] \
    || fallo "$PKI_DIR es del grupo root y ese grupo se daría a los contenedores. Usa un grupo propio (manual técnico, 4.2): sudo chgrp -R minerva-admins '$PKI_DIR' y repite."
}

# Sin depender del openssl.cnf del sistema
paso_ca() {
  titulo "2. Autoridad de certificación interna (en $DIR_CA; no se monta en ningún contenedor)"
  if [[ -f "$DIR_CA/$CA_INTERNA.key" && -f "$DIR_CA/$CA_INTERNA.crt" ]]; then
    ok "Se reutiliza la CA interna."
    return 0
  fi
  info "Generando la CA interna..."
  local cfg
  cfg=$(mktemp)
  printf '%s\n' '[req]' 'distinguished_name=dn' '[dn]' '[ext]' \
    'basicConstraints=critical,CA:TRUE,pathlen:0' \
    'keyUsage=critical,keyCertSign,cRLSign' \
    'subjectKeyIdentifier=hash' > "$cfg"
  ossl genrsa -out "$DIR_CA/$CA_INTERNA.key" 4096
  ossl req -x509 -new -key "$DIR_CA/$CA_INTERNA.key" -sha256 -days 3650 \
    -subj "/O=MinervaChatBot/CN=MinervaChatBot CA interna" -config "$cfg" -extensions ext -out "$DIR_CA/$CA_INTERNA.crt"
  rm -f "$cfg"
}

ssl_autofirmado() {
  info "Generando certificado para ${DOMAIN_NAME} firmado por la CA interna..."
  local destino="$DIR_PUBLICO/$DOMAIN_NAME" csr ext
  csr=$(mktemp); ext=$(mktemp)
  ossl genrsa -out "$destino.key" 2048
  ossl req -new -key "$destino.key" -subj "/O=MinervaChatBot/CN=${DOMAIN_NAME}" -out "$csr"
  printf '%s\n' "basicConstraints=CA:FALSE" "subjectKeyIdentifier=hash" "authorityKeyIdentifier=keyid,issuer" \
    "keyUsage=critical,digitalSignature,keyEncipherment" "extendedKeyUsage=serverAuth" \
    "subjectAltName=DNS:${DOMAIN_NAME}" > "$ext"
  ossl x509 -req -in "$csr" -CA "$DIR_CA/$CA_INTERNA.crt" -CAkey "$DIR_CA/$CA_INTERNA.key" -CAcreateserial \
    -days 825 -sha256 -extfile "$ext" -out "$destino.crt"
  rm -f "$csr" "$ext"
  CERT_FILE="${DOMAIN_NAME}.crt"
  KEY_FILE="${DOMAIN_NAME}.key"
  MODO_SSL="Autofirmado (CA interna)"
  ok "Certificado generado."
}

ssl_organismo() {
  local origen_cert origen_key
  echo "Indica la ruta de los ficheros en formato PEM. El certificado debe incluir la cadena intermedia."
  preguntar_fichero "Certificado" origen_cert "$DIR_PUBLICO/${DOMAIN_NAME}.crt"
  preguntar_fichero "Clave privada (sin contraseña)" origen_key "$DIR_PUBLICO/${DOMAIN_NAME}.key"
  validar_certificado "$origen_cert" "$origen_key"
  CERT_FILE="$(basename "$origen_cert")"
  KEY_FILE="$(basename "$origen_key")"
  # fullchain.pem identifica la instalación con Let's Encrypt (certbot.sh renovar)
  if [[ "$CERT_FILE" == "fullchain.pem" || "$KEY_FILE" == "privkey.pem" ]]; then
    CERT_FILE="${DOMAIN_NAME}.crt"; KEY_FILE="${DOMAIN_NAME}.key"
  fi
  copiar_si_distinto "$origen_cert" "$DIR_PUBLICO/$CERT_FILE"
  copiar_si_distinto "$origen_key" "$DIR_PUBLICO/$KEY_FILE"
  MODO_SSL="Certificado del organismo"
  ok "Certificado del organismo configurado."
}

ssl_letsencrypt() {
  [[ -x "$REPO_DIR/certbot.sh" ]] || fallo "No se encuentra certbot.sh (o no es ejecutable) en el repositorio."
  [[ "$PORT_PROXY_HTTP" == "80" ]] || aviso "Let's Encrypt valida por el puerto 80; con HTTP en $PORT_PROXY_HTTP hace falta una redirección externa."
  [[ "$PROXY_DELANTE" != "si" ]] \
    || aviso "El proxy del servidor debe estar en marcha y enviar http://$DOMAIN_NAME/ a $PROXY_ESCUCHA_HTTP."
  aviso "El dominio debe resolver a este servidor y el puerto 80 debe ser accesible desde internet."
  local le_email staging=""
  preguntar_obligatorio "Correo de contacto para Let's Encrypt" le_email "admin@${DOMAIN_NAME}"
  if confirmar "¿Usar el entorno de pruebas (staging)? Emite un certificado que los navegadores no aceptan" n; then
    staging="--staging"
  fi
  info "Solicitando certificado a Let's Encrypt..."
  # shellcheck disable=SC2086
  SALIDA="$DIR_PUBLICO" PKI_DIR="$PKI_DIR" PUERTO_HTTP="${PROXY_ESCUCHA_HTTP:-$PORT_PROXY_HTTP}" \
    "$REPO_DIR/certbot.sh" "$DOMAIN_NAME" "$le_email" $staging
  CERT_FILE="fullchain.pem"
  KEY_FILE="privkey.pem"
  MODO_SSL="Let's Encrypt${staging:+ (staging)}"
  ok "Certificado de Let's Encrypt obtenido."
}

paso_ssl() {
  titulo "3. Certificado HTTPS del dominio"
  echo "  1) Autofirmado con la CA interna (pruebas o intranet; hay que importar ca_interna.crt en los equipos)"
  echo "  2) Certificado del organismo (ficheros propios)"
  echo "  3) Let's Encrypt (requiere DNS público y puerto 80 accesible desde internet)"
  local opcion defecto="1"
  # Para no sustituir por error un certificado real
  if [[ "$CERT_FILE" == "fullchain.pem" ]]; then
    defecto="3"
  elif [[ -n "$CERT_FILE" && -f "$DIR_PUBLICO/$CERT_FILE" ]] \
       && ! openssl verify -no_check_time -CAfile "$DIR_CA/$CA_INTERNA.crt" "$DIR_PUBLICO/$CERT_FILE" >/dev/null 2>&1; then
    defecto="2"
  fi
  while true; do
    preguntar "Elige una opción" opcion "$defecto"
    case "$opcion" in
      1) ssl_autofirmado; return 0 ;;
      2) ssl_organismo;   return 0 ;;
      3) ssl_letsencrypt; return 0 ;;
      *) error "Opción no válida." ;;
    esac
  done
}

paso_secretos() {
  titulo "4. Administrador inicial y secretos"
  preguntar_obligatorio "Correo del administrador inicial" ADMIN_EMAIL "${ADMIN_EMAIL:-admin@${DOMAIN_NAME#www.}}"
  preguntar_obligatorio "Nombre del administrador inicial" ADMIN_NAME "$ADMIN_NAME"

  # Con APP_KEY ya hay una instalación: ADMIN_PASSWORD no se vuelve a generar.
  local instalada=0
  [[ -n "$APP_KEY" ]] && instalada=1
  if [[ -n "$APP_KEY" || -n "$REVERB_APP_SECRET" ]]; then
    aviso "Hay secretos de una instalación anterior. Si se regeneran, se cierran todas las sesiones y dejan de valer los enlaces de las conversaciones abiertas."
    if confirmar "¿Regenerar APP_KEY y las claves de Reverb?" n; then
      APP_KEY=""; REVERB_APP_ID=""; REVERB_APP_KEY=""; REVERB_APP_SECRET=""
    fi
  fi
  # DB_PASSWORD no se regenera nunca: MariaDB guarda la del primer arranque.
  [[ -n "$APP_KEY" ]]           || APP_KEY="base64:$(openssl rand -base64 32)"
  [[ -n "$DB_PASSWORD" ]]       || DB_PASSWORD=$(generar_hex 24)
  [[ -n "$REVERB_APP_ID" ]]     || REVERB_APP_ID=$(( 100000 + $(od -An -N4 -tu4 /dev/urandom | tr -d ' ') % 900000 ))
  [[ -n "$REVERB_APP_KEY" ]]    || REVERB_APP_KEY=$(generar_hex 16)
  [[ -n "$REVERB_APP_SECRET" ]] || REVERB_APP_SECRET=$(generar_hex 32)
  [[ -n "$ADMIN_PASSWORD" || $instalada -eq 1 ]] || ADMIN_PASSWORD=$(generar_password)
  # Tras el primer acceso no debe quedarse en .env (llega a migrate en cada arranque)
  if [[ $instalada -eq 1 && -n "$ADMIN_PASSWORD" ]] \
     && confirmar "¿Has entrado ya en el panel con el administrador inicial? Si es así, se borra ADMIN_PASSWORD del .env" n; then
    ADMIN_PASSWORD=""
  fi
  [[ -n "$LLM_API_TOKEN" ]]     || LLM_API_TOKEN=$(generar_hex 32)
  # Aunque el perfil «generador» esté apagado: así basta con añadirlo a COMPOSE_PROFILES
  [[ -n "$GENERADOR_TOKEN" ]]   || GENERADOR_TOKEN=$(generar_hex 32)
  # El compose la exige aunque la observabilidad esté apagada
  [[ -n "$GRAFANA_PASSWORD" ]]  || GRAFANA_PASSWORD=$(generar_password)
  ok "Secretos listos (se consultan en el .env)."
}

paso_widget() {
  titulo "5. Webs que incrustan el widget"
  echo "Direcciones de las webs de los organismos que mostrarán el widget, con https:// y separadas por espacios."
  echo "Vacío = el widget solo se puede mostrar dentro de esta misma aplicación."
  local w ok_todas webs
  while true; do
    preguntar "Webs del widget" WIDGET_FRAME_ANCESTORS "$WIDGET_FRAME_ANCESTORS"
    ok_todas=1
    read -r -a webs <<< "$WIDGET_FRAME_ANCESTORS"
    for w in "${webs[@]}"; do
      [[ "$w" =~ ^https://[A-Za-z0-9.*-]+(:[0-9]+)?$ ]] || { error "'$w' no es válida (ejemplo: https://www.ayuntamiento.es)."; ok_todas=0; }
    done
    [[ $ok_todas -eq 1 ]] && break
  done
}

paso_llm() {
  titulo "6. Modelos de lenguaje (llm-service)"
  echo "Sin modelo de lenguaje, el chatbot funciona en modo asistente: solo nodos y FAQ, sin preguntas libres ni IA."
  local usar=s
  [[ "$LLM_ACTIVO" != "false" ]] || usar=n
  local gpu_anterior="$OLLAMA_GPU"
  OLLAMA_GPU=""
  if ! confirmar "¿Usar un modelo de lenguaje?" "$usar"; then
    LLM_ACTIVO="false"
    return 0
  fi
  LLM_ACTIVO="true"
  echo "Dónde está Ollama:"
  echo "  1) Instalado aparte en este servidor (en la IP de docker0; nunca en 0.0.0.0, porque no tiene autenticación)"
  echo "  2) En otro servidor de la red interna"
  echo "  3) En Google Cloud Run (opcional, ver ollama/cloud-run/README.md): los textos de las conversaciones salen a Google"
  echo "  4) En un contenedor de este despliegue (CPU, NVIDIA o AMD; ver ollama/README.md)"
  local opcion defecto=1
  [[ "$OLLAMA_URL" == *host.docker.internal* ]] || defecto=2
  [[ "$OLLAMA_AUTH" != "google" ]] || defecto=3
  [[ "$OLLAMA_URL" != "http://ollama:11434" ]] || defecto=4
  while true; do
    preguntar "Opción" opcion "$defecto"
    [[ "$opcion" =~ ^[1234]$ ]] && break
    error "Elige 1, 2, 3 o 4."
  done
  if [[ "$opcion" == "3" && "$OLLAMA_AUTH" != "google" ]]; then
    LLM_MODEL="gemma4:26b"; EMBEDDINGS_MODEL="qwen3-embedding:0.6b"
  elif [[ "$opcion" != "3" && "$OLLAMA_AUTH" == "google" ]]; then
    LLM_MODEL="gemma4:12b"; EMBEDDINGS_MODEL="qwen3-embedding:0.6b"
  fi
  case "$opcion" in
    1) OLLAMA_URL="http://host.docker.internal:11434"; OLLAMA_AUTH="ninguna"; GCP_KEY_FILE="" ;;
    4) OLLAMA_URL="http://ollama:11434"; OLLAMA_AUTH="ninguna"; GCP_KEY_FILE=""
       paso_gpu_ollama "$gpu_anterior" ;;
    2) OLLAMA_AUTH="ninguna"; GCP_KEY_FILE=""
       while true; do
         preguntar_obligatorio "URL de Ollama" OLLAMA_URL "$OLLAMA_URL"
         [[ "$OLLAMA_URL" =~ ^https?://[A-Za-z0-9.-]+(:[0-9]+)?$ && "$OLLAMA_URL" != "http://ollama:11434" ]] && break
         error "URL no válida (ejemplo: http://10.0.0.5:11434; el contenedor ollama es la opción 4)."
       done
       [[ "$OLLAMA_URL" == https://* ]] \
         || aviso "Con http:// los textos de las conversaciones viajan sin cifrar hasta ese servidor. Úsalo solo por una red de confianza o ponlo detrás de HTTPS." ;;
    3) OLLAMA_AUTH="google"
       while true; do
         preguntar_obligatorio "URL del servicio de Cloud Run" OLLAMA_URL "$OLLAMA_URL"
         [[ "$OLLAMA_URL" =~ ^https://[A-Za-z0-9.-]+\.run\.app$ ]] && break
         error "URL no válida (ejemplo: https://ollama-service-123456789.europe-southwest1.run.app)."
       done
       paso_clave_gcp ;;
  esac
  case "$opcion" in
    3) echo "Modelos: los que preparó ollama/cloud-run/preparar.sh (MODELO_CHAT y MODELO_EMBEDDINGS de su config.sh)." ;;
    4) echo "Modelos del catálogo de Ollama (p. ej. gemma4:12b) o de Hugging Face (hf.co/<usuario>/<repositorio>:<cuantización>)."
       echo "docker compose up los descarga solo la primera vez (tarda; deben caber en la memoria con el contexto)." ;;
    *) echo "Modelos del catálogo de Ollama: tienen que estar descargados en ese servidor (ollama pull)." ;;
  esac
  preguntar_obligatorio "Modelo de chat" LLM_MODEL "$LLM_MODEL"
  while true; do
    preguntar_obligatorio "Contexto de Ollama en tokens (OLLAMA_CONTEXT_LENGTH)" LLM_CONTEXT_TOKENS "$LLM_CONTEXT_TOKENS"
    [[ "$LLM_CONTEXT_TOKENS" =~ ^[0-9]+$ ]] && (( 10#$LLM_CONTEXT_TOKENS >= 2048 )) && break
    error "Debe ser un número de 2048 o más: con 0, Ollama usa su contexto por defecto (4096 con menos de 24 GB de VRAM), que no basta para el conocimiento del chatbot."
  done
  while true; do
    preguntar_obligatorio "Razonamiento del modelo antes de responder: none (sin razonar, lo más rápido), low, medium o high" \
      LLM_REASONING_EFFORT "$LLM_REASONING_EFFORT"
    [[ "$LLM_REASONING_EFFORT" =~ ^(none|low|medium|high)$ ]] && break
    error "Debe ser none, low, medium o high."
  done
  while true; do
    preguntar_obligatorio "Preguntas al modelo a la vez (Ollama reserva contexto por cada una: si se queda sin memoria, bájelo)" \
      LLM_CONCURRENT_TOTAL "$LLM_CONCURRENT_TOTAL"
    [[ "$LLM_CONCURRENT_TOTAL" =~ ^[0-9]+$ ]] && (( 10#$LLM_CONCURRENT_TOTAL >= 1 && 10#$LLM_CONCURRENT_TOTAL <= 64 )) && break
    error "Debe ser un número de 1 a 64."
  done
  # «-» lo deja vacío
  preguntar "Modelo de embeddings de la búsqueda («-» = ninguno)" EMBEDDINGS_MODEL "$EMBEDDINGS_MODEL"
  [[ "$EMBEDDINGS_MODEL" != "-" ]] || EMBEDDINGS_MODEL=""
  if [[ -z "$EMBEDDINGS_MODEL" ]]; then
    aviso "Sin modelo de embeddings, cada pregunta lleva todo el conocimiento del chatbot y puede no caber en el contexto."
  fi
}

paso_gpu_ollama() {
  echo "Aceleración del contenedor ollama:"
  echo "  1) Solo CPU (con AVX; modelos pequeños)"
  echo "  2) GPU NVIDIA (necesita el NVIDIA Container Toolkit)"
  echo "  3) GPU AMD con ROCm"
  echo "  4) AMD con Vulkan (gráficas integradas de los Ryzen y GPU sin ROCm)"
  local opcion defecto=1
  case "${1:-}" in nvidia) defecto=2 ;; rocm) defecto=3 ;; vulkan) defecto=4 ;; esac
  while true; do
    preguntar "Opción" opcion "$defecto"
    [[ "$opcion" =~ ^[1234]$ ]] && break
    error "Elige 1, 2, 3 o 4."
  done
  case "$opcion" in
    1) OLLAMA_GPU="cpu" ;;
    2) OLLAMA_GPU="nvidia"
       docker info --format '{{json .Runtimes}}' 2>/dev/null | grep -q nvidia \
         || aviso "Docker no tiene el runtime de NVIDIA: instala el NVIDIA Container Toolkit antes de arrancar." ;;
    3) OLLAMA_GPU="rocm" ;;
    4) OLLAMA_GPU="vulkan" ;;
  esac
  local igpu=n
  [[ "$OLLAMA_IGPU" != "1" ]] || igpu=s
  OLLAMA_IGPU="0"
  if [[ "$OLLAMA_GPU" == "vulkan" ]] && confirmar "¿Es la gráfica integrada del procesador (p. ej., un Ryzen)? Sin esto, Ollama la descarta" "$igpu"; then
    OLLAMA_IGPU="1"
  fi
  if [[ "$OLLAMA_GPU" == "rocm" || "$OLLAMA_GPU" == "vulkan" ]]; then
    VIDEO_GID="$(getent group video | cut -d: -f3)"
    RENDER_GID="$(getent group render | cut -d: -f3)"
    [[ -n "$VIDEO_GID" && -n "$RENDER_GID" ]] || fallo "Faltan los grupos video o render del servidor (controlador de la GPU sin instalar)."
    [[ -e /dev/dri ]] || aviso "No existe /dev/dri: el contenedor no verá la GPU."
  fi
}

paso_clave_gcp() {
  local origen="" ruta="$PKI_DIR/gcp/ollama-invoker.json"
  if [[ -f "$ruta" ]] && ! confirmar "Ya hay una clave de Google Cloud en $ruta. ¿Sustituirla?" n; then
    GCP_KEY_FILE="$ruta"; return 0
  fi
  while true; do
    preguntar_fichero "Fichero JSON de la clave de la cuenta de servicio" origen
    case "$(realpath "$origen")" in
      "$REPO_DIR"/*) error "La clave no puede estar dentro del repositorio: muévela fuera y vuelve a indicarla." ;;
      *) break ;;
    esac
  done
  grep -Eq '"type": *"service_account"' "$origen" || fallo "'$origen' no es la clave de una cuenta de servicio."
  mkdir -p "$PKI_DIR/gcp"
  chmod 750 "$PKI_DIR/gcp"
  install -m 640 "$origen" "$ruta"
  GCP_KEY_FILE="$ruta"
  ok "Clave copiada a $ruta. Borra el original si ya no lo necesitas."
}

paso_observabilidad() {
  titulo "7. Generador de conocimiento y observabilidad"
  local defecto=n defecto_gen=n perfiles=()
  [[ "$COMPOSE_PROFILES" != *obs* ]] || defecto=s
  # Sin el socket de Docker (p. ej., Docker sin root) no puede funcionar: paso_permisos fallaría
  [[ -S /var/run/docker.sock ]] || defecto=n
  [[ "$GENERADOR_ACTIVO" != "true" ]] || defecto_gen=s
  [[ "$LLM_ACTIVO" != "true" ]] || perfiles+=(llm)
  [[ "$LLM_ACTIVO" != "true" || -z "$OLLAMA_GPU" ]] || perfiles+=(ollama)
  echo "Generador de conocimiento («Generar desde fuentes» en el panel): lee las URL y los ficheros que se le dan y propone"
  echo "documentos (e intenciones, con modelo de lenguaje) que una persona revisa antes de añadirlos. Sale a Internet solo hacia esas URL."
  if confirmar "¿Activar el generador de conocimiento?" "$defecto_gen"; then
    GENERADOR_ACTIVO="true"
    perfiles+=(generador)
    while true; do
      preguntar_obligatorio "Días que se guardan los trabajos terminados del generador y sus resultados" \
        GENERADOR_RETENCION_DIAS "$GENERADOR_RETENCION_DIAS"
      [[ "$GENERADOR_RETENCION_DIAS" =~ ^[0-9]+$ ]] && (( 10#$GENERADOR_RETENCION_DIAS >= 1 )) && break
      error "Debe ser un número de días, de 1 o más."
    done
  else
    GENERADOR_ACTIVO="false"
  fi
  echo "Observabilidad: Grafana, Loki y Alloy en este servidor. Grafana solo escucha en 127.0.0.1:3030 (entra con un túnel SSH)."
  if confirmar "¿Activar la observabilidad?" "$defecto"; then
    perfiles+=(obs)
  fi
  COMPOSE_PROFILES="$(IFS=,; echo "${perfiles[*]}")"
  COMPOSE_FILE="docker-compose.yml"
  case "$OLLAMA_GPU" in
    nvidia|rocm|vulkan) COMPOSE_FILE="$COMPOSE_FILE:ollama/local/gpu-$OLLAMA_GPU.yml" ;;
  esac
}

paso_correo() {
  titulo "8. Correo saliente (recuperar contraseña y altas)"
  echo "  1) Servidor SMTP con usuario y contraseña"
  echo "  2) Relay del organismo sin autenticación (autoriza por IP)"
  echo "  3) SMTP con OAuth2 (Microsoft 365, Google Workspace u otro proveedor)"
  echo "  4) No configurar correo"
  local opcion defecto="4"
  if [[ "$MAIL_MAILER" == "smtp-oauth" ]]; then defecto="3"
  elif [[ "$MAIL_MAILER" == "smtp" && -n "$MAIL_USERNAME" ]]; then defecto="1"
  elif [[ "$MAIL_MAILER" == "smtp" ]]; then defecto="2"; fi
  while true; do
    preguntar "Elige una opción" opcion "$defecto"
    [[ "$opcion" =~ ^[1-4]$ ]] && break
    error "Opción no válida."
  done
  case "$opcion" in
    1)
      MAIL_MAILER="smtp"; limpiar_oauth
      preguntar_obligatorio "Servidor SMTP" MAIL_HOST "$MAIL_HOST"
      MAIL_PORT="${MAIL_PORT:-587}"
      preguntar_puerto "Puerto (587 = STARTTLS, 465 = TLS)" MAIL_PORT
      preguntar_obligatorio "Usuario SMTP" MAIL_USERNAME "$MAIL_USERNAME"
      preguntar_secreto "Contraseña SMTP" MAIL_PASSWORD
      ;;
    2)
      MAIL_MAILER="smtp"; limpiar_oauth
      aviso "El relay debe aceptar correo de la IP de este servidor."
      preguntar_obligatorio "Servidor relay del organismo" MAIL_HOST "$MAIL_HOST"
      MAIL_PORT="${MAIL_PORT:-25}"
      preguntar_puerto "Puerto" MAIL_PORT
      MAIL_USERNAME=""; MAIL_PASSWORD=""
      ;;
    3)
      paso_correo_oauth
      ;;
    4)
      MAIL_MAILER="log"; MAIL_SCHEME=""; MAIL_HOST=""; MAIL_PORT=""
      MAIL_USERNAME=""; MAIL_PASSWORD=""; MAIL_FROM_ADDRESS=""
      limpiar_oauth
      CORREO_TEXTO="No configurado"
      DOBLE_FACTOR="false"
      aviso "Sin correo no se puede recuperar la contraseña, enviar las altas ni pedir un código al entrar."
      return 0
      ;;
  esac
  # 465: TLS desde el inicio (smtps); el resto, STARTTLS
  if [[ "$MAIL_PORT" == "465" ]]; then MAIL_SCHEME="smtps"; else MAIL_SCHEME="smtp"; fi
  preguntar_obligatorio "Remitente de los correos" MAIL_FROM_ADDRESS "${MAIL_FROM_ADDRESS:-noreply@${DOMAIN_NAME}}"
  CORREO_TEXTO="$MAIL_HOST:$MAIL_PORT"
  [[ "$MAIL_MAILER" == "smtp-oauth" ]] && CORREO_TEXTO="$CORREO_TEXTO (OAuth2, $MAIL_OAUTH_GRANT)"
  local defecto_2fa="n"
  [[ "$DOBLE_FACTOR" == "true" ]] && defecto_2fa="s"
  if confirmar "¿Permitir el segundo factor por correo (los perfiles se eligen después en el panel)?" "$defecto_2fa"; then
    DOBLE_FACTOR="true"
    CORREO_TEXTO="$CORREO_TEXTO; segundo factor disponible"
  else
    DOBLE_FACTOR="false"
  fi
  return 0
}

# El token lo pide la aplicación al enviar; aquí solo se guardan los datos del cliente.
paso_correo_oauth() {
  local proveedor defecto="1" tenant=""
  MAIL_MAILER="smtp-oauth"; MAIL_PASSWORD=""
  echo "  Proveedor: 1) Microsoft 365   2) Google Workspace   3) Otro (Keycloak, etc.)"
  [[ "$MAIL_OAUTH_TOKEN_URL" == *googleapis* ]] && defecto="2"
  [[ -n "$MAIL_OAUTH_TOKEN_URL" && "$MAIL_OAUTH_TOKEN_URL" != *microsoftonline* && "$MAIL_OAUTH_TOKEN_URL" != *googleapis* ]] && defecto="3"
  while true; do
    preguntar "Proveedor" proveedor "$defecto"
    [[ "$proveedor" =~ ^[1-3]$ ]] && break
    error "Opción no válida."
  done
  case "$proveedor" in
    1)
      aviso "Microsoft 365: aplicación en Entra ID con el permiso SMTP.SendAsApp y el buzón autorizado en Exchange."
      MAIL_HOST="smtp.office365.com"; MAIL_PORT="587"; MAIL_OAUTH_GRANT="client_credentials"
      MAIL_OAUTH_SCOPE="https://outlook.office365.com/.default"; MAIL_OAUTH_REFRESH_TOKEN=""
      if [[ "$MAIL_OAUTH_TOKEN_URL" =~ login\.microsoftonline\.com/([^/]+)/ ]]; then tenant="${BASH_REMATCH[1]}"; fi
      preguntar_obligatorio "ID del tenant (directorio) de Entra ID" tenant "$tenant"
      MAIL_OAUTH_TOKEN_URL="https://login.microsoftonline.com/${tenant}/oauth2/v2.0/token"
      ;;
    2)
      aviso "Google Workspace: cliente OAuth y un refresh token del buzón con el scope https://mail.google.com/."
      MAIL_HOST="smtp.gmail.com"; MAIL_PORT="587"; MAIL_OAUTH_GRANT="refresh_token"
      MAIL_OAUTH_TOKEN_URL="https://oauth2.googleapis.com/token"; MAIL_OAUTH_SCOPE=""
      ;;
    3)
      preguntar_obligatorio "Servidor SMTP" MAIL_HOST "$MAIL_HOST"
      MAIL_PORT="${MAIL_PORT:-587}"
      preguntar_puerto "Puerto (587 = STARTTLS, 465 = TLS)" MAIL_PORT
      while true; do
        preguntar "Tipo de concesión (client_credentials o refresh_token)" MAIL_OAUTH_GRANT "${MAIL_OAUTH_GRANT:-client_credentials}"
        [[ "$MAIL_OAUTH_GRANT" == "client_credentials" || "$MAIL_OAUTH_GRANT" == "refresh_token" ]] && break
        error "Opción no válida."
      done
      preguntar_obligatorio "URL del token (https://…)" MAIL_OAUTH_TOKEN_URL "$MAIL_OAUTH_TOKEN_URL"
      preguntar "Scope (Enter si no hace falta)" MAIL_OAUTH_SCOPE "$MAIL_OAUTH_SCOPE"
      ;;
  esac
  preguntar_obligatorio "Buzón que envía (usuario SMTP)" MAIL_USERNAME "$MAIL_USERNAME"
  preguntar_obligatorio "ID de cliente (client_id)" MAIL_OAUTH_CLIENT_ID "$MAIL_OAUTH_CLIENT_ID"
  preguntar_secreto "Secreto de cliente (client_secret)" MAIL_OAUTH_CLIENT_SECRET
  if [[ "$MAIL_OAUTH_GRANT" == "refresh_token" ]]; then
    preguntar_secreto "Refresh token" MAIL_OAUTH_REFRESH_TOKEN
  else
    MAIL_OAUTH_REFRESH_TOKEN=""
  fi
  # Con OAuth el remitente suele tener que ser el propio buzón (o un alias suyo)
  MAIL_FROM_ADDRESS="${MAIL_FROM_ADDRESS:-$MAIL_USERNAME}"
}

paso_permisos() {
  titulo "9. Permisos de la PKI"
  CERTS_GID="$(stat -c %g "$PKI_DIR")"
  # docker-proxy lee el socket sin root. Sin socket (Docker sin root) basta un grupo sin privilegios.
  DOCKER_GID="$(stat -c %g /var/run/docker.sock 2>/dev/null || true)"
  if [[ -z "$DOCKER_GID" ]]; then
    [[ "$COMPOSE_PROFILES" != *obs* ]] \
      || fallo "La observabilidad necesita /var/run/docker.sock y no existe (¿Docker sin root?). Desactívala en el paso 7."
    DOCKER_GID=65534
  fi
  chgrp -R "$CERTS_GID" "$DIR_PUBLICO" 2>/dev/null || aviso "No se pudo cambiar el grupo de $DIR_PUBLICO."
  chmod 750 "$DIR_PUBLICO"
  find "$DIR_PUBLICO" -type f -exec chmod 640 {} +
  chmod 700 "$DIR_CA"
  find "$DIR_CA" -type f -exec chmod 600 {} +
  if [[ -d "$PKI_DIR/gcp" ]]; then
    chgrp -R "$CERTS_GID" "$PKI_DIR/gcp" 2>/dev/null || aviso "No se pudo cambiar el grupo de $PKI_DIR/gcp."
    chmod 750 "$PKI_DIR/gcp"
    find "$PKI_DIR/gcp" -type f -exec chmod 640 {} +
  fi
  ok "Permisos aplicados (grupo $CERTS_GID)."
}

paso_resumen() {
  titulo "Resumen"
  local obs="no" generador="no" modelos="ninguno (modo asistente: solo nodos y FAQ)"
  [[ "$COMPOSE_PROFILES" != *obs* ]] || obs="sí (Grafana en 127.0.0.1:3030)"
  [[ "$GENERADOR_ACTIVO" != "true" ]] || generador="sí"
  [[ "$LLM_ACTIVO" != "true" ]] || modelos="${LLM_MODEL}${EMBEDDINGS_MODEL:+ y $EMBEDDINGS_MODEL} en $OLLAMA_URL"
  [[ "$LLM_ACTIVO" != "true" || -z "$OLLAMA_GPU" ]] || modelos="$modelos (contenedor ollama $(cat "$REPO_DIR/ollama/VERSION"), $OLLAMA_GPU)"
  echo "  Dirección:        $APP_URL (HTTP $PORT_PROXY_HTTP / HTTPS $PORT_PROXY_HTTPS)"
  [[ "$PROXY_DELANTE" != "si" ]] || echo "  Proxy delante:    sí; Minerva escucha en $PROXY_ESCUCHA_HTTP y $PROXY_ESCUCHA_HTTPS (protocolo PROXY)"
  echo "  Certificado:      $MODO_SSL ($CERT_FILE)"
  echo "  Administrador:    $ADMIN_NAME <$ADMIN_EMAIL>"
  if [[ -n "$CONSERVACION_DIAS" ]]; then
    echo "  Conservación:     $CONSERVACION_DIAS días"
  else
    echo "  Conservación:     sin plazo (no se borra nada)"
  fi
  if [[ -n "$CONSERVACION_ACCESOS_DIAS" ]]; then
    echo "  Accesos:          $CONSERVACION_ACCESOS_DIAS días"
  else
    echo "  Accesos:          sin plazo (no se borra el historial de accesos)"
  fi
  echo "  Webs del widget:  ${WIDGET_FRAME_ANCESTORS:-(ninguna)}"
  echo "  Correo:           $CORREO_TEXTO"
  echo "  Modelos:          $modelos"
  [[ "$LLM_ACTIVO" != "true" || "$OLLAMA_AUTH" != "google" ]] || echo "  Clave de Google:  $GCP_KEY_FILE"
  echo "  Generador:        $generador"
  echo "  Observabilidad:   $obs"
  echo "  PKI en:           $PKI_DIR"
  echo
  confirmar "¿Generar el .env con estos datos?" s || fallo "Cancelado. El .env no se ha modificado."
}

seccion_env() {
  local titulo_seccion="$1" clave
  shift
  printf '\n# %s\n' "$titulo_seccion"
  for clave in "$@"; do
    printf "%s='%s'\n" "$clave" "${!clave}"
  done
}

# Variables añadidas a mano al .env: se conservan al reconfigurar
otras_variables() {
  [[ -f "$ENV_FILE" ]] || return 0
  local linea clave
  while IFS= read -r linea || [[ -n "$linea" ]]; do
    [[ "$linea" =~ ^([A-Za-z_][A-Za-z0-9_]*)= ]] || continue
    clave="${BASH_REMATCH[1]}"
    [[ " ${VARIABLES_ENV[*]} ${RETIRADAS_ENV[*]} " == *" $clave "* ]] || printf '%s\n' "$linea"
  done < "$ENV_FILE"
}

escribir_env() {
  titulo "Generando .env"
  if [[ -f "$ENV_FILE" ]]; then
    local copia
    copia="$ENV_FILE.bak.$(date +%Y%m%d-%H%M%S)"
    cp -p "$ENV_FILE" "$copia"
    chmod 600 "$copia"
    info "Copia del .env anterior: $(basename "$copia")"
    # Llevan secretos: solo las COPIAS_ENV más recientes (la fecha del nombre da el orden)
    local copias=("$ENV_FILE".bak.*)
    (( ${#copias[@]} <= COPIAS_ENV )) || rm -f -- "${copias[@]:0:${#copias[@]}-COPIAS_ENV}"
  fi

  local tmp clave otras
  otras="$(otras_variables)"
  tmp="$(mktemp "$(dirname "$ENV_FILE")/.env.XXXXXX")"
  {
    echo "# Generado por env.sh el $(date '+%Y-%m-%d %H:%M')."
    echo "# Valores entre comillas simples para que docker compose no interprete caracteres como \$."
    seccion_env "Dominio, proxy y certificado" DOMAIN_NAME CERT_FILE KEY_FILE PORT_PROXY_HTTP PORT_PROXY_HTTPS PROXY_DELANTE PROXY_ESCUCHA_HTTP PROXY_ESCUCHA_HTTPS PKI_DIR CERTS_GID
    seccion_env "Aplicación" APP_KEY APP_URL LOG_LEVEL ZONA_HORARIA CONSERVACION_DIAS CONSERVACION_ACCESOS_DIAS
    seccion_env "Base de datos" DB_DATABASE DB_USERNAME DB_PASSWORD
    seccion_env "WebSocket (Reverb)" REVERB_APP_ID REVERB_APP_KEY REVERB_APP_SECRET
    seccion_env "Administrador inicial (solo se usa al crear la instalación)" ADMIN_NAME ADMIN_EMAIL ADMIN_PASSWORD
    seccion_env "Widget y API" WIDGET_FRAME_ANCESTORS CORS_ALLOWED_ORIGINS
    seccion_env "Correo" MAIL_MAILER MAIL_SCHEME MAIL_HOST MAIL_PORT MAIL_USERNAME MAIL_PASSWORD MAIL_FROM_ADDRESS MAIL_FROM_NAME \
      MAIL_OAUTH_GRANT MAIL_OAUTH_TOKEN_URL MAIL_OAUTH_CLIENT_ID MAIL_OAUTH_CLIENT_SECRET MAIL_OAUTH_REFRESH_TOKEN MAIL_OAUTH_SCOPE
    seccion_env "Segundo factor por correo (los perfiles a los que se exige, en los ajustes generales del panel)" DOBLE_FACTOR
    seccion_env "Modelos de lenguaje (llm-service)" LLM_ACTIVO OLLAMA_URL OLLAMA_AUTH GCP_KEY_FILE LLM_MODEL LLM_CONTEXT_TOKENS LLM_REASONING_EFFORT LLM_CONCURRENT_TOTAL EMBEDDINGS_MODEL LLM_API_TOKEN LLM_SUBRED
    seccion_env "Contenedor ollama (opción 4 del paso 6; OLLAMA_IGPU=1: usar la gráfica integrada con Vulkan)" OLLAMA_GPU OLLAMA_IGPU VIDEO_GID RENDER_GID
    seccion_env "Generador de conocimiento (GENERADOR_ACTIVO=true y el perfil generador; redes privadas que puede leer y sitios propios cuyo robots.txt no se consulta, separados por comas; días que se guardan sus trabajos)" GENERADOR_ACTIVO GENERADOR_TOKEN GENERADOR_REDES_INTERNAS GENERADOR_IGNORAR_ROBOTS GENERADOR_RETENCION_DIAS
    seccion_env "Perfiles (llm: llm-service; ollama: contenedor de Ollama; obs: observabilidad; generador: generador de conocimiento) y ficheros del compose" COMPOSE_PROFILES COMPOSE_FILE GRAFANA_PASSWORD DOCKER_GID
    [[ -z "$otras" ]] || printf '\n# Otras variables, añadidas a mano (el asistente las conserva)\n%s\n' "$otras"
  } > "$tmp"

  for clave in "${VARIABLES_ENV[@]}"; do
    grep -q "^${clave}=" "$tmp" || { rm -f "$tmp"; fallo "Falta $clave en el .env (error del asistente)."; }
  done

  chmod 600 "$tmp"
  mv "$tmp" "$ENV_FILE"
  ok ".env generado."
}

verificar_compose() {
  titulo "Comprobando docker-compose.yml con el nuevo .env"
  local salida
  if ! salida=$(docker compose --env-file "$ENV_FILE" config --quiet 2>&1); then
    error "docker compose no acepta la configuración:"
    echo "$salida" >&2
    exit 1
  fi
  if [[ "$salida" == *"is not set"* ]]; then
    aviso "El compose usa variables que el .env no define:"
    echo "$salida"
  else
    ok "Todas las variables que usa el compose están definidas."
  fi
}

aviso_final() {
  echo
  echo -e "${AMARILLO}=================================================================${NC}"
  echo -e "${AMARILLO} Las credenciales generadas no se muestran por pantalla.${NC}"
  echo -e " Consúltalas en $ENV_FILE:"
  echo -e "   ADMIN_EMAIL / ADMIN_PASSWORD   administrador inicial (cambia la contraseña tras entrar y borra ADMIN_PASSWORD de .env)"
  echo -e "   GRAFANA_PASSWORD               Grafana (usuario admin), si activas la observabilidad"
  if [[ "$MODO_SSL" == Autofirmado* ]]; then
    echo -e " Importa $DIR_CA/$CA_INTERNA.crt como CA de confianza en los equipos que usen la web."
  fi
  echo
  echo -e "${VERDE} Siguiente paso: docker compose up -d --build${NC}"
  if [[ "$LLM_ACTIVO" == "true" && -n "$OLLAMA_GPU" ]]; then
    echo -e "${VERDE} La primera vez descarga los modelos (tarda; para ver el progreso: docker compose logs -f ollama-descarga)${NC}"
  elif [[ "$LLM_ACTIVO" == "true" && "$OLLAMA_AUTH" != "google" ]]; then
    echo -e "${AMARILLO} En el servidor de Ollama: ollama pull $LLM_MODEL${EMBEDDINGS_MODEL:+ y ollama pull $EMBEDDINGS_MODEL}${NC}"
  fi
  echo -e "${VERDE} o, si ha cambiado el .env: docker compose up -d --build --force-recreate${NC}"
  echo -e "${AMARILLO}=================================================================${NC}"
}

main() {
  echo -e "${CIAN}====================================================${NC}"
  echo -e "${CIAN} ASISTENTE DE INSTALACIÓN DE MINERVACHATBOT${NC}"
  echo -e "${CIAN}====================================================${NC}"

  comprobar_dependencias
  preparar_directorios
  valores_por_defecto

  if [[ -f "$EJEMPLO_FILE" ]]; then
    cargar_fichero "$EJEMPLO_FILE" sin_secretos
    info "Valores por defecto tomados de .env.example."
  else
    aviso "No se encuentra .env.example; se usan los valores por defecto del script."
  fi

  if [[ -f "$ENV_FILE" ]]; then
    aviso "Ya existe un .env en esta instalación."
    if ! confirmar "¿Reconfigurar? Sus valores se usarán como punto de partida" n; then
      ok "Sin cambios."
      exit 0
    fi
    cargar_fichero "$ENV_FILE"
  fi

  paso_dominio
  paso_ca
  paso_ssl
  paso_secretos
  paso_widget
  paso_llm
  paso_observabilidad
  paso_correo
  paso_permisos
  paso_resumen
  escribir_env
  verificar_compose
  aviso_final
}

main "$@"
