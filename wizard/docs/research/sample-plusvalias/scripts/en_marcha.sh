#!/usr/bin/env bash
# Ejecuta una orden (docker compose run …) con las claves de PostgreSQL de la plataforma en marcha: las que tiene su
# postgres, sea la de producción (make up, .env de la raíz) o la de desarrollo (make run, .env de backend-db).
# Así make users, make ordinances… valen con las dos. Sin postgres en marcha, las del .env que lea Compose.
# Las claves pasan por el entorno del proceso, nunca por la línea de órdenes ni por la pantalla.
#   scripts/en_marcha.sh docker compose run --rm --no-deps migraciones python -m plusvalia.usuarios lista
#   PROYECTO=plusvalia-pantalla scripts/en_marcha.sh …   (otro proyecto de Compose)
set -euo pipefail
entorno=$(docker inspect -f '{{range .Config.Env}}{{println .}}{{end}}' "${PROYECTO:-plusvalia-plataforma}-postgres-1" \
  2>/dev/null || true)
for v in PLUSVALIA_CLAVE_PG_ADMIN PLUSVALIA_CLAVE_PG_API PLUSVALIA_CLAVE_PG_WORKER PLUSVALIA_CLAVE_PG_EXTRACCION \
         PLUSVALIA_CLAVE_PG_CORREO; do
  valor=$(sed -n "s/^$v=//p" <<< "$entorno")
  [ -z "$valor" ] || export "$v=$valor"
done
unset entorno valor
exec "$@"
