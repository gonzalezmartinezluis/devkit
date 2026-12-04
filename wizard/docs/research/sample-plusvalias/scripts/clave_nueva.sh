#!/usr/bin/env bash
# Una clave nueva, por la salida estándar (la usan ./env.sh y scripts/env_desarrollo.sh).
#   scripts/clave_nueva.sh admin_inicial   la del administrador inicial: se teclea, así que como «Generar una» de la
#                                          pantalla (10 caracteres en dos grupos, sin letras que se confundan:
#                                          «kx7mp-2qahv»); se cambia al entrar por primera vez
#   scripts/clave_nueva.sh otra            las demás solo las leen los servicios: 32 bytes aleatorios
set -euo pipefail
if [ "${1-}" = admin_inicial ]; then
  python3 -c 'import secrets; a = "abcdefghjkmnpqrstuvwxyz23456789"; c = "".join(secrets.choice(a) for _ in range(10)); print(c[:5] + "-" + c[5:])'
else
  python3 -c 'import secrets; print(secrets.token_urlsafe(32))'
fi
