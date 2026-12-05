# wizard

Librería en bash con la que un proyecto monta su asistente de instalación (`./env.sh`): el proyecto escribe un esquema de variables (`.env.schema`), una lista de pasos y solo el código de lo que le es propio. Wizard valida, pregunta, genera los secretos y escribe el `.env` de forma segura.

Pensada para servidores Linux sin salida a Internet: solo necesita `bash` (4.4 o posterior), coreutils, util-linux, `grep`, `sed` y `openssl`, más `docker` para los módulos `compose` y `letsencrypt` (y `git`, si lo hay, para comprobar que una PKI dentro del proyecto está ignorada). `java-keystore` necesita OpenSSL 3.2 o posterior, o `keytool`; `gpu` lee los grupos con `getent`. Se copia dentro de cada proyecto (`vendor/wizard/`), en texto legible. Nada se descarga al instalar, salvo la imagen de certbot si se elige Let's Encrypt.

> **Estado: 0.6.0, en construcción.** Ya están el esquema, el asistente (preguntas, resumen, confirmación, aplicación), el modo sin preguntas, la reconfiguración por partes (con los pasos que dependen del pedido), las migraciones, `check`, `renew`, `install.sh` y todos los módulos: `domain`, `mail`, `compose`, `observability`, `pki`, `tls`, `letsencrypt`, `mtls`, `java-keystore` y `gpu`. La paridad con SensIA está en [`examples/parity-sensia/`](examples/parity-sensia/); la de Plusvalía y Minerva llega en las versiones siguientes (correspondencia en `docs/parity.md`; plan en `docs/build-prompt.md`; estado en `docs/progress.md`).

## Inicio rápido

```bash
wizard/install.sh ~/Projects/mi-proyecto
cd ~/Projects/mi-proyecto
$EDITOR .env.schema env.sh     # las variables y la lista de pasos
./env.sh example               # genera .env.example
./env.sh check
./env.sh                       # el asistente
```

`install.sh` copia la librería a `vendor/wizard/` (con `VERSION`, `LICENSE` y `MANIFEST.sha256`) y, la primera vez, deja un `env.sh`, un `.env.schema` y un paso de ejemplo en `setup/`. Nunca sobrescribe ficheros del proyecto. Para actualizar la copia se vuelve a ejecutar: enseña la versión anterior, la nueva y los cambios entre ambas.

## Lo que escribe el proyecto

```
mi-proyecto/
├── env.sh            # nombre, ajustes, lista de pasos y wizard_run
├── .env.schema       # todas las variables del .env
├── .env.example      # generado; se versiona
├── setup/            # pasos propios y migrations.sh
└── vendor/wizard/    # la copia de wizard
```

```bash
#!/usr/bin/env bash
set -Eeuo pipefail
cd "$(dirname "$0")"
source vendor/wizard/wizard.sh

wizard_project "Acme Portal"
WIZARD_PKI_DIR="../pki"
wizard_steps domain pki tls vars mail four-eyes observability compose
wizard_next_step "docker compose up -d"
wizard_run "$@"
```

Un paso propio es un fichero `setup/<nombre>.sh` con funciones opcionales (`_ask`, `_summary`, `_apply`, `_check`…). Hay un proyecto completo de muestra en [`examples/demo/`](examples/demo/).

## Módulos

Pasos que vienen con wizard. Un módulo no añade variables al `.env`: declara **papeles** y el proyecto enlaza a cada uno la variable que quiera (`@role=MAIL_MODE`), con su nombre. `./env.sh scaffold <módulo>` imprime el bloque listo para pegar en `.env.schema`. Referencia completa en [`docs/modules.md`](docs/modules.md).

