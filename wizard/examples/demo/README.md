# Demo

Un proyecto inventado mínimo, para ver wizard en marcha y para las pruebas de extremo a extremo (`tests/demo.bats`).

- `env.sh`: nombre, lista de pasos y `wizard_run`.
- `.env.schema`: todas las variables; `.env.example` se genera con `./env.sh example`.
- Módulos de wizard: `domain`, `pki`, `tls`, `letsencrypt`, `mail`, `observability` y `compose`. Las variables enlazadas a sus papeles llevan nombres del proyecto (`SITE_DOMAIN`, `CERTS_DIR`, `SMTP_MODE`, `GRAFANA_ADMIN_PASSWORD`…). La aplicación no admite OAuth2: esos papeles no se enlazan y el correo no ofrece ese modo. Tampoco se enlaza el modo del certificado (`TLS_MODE`): `tls` lo lee del fichero que deja junto al certificado; ni el correo y el entorno de pruebas de Let's Encrypt, que se preguntan cada vez que se pide el certificado.
- La PKI va en `pki/`, dentro de la demo, para que todo quede en un sitio: el `.gitignore` de la demo la deja fuera del repositorio, y wizard lo comprueba. Un proyecto real la deja fuera, en `../pki`.
- `setup/reminders.sh`: un paso propio con una pregunta que depende de otra, una validación propia y una comprobación.
- `setup/reload.sh`: un paso propio que recarga el proxy cuando cambia el certificado, al guardar y al renovar. Sigue a `tls` y `letsencrypt` (`wizard_follows`), así que `./env.sh tls` también lo ejecuta.
- `setup/migrations.sh`: una clave renombrada y otra retirada.
- `docker-compose.yml`: de pega; solo sirve para que `./env.sh check` compare sus variables con las del esquema.
- `answers/typical.env`: respuestas para instalar sin preguntas.

```bash
./env.sh help
./env.sh                                   # asistente completo
./env.sh mail                              # solo el correo
./env.sh --answers answers/typical.env     # sin preguntas
./env.sh check
./env.sh tls                               # el certificado (y Let's Encrypt y la recarga, que dependen de él)
./env.sh renew                             # renueva lo que caduca y recarga el proxy si cambia
rm -rf .env .env.bak.* pki                 # la demo no versiona su .env ni su PKI
```

Hace falta Docker con Compose v2: el módulo `compose` lo comprueba al empezar y, al final, valida `docker-compose.yml` con el `.env` (sin arrancar nada).

Aquí `env.sh` carga la librería desde `../../lib`; un proyecto real lleva su copia en `vendor/wizard/` (la deja `wizard/install.sh`).
