#!/usr/bin/env bash
# El testigo de servicio (rol «sistema») de la api en marcha, para las órdenes de make, los bancos y las
# comprobaciones: el de su entorno, es decir, PLUSVALIA_CLAVE_TESTIGO_SISTEMA del .env con el que arrancó,
# en producción (make up) o en desarrollo (make run). Sin la api en marcha, nada.
#   scripts/testigo.sh [proyecto de Compose]   (por defecto, plusvalia-plataforma)
set -uo pipefail
docker inspect -f '{{range .Config.Env}}{{println .}}{{end}}' "${1:-plusvalia-plataforma}-api-1" 2>/dev/null |
  sed -n 's/^PLUSVALIA_TESTIGO_SISTEMA=//p'
exit 0