| Módulo | Qué hace |
|---|---|
| `domain` | Dominio, puertos publicados y dirección pública (`https://dominio[:puerto]`) |
| `mail` | Correo saliente: SMTP con usuario, relay del organismo, OAuth2 (Microsoft 365, Google Workspace u otro) o nada. Solo ofrece los modos cuyos papeles ha enlazado el proyecto |
| `compose` | Comprueba Docker y Compose; perfiles y ficheros de Compose para otros pasos; y, al final, que el compose y el `.env` usen las mismas variables |
| `observability` | Grafana y los registros, activados en una variable, en un perfil de Compose o en ambos |
| `pki` | La carpeta de los certificados (por defecto `../pki`), con sus permisos y su grupo; CA, certificados de servicios y copias de lo sustituido, para otros pasos |
| `tls` | El certificado HTTPS del dominio: autofirmado por una CA interna, propio del organismo (validado antes de instalarlo) o de Let's Encrypt |
| `letsencrypt` | Pide y renueva el certificado de Let's Encrypt con certbot en un contenedor efímero, por el proxy o por el puerto 80 |
| `mtls` | Certificado de cliente (mTLS): la CA de clientes, el primer certificado con su `.p12`, la lista de huellas admitidas y una CA adicional del organismo |
| `java-keystore` | Keystore y truststore PKCS12 de un servicio Java, que solo se rehacen si cambia lo que llevan |
| `gpu` | Aceleración por GPU (cpu, NVIDIA, ROCm o Vulkan), con lo que detecta como propuesta y los grupos `video` y `render` |

## Órdenes

```
./env.sh                    asistente completo
./env.sh <paso> [<paso>…]   solo esos pasos y los que dependen de ellos; el .env se reescribe entero
./env.sh check              valida sin cambiar nada; código 1 si algo falla
./env.sh renew              renueva lo que caduca; no pregunta nada (para cron)
./env.sh example            regenera .env.example
./env.sh list               tabla de variables y papeles sin enlazar
./env.sh scaffold <módulo>… bloque de papeles de un módulo, listo para pegar en .env.schema
./env.sh help | version

  --answers FICHERO         sin preguntas: respuestas en formato CLAVE=valor
  --yes                     sin preguntas: valores actuales o por defecto
  --dry-run                 llega hasta el resumen y no aplica
  --regenerate[=VAR,…]      regenera los secretos
  --no-color
```

Nada cambia en disco hasta que se confirma el resumen. Repetir una ejecución sin cambiar respuestas no regenera ningún secreto, ni ningún certificado que siga valiendo.

## Renovación con cron

`./env.sh renew` no pregunta nada ni reescribe el `.env`: renueva lo que el asistente emitió y caduca en menos de `WIZARD_PKI_RENEW_DAYS` días (30). El certificado autofirmado se emite de nuevo; el de Let's Encrypt lo renueva certbot cuando le toca; del propio solo avisa. Si el certificado cambia, `java-keystore` rehace el keystore. Con una vez por semana basta (Let's Encrypt caduca a los 90 días), en el `crontab -e` del usuario que instala:

```
17 4 * * 1  cd /srv/mi-proyecto && ./env.sh renew
```

Recargar el proxy o reiniciar un servicio tras una renovación es cosa del proyecto: un paso propio con una función `<paso>_renew` que mire `wizard_is_changed tls-cert` (o `java-keystore`) y use `compose_run`. Si además declara `wizard_follows tls letsencrypt`, recarga también tras `./env.sh tls`. Ejemplo en [`docs/modules.md`](docs/modules.md#recarga-tras-renovar).

## CI y despliegue

Wizard no crea flujos de CI ni arranca servicios. Lo que conviene hacer:

- Llamar a `./env.sh check` desde la CI o desde un gancho pre-push: falla si el esquema no es válido o si `.env.example` no está regenerado.
- Llamar a `./env.sh check` antes de arrancar los servicios en el servidor.
- `./env.sh version` avisa si la copia de `vendor/wizard/` no coincide con su manifiesto.

## Desarrollo

```bash
tests/run.sh                    # ShellCheck y toda la batería de bats
tests/run.sh tests/schema.bats  # un solo fichero
```

Hacen falta [ShellCheck](https://www.shellcheck.net/) y [bats-core](https://github.com/bats-core/bats-core) 1.10 o posterior. Solo para desarrollar: nunca en el servidor.

## Documentación

- [`docs/schema.md`](docs/schema.md): referencia de `.env.schema`, de los ficheros de papeles y de `.env.example`.
- [`docs/step-contract.md`](docs/step-contract.md): contrato de un paso, API, ciclo de una ejecución y línea de órdenes.
- [`docs/modules.md`](docs/modules.md): los módulos, sus papeles, ajustes y funciones de ayuda.
- [`docs/decisions.md`](docs/decisions.md): decisiones de diseño tomadas durante la construcción.
- [`CHANGELOG.md`](CHANGELOG.md): cambios por versión.

## Licencia

EUPL 1.2. Cada fichero fuente lleva `SPDX-License-Identifier: EUPL-1.2`.
