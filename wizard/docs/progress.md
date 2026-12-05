# Progreso

Estado de la construcción de wizard, iteración a iteración. Se actualiza al terminar cada una y se borra con la última (`build-prompt.md`, parte B).

| Iteración | Versión | Estado |
|---|---|---|
| 1 · Esquema, `.env` y secretos | 0.1.0 | Hecha (2026-12-04) |
| 2 · Pasos, ciclo y línea de órdenes | 0.2.0 | Hecha (2026-12-04) |
| 3 · Módulos sin PKI | 0.3.0 | Hecha (2026-12-04) |
| 4 · PKI y TLS | 0.4.0 | Hecha (2026-12-04) |
| 5 · Let's Encrypt, mTLS, almacenes de Java y GPU | 0.5.0 | Hecha (2026-12-04) |
| 5.1 · `wizard_follows` | 0.5.1 | Hecha (2026-12-04) |
| 6a · Paridad con SensIA | 0.6.0 | Hecha (2026-12-05) |
| 6b · Paridad con Plusvalía | 0.6.1 | Pendiente |
| 7 · Paridad con Minerva y cierre | 1.0.0-rc.1 | Pendiente |

## Historial de git

Las iteraciones 1 a 5 se hicieron sobre un árbol sin commits. Los commits se hicieron al terminar la 5, a petición de Luis, por piezas y no por iteración: cada fichero entra con su versión 0.5.0, así que separarlos por iteración habría sido ficticio. Las secciones «Commits propuestos» de cada iteración quedan como historia.

- `main`: `chore: set up the monorepo and move the wizard samples to docs/research`.
- `feat/wizard-1-5-core-modules`, desde `main`, sin fusionar: el núcleo; `install.sh` y la plantilla; `domain`, `mail`, `compose` y `observability`; `pki` y `tls`; `letsencrypt`; `mtls` y `java-keystore`; `gpu`; la demo; y la documentación.
- Cada commit de la rama pasa `tests/run.sh` por sí solo (comprobado sobre una copia del árbol de cada commit).
- Autor: Luis González Martínez, con el correo sin respuesta de GitHub (`gonzalezmartinezluis@users.noreply.github.com`). Cada commit lleva `Co-Authored-By` de Claude.

Desde la iteración 5.1 vale de nuevo la regla de la parte B: una rama por iteración, desde `main` (o desde esta rama, mientras no se fusione).

- `feat/wizard-5.1-follows`, desde `feat/wizard-1-5-core-modules`, sin fusionar ni subir: cuatro commits (abajo), cada uno con `tests/run.sh` pasado sobre su propio árbol.
- `feat/wizard-6a-parity-sensia`, desde `feat/wizard-5.1-follows`, sin fusionar ni subir: cinco commits (abajo).

## Iteración 6a · Paridad con SensIA (0.6.0)

En la misma conversación en la que Luis dio por probada la 5.1. A petición suya, la 6 se divide en 6a (SensIA) y 6b (Plusvalía) (D70).

### Hecho

- **Núcleo**: `ENV` es un nombre válido (D66, elegido por Luis). Era lo único de wizard que impedía la paridad.
- **`examples/parity-sensia/`**: `env.sh` con los ajustes que reproducen carpetas y nombres del original; `.env.schema` con las 37 variables en el orden de `escribir_env`; `.env.example` generado; pasos propios `internal-certs`, `admin`, `tracing` y `reload`; `docker-compose.yml` de pega con todas las variables; respuestas `typical.env` y `mtls-oauth2.env`; `README.md`.
- **Pruebas**: `tests/parity-sensia.bats` (12) y una en `tests/schema.bats` (`ENV`).
- **Documentación**: `docs/parity.md` (nuevo: pasos, ajustes, variables, secretos, correo y ficheros, con cada diferencia), `docs/decisions.md` (D66 a D70), `docs/schema.md` y `build-prompt.md` (A5 y la parte B), `README.md`, `CHANGELOG.md` y `VERSION`.

### Criterios de «hecho cuando»

La parte C pide, por ejemplo: mismas preguntas y decisiones, mismos ficheros en disco, mismas variables y nombres, sus pruebas y su sección de `docs/parity.md`.

| Criterio | Dónde se prueba |
|---|---|
| Mismas variables, nombres y orden | «the .env has the variables of the original…»: saca las 37 claves de `escribir_env` del `env.sh` original y las compara, en orden, con el `.env` |
| Mismos ficheros en disco, con sus permisos | «the files of the original…»: las 15 rutas de la PKI, modos, grupo, sujetos de las CA, CA interna en `ws/`, `ner/` y `app/`, nombres alternativos y uso de los certificados del gRPC, alias `jetty` del keystore y truststore con solo la CA de clientes |
| Instalación típica | «typical installation, without questions»: cada valor, formato de cada secreto, `.env` con 640, sin secretos en la salida, `check` |
| Variante más distinta | «the variant with mTLS, OAuth2 and observability»: puertos, huella en `AUTH_CERT_WHITELIST`, `.p12` y su contraseña (600), OAuth2 de Microsoft 365, perfil `obs` y trazas |
| Mismas decisiones | Regenerar solo los tres tokens del original; `./env.sh observability` rehace las trazas; `./env.sh tls` rehace el keystore y recarga nginx y `backend-ws`; `renew` sin nada que caduque no toca nada |
| Compose y esquema con las mismas variables | «the compose file and the schema use the same variables» |
| Mejoras sobre el original | Una segunda ejecución mantiene certificados internos, almacenes y secretos (el original reemite los internos y rehace los almacenes) |

Total: 455 pruebas (13 nuevas); ShellCheck sin avisos en 66 ficheros.

### Pendiente de esta iteración

1. **Confirmadas por Luis** (dejó la decisión en el estándar de la industria): D67 (PKI dentro del ejemplo), D68 (`fullchain.pem` y `privkey.pem` en todos los modos), D69 (`SMTP_SECURE` enlazado a `MAIL_TLS`, con la pregunta de STARTTLS en relay) y D70 (división de la 6).
3. **El repositorio se llama `devkit`** (`~/Projects/devkit`). El commit del renombrado está en `main` (`1bca98a`) y en esta rama (`64a85b7`, el mismo cambio). Falta subirlo a GitHub: `gh repo create devkit` falló porque ya hay un `devkit` en la cuenta de Luis.
2. Sigue pendiente lo de iteraciones anteriores: la imagen de certbot contra Docker Hub, la demo con Docker real y bash 4.4.

### Cambios hechos en `build-prompt.md`

- A5: `ENV` sí es un nombre válido (D66).
- Parte B: la iteración 6 dividida en 6a y 6b (D70).

### Dónde se han pasado las pruebas

En la máquina virtual que trabaja sobre tu carpeta, sobre la carpeta misma (bash 5.1.16, OpenSSL 3.0.2, sin root ni Docker), con **ShellCheck 0.11.0** (`pip install --user shellcheck-py`) y **bats-core 1.13.0** (`npm install --prefix ~/.npm-tools bats`), en dos tandas: `demo`, `java-keystore`, `mtls`, `pki`, `tls` y `parity-sensia` en una (73 pruebas), el resto en otra (382). Una prueba se salta, como en la iteración 5 (D52).

Los árboles de los commits 1 y 2 no se han pasado por separado: solo les falta documentación, `VERSION` y `CHANGELOG.md`, y ninguna prueba lee esos ficheros (las que usan `VERSION` lo comparan consigo mismo; `install.bats` escribe su propio `CHANGELOG.md`).

### Cómo probarlo

```bash
cd wizard
tests/run.sh tests/parity-sensia.bats tests/schema.bats
cd examples/parity-sensia
./env.sh --answers answers/typical.env      # hace falta Docker
./env.sh check
./env.sh --answers answers/mtls-oauth2.env  # la variante: mTLS, OAuth2 y observabilidad
ls -l pki pki/ws pki/clientes
rm -rf .env .env.bak.* pki
```

### Commits

En `feat/wizard-6a-parity-sensia`:

1. `feat(wizard): accept ENV as a variable name`: `lib/core/schema.sh`, `tests/schema.bats`, `docs/schema.md`.
2. `feat(wizard): add the parity example for SensIA`: `examples/parity-sensia/` y `tests/parity-sensia.bats`.
3. `docs(wizard): document the parity with SensIA and release 0.6.0`: `docs/parity.md`, `docs/decisions.md`, `docs/build-prompt.md`, `docs/progress.md`, `README.md`, `CHANGELOG.md` y `VERSION`.
4. `docs: rename the repository to devkit` (de Luis; también en `main`).
5. `docs(wizard): record the confirmation of D67 to D70 and the name devkit`.

## Iteración 5.1 · `wizard_follows` (0.5.1)

En una conversación nueva, sobre `feat/wizard-1-5-core-modules`. Luis confirmó D53 a D62 y los cambios de la iteración 5 en `build-prompt.md`, y eligió la opción 2 de la pregunta abierta.

### Hecho

- **Núcleo**: `wizard_follows PASO…` en `lib/core/steps.sh` (declaración y `_wizard_steps_add_followers`); en `lib/core/runner.sh`, la ejecución parcial añade los pasos tras cargarlos y avisa de cada uno después de la cabecera (`_wizard_runner_followers_notice`); la ayuda lo dice en la línea de `./env.sh <paso>…` (D64).
- **Módulos**: `letsencrypt` declara `wizard_follows tls`; `java-keystore`, `wizard_follows tls letsencrypt mtls`. `tls_check` propone `./env.sh tls` también con Let's Encrypt, y la nota del certificado de pruebas, `./env.sh letsencrypt` (D65).
- **Demo**: `setup/reload.sh` sigue a `tls` y `letsencrypt`, para que `./env.sh tls` recargue el proxy (D65). `env.sh` sigue con 14 líneas.
- **Pruebas**: dos nuevas en `tests/steps.bats` y una en `tests/letsencrypt.bats`, `tests/java-keystore.bats` y `tests/demo.bats`; `wizard_follows` fuera de un fichero de paso; ajustadas la de `check` de `java-keystore` y la del modo guardado de `tls` (D65).
- **Documentación**: `build-prompt.md` (A6, A7, A9, A13 y la iteración 5.1 en la parte B), `docs/step-contract.md`, `docs/modules.md`, `docs/decisions.md` (D64, D65 y una línea en D59), `README.md`, `templates/project/README.snippet.md`, `examples/demo/README.md`, `CHANGELOG.md` y `VERSION`.

### Criterios de «hecho cuando»

| Criterio | Dónde se prueba |
|---|---|
| Transitiva | `tests/steps.bats`: «wizard_follows: a partial run also runs the steps that follow a requested one, transitively…» (`alpha` añade `beta`, que añade `gamma`, que añade `epsilon`), con todas las fases en el orden de `wizard_steps` y los `check` de todos |
| Ignorada sin el paso | La misma: `gamma` sigue también a `not-listed`, que no está en la lista, sin error |
| En un solo sentido; nada que añadir | La misma: `./env.sh gamma` no añade `beta`; `./env.sh delta` no añade nada ni avisa |
| Sin efecto en la ejecución completa | «wizard_follows: the order is that of wizard_steps…»: cada paso una vez, en su orden, sin aviso |
| El aviso | Las dos: uno por paso añadido, antes de cualquier fase, con todos los pasos de los que depende (««alpha» y «gamma»») y con o sin título |
| `./env.sh tls` con Let's Encrypt pide el certificado | `tests/letsencrypt.bats`: «./env.sh tls choosing Let's Encrypt asks for the certificate…» (certbot una vez, par instalado, `check` pasa; de vuelta al autofirmado no llama a certbot; `./env.sh letsencrypt` no añade `tls`); `tests/demo.bats`: lo mismo en la demo, con la recarga del proxy |
| `./env.sh tls` rehace el keystore | `tests/java-keystore.bats`: «./env.sh tls rebuilds the keystore, and ./env.sh mtls the truststore…» (keystore con el certificado nuevo, truststore igual, `check` pasa; `mtls` no se añade; `./env.sh mtls` con otra CA rehace el truststore y mantiene el keystore) |

Total: 442 pruebas (5 nuevas); ShellCheck sin avisos en 60 ficheros.

### Pendiente de esta iteración

1. **Confirmadas por Luis**: D64 (sin orden implícito, `preflight` de los añadidos, texto del aviso) y D65 (mensajes de `tls_check` y de la nota de pruebas; `reload` de la demo y del ejemplo con `wizard_follows`).
2. Sigue pendiente lo de la iteración 5: la imagen de certbot contra Docker Hub antes de la 1.0 y una pasada de la demo con Docker real (Luis la hará).
3. El documento del proyecto en claude.ai (`claude/wizard-build-prompt.md`) era la especificación inicial, sin los cambios desde la iteración 1: se ha sustituido por este `build-prompt.md`.

### Cambios hechos en `build-prompt.md`

- A6: `wizard_follows` entre las declaraciones, con su definición.
- A7, paso 3: el `preflight` de los pasos que añade `wizard_follows`.
- A9: la línea de `./env.sh <paso>…` y la regla de la ejecución parcial, con el aviso.
- A13: `tls` (qué propone `check`), `letsencrypt` y `java-keystore` (a quién siguen) y «Recarga tras renovar».
- Parte B: la iteración 5.1.

### Dónde se han pasado las pruebas

En la máquina virtual que trabaja sobre tu carpeta, sobre la carpeta misma (bash 5.1.16, OpenSSL 3.0.2, OpenJDK con `keytool`, sin root ni Docker), con **ShellCheck 0.11.0** (`pip install --user shellcheck-py`) y **bats-core 1.13.0** (`npm install --prefix ~/.npm-tools bats`; npm da ahora la 1.13.0), en dos tandas: `demo`, `java-keystore`, `mtls`, `pki` y `tls` en una, el resto en otra. Una prueba se salta, como en la iteración 5 (D52). Cada commit se ha probado sobre una copia de su propio árbol (`git checkout-index`), en las mismas dos tandas.

### Cómo probarlo

```bash
cd wizard
tests/run.sh tests/steps.bats tests/letsencrypt.bats tests/java-keystore.bats tests/demo.bats
cd examples/demo
./env.sh --answers answers/typical.env    # hace falta Docker
./env.sh tls                              # avisa: se añaden letsencrypt y reload
./env.sh help
rm -rf .env .env.bak.* pki
```

### Commits

En `feat/wizard-5.1-follows`:

1. `feat(wizard): add wizard_follows to run the steps that depend on a requested one`: núcleo y `tests/steps.bats`.
2. `feat(wizard): make letsencrypt, java-keystore and the demo's reload follow tls`: módulos, demo y sus pruebas.
3. `docs(wizard): document wizard_follows and release 0.5.1`: documentación, `CHANGELOG.md` y `VERSION`.
4. `docs(wizard): record the confirmation of D64 and D65`.

## Iteración 5 · Let's Encrypt, mTLS, almacenes de Java y GPU (0.5.0)

En una conversación nueva, sobre el mismo árbol sin commits de las iteraciones 1 a 4.

### Hecho

- **Módulos** en `lib/modules/`, cada uno con su `.sh` y su `.roles` (A13; detalles en D53 a D62):
  - `letsencrypt`: certbot en un contenedor efímero con la imagen fijada por resumen; webroot si el proxy está en marcha, puerto de `PORT_HTTP` si no; descarta el certificado de pruebas al pedir el real; lee el par con un contenedor sin red ni capacidades; lo instala solo si ha cambiado (`tls_install`, que marca `tls-cert`); `renew` y `check` (aviso de certificado de pruebas).
  - `mtls`: CA de clientes (siempre, y nunca la de `tls`), certificado de cliente con su `.p12` y su contraseña aparte, reutilización tras preguntar, lista de huellas, CA adicional del organismo y puerto en `127.0.0.1` al desactivar.
  - `java-keystore`: keystore y truststore PKCS12; truststore con `openssl pkcs12 -jdktrust` o con `keytool`; solo se rehacen si cambia su origen (`<almacén>.source`) o no se abren con su contraseña; `renew` rehace el keystore con `tls-cert`; marca `java-keystore`.
  - `gpu`: `gpu_detect`, `gpu_has_nvidia`, propuesta con lo elegido antes o lo detectado, rechazos y avisos de A13, grupos `video` y `render` con `getent`.
- **Otros cambios**: `compose_run` (D58); `tls_check` compara el modo guardado con el origen del certificado (D59); `_tls_mode`, interna, para los módulos que dependen del modo elegido.
- **Recarga tras renovar**: el ejemplo de A13 en `docs/modules.md` (proxy y servicio Java), y una versión en la demo (`examples/demo/setup/reload.sh`).
- **Pruebas**: `tests/letsencrypt.bats` (15), `tests/mtls.bats` (8), `tests/java-keystore.bats` (9), `tests/gpu.bats` (6), y una más en `demo.bats`, `compose.bats` y `tls.bats`. Auxiliares nuevos: `docker` falso ampliado (`run`, `volume ls`, `compose config`, `info --format`), `tests/fixtures/wrap-openssl.bash`, `tests/fixtures/fake-keytool.bash`, `wrap_openssl`, `fake_keytool` y `tools_path` (D63).
- **Demo**: usa `letsencrypt` y el paso propio `reload`; su compose de pega sirve el volumen `acme-webroot`. `env.sh` sigue con 14 líneas.
- **Documentación**: `docs/modules.md` (los cuatro módulos, `compose_run` y la recarga), `README.md` (estado, requisitos, módulos, renovación), `templates/project/README.snippet.md` (Let's Encrypt, renovación y entrega del `.p12`), `CHANGELOG.md`, `VERSION`, decisiones D53 a D63.

### Criterios de «hecho cuando»

| Criterio | Dónde se prueba |
|---|---|
| Casos de `sample-minerva/ci/prueba-certbot.sh:83-89`, adaptados: emisión por webroot | `tests/letsencrypt.bats`: «issue by webroot with the proxy running…» (orden exacta de certbot, volumen por etiquetas, lectura sin red ni capacidades) |
| … emisión por puerto | «issue through the port of PORT_HTTP when the proxy is stopped» (`-p 10.0.0.5:8080:80` y aviso del 80) |
| … fallo de Let's Encrypt | «Let's Encrypt fails: the certificate there was stays, and the .env is not written» |
| … renovación con certificado nuevo | «renew with a new certificate installs it, marks tls-cert…» (y por webroot con el proxy en marcha); `tests/demo.bats`: recarga el proxy |
| … renovación sin certificado nuevo | «renew without a new certificate changes nothing and reloads nothing» |
| … par incompleto que deja el anterior | «an incomplete pair leaves the previous one, when renewing and when installing» |
| El paso de pruebas a real descarta el de pruebas | «staging asks with --staging; then the real one discards the staging certificate» (`delete` antes de `certonly`, y `check` avisa del de pruebas) |
| mTLS genera el `.p12`, su contraseña y la huella | `tests/mtls.bats`: «on a new install…» (modos 600, el `.p12` se abre con su contraseña y lleva la CA, la contraseña va por el entorno) |
| La reutilización y la sustitución actualizan la lista | «the client certificate is reused after asking; replacing it swaps its fingerprint and keeps the others», «…the current CA for clients did not sign, or about to expire…» |
| Almacenes con `openssl` y, simulando su ausencia, con un `keytool` falso | `tests/java-keystore.bats`: «…made with openssl -jdktrust», «without -jdktrust, the truststore is made with keytool (here a fake one)…», «without -jdktrust nor keytool, it stops…»; y con el `keytool` real si lo hay |
| `renew` reconstruye el keystore solo si cambió el certificado | «renew rebuilds the keystore only if the certificate changed» |
| `gpu_detect` devuelve cada caso con un directorio de dispositivos de prueba | `tests/gpu.bats`: «gpu_detect returns each case…» (cpu, vulkan, rocm, nvidia; `nvidia-smi` sin runtime, runtime sin `nvidia-smi`, `nvidia-smi` que falla) |
| Además: correo y entorno de pruebas sin enlazar y enlazados, volumen del webroot ausente o repetido, ajustes, bloqueo, requisitos de `letsencrypt`; mTLS desactivado y reactivado, CA adicional, `check`, ajustes y CA distinta de la de `tls`; almacenes que se mantienen o se rehacen (certificado, contraseña, CA), contraseñas vacías, `check` y ajustes; GPU con propuestas, rechazos, grupos y `check`; `letsencrypt` y `gpu` solo con las herramientas de A2 | Las cuatro baterías nuevas |

Total: 437 pruebas (41 nuevas); ShellCheck sin avisos en 60 ficheros.

### Pendiente de esta iteración

1. **Commits**: hechos después, en `feat/wizard-1-5-core-modules` (ver «Historial de git»); la propuesta de abajo queda como historia.
2. **Pregunta abierta: ejecuciones parciales y pasos que dependen de otro.** Resuelta por Luis: opción 2, `wizard_follows` (iteración 5.1, D64).
3. **Confirmadas por Luis**: `compose_run` público (D58); `tls_check` del modo guardado (D59); la CA de clientes siempre, y nunca la de `tls` (D60); `<almacén>.source` (D61); `getent` en `gpu`, fuera de A2.1 (D62); la cabecera de «Let's Encrypt» con «No hace falta» cuando no se usa (D53).
4. **Imagen de certbot**: la del resumen de los samples (v5.8.0 el 30/11/2026). No se ha comprobado ahora contra Docker Hub; conviene revisarla antes de la 1.0.
5. **Docker real**: sigue pendiente pasar la demo una vez con Docker (`./env.sh --answers answers/typical.env` y `./env.sh check`). Let's Encrypt de verdad solo se puede probar en un servidor con dominio público; con el entorno de pruebas basta.

### Pregunta abierta para la iteración 6 (resuelta: opción 2, iteración 5.1)

**Una ejecución parcial no ejecuta los pasos que dependen del pedido.** `./env.sh tls` puede cambiar el certificado, pero no ejecuta `letsencrypt` (si se elige Let's Encrypt) ni `java-keystore` (que tendría que rehacer el keystore). Hoy `check` lo detecta al final y dice qué ejecutar (`./env.sh tls letsencrypt`, `./env.sh java-keystore`), y el `.env` ya está guardado. Opciones:

1. Dejarlo así: lo explica `check`.
2. Una declaración nueva, `wizard_follows PASO…`: si en una ejecución parcial se pide alguno de esos pasos, este se ejecuta también. `letsencrypt` declararía `wizard_follows tls`, y `java-keystore`, `wizard_follows tls letsencrypt mtls`. Cambia A6.
3. Que una ejecución parcial añada sola los pasos que van después (`wizard_after`) y necesitan (`wizard_requires`) uno pedido. Sin API nueva, pero arrastra de más: `./env.sh pki` preguntaría por mTLS.

Recomendación: la 2. Afecta a la paridad con SensIA (iteración 6), donde `./env.sh tls` es lo natural para cambiar el certificado.

### Cambios hechos en `build-prompt.md` (confirmados por Luis)

- A13, `compose`: `compose_run` (D58).
- A13, `tls`: `check` compara el modo guardado con el certificado instalado (D59).
- A13, `letsencrypt`: valores por defecto de los volúmenes (D54); el bloqueo es el de la ejecución (D56).
- A13, `mtls`: CA de clientes distinta de la de `tls` y creada aunque mTLS esté desactivado; reutilizar tras preguntar si no caduca pronto; nombre de la CA adicional; claves de respuesta (D60).
- A13, `java-keystore`: `WIZARD_JAVA_TRUSTSTORE_CAS` son nombres de CA; `<almacén>.source`; marca `java-keystore` (D61).
- A13, `gpu`: los grupos se leen con `getent` (D62).
- A13, «Recarga tras renovar»: `java-keystore` y `compose_run`.

### Dónde se han pasado las pruebas

En tu carpeta siguen sin estar ShellCheck ni bats. `tests/run.sh` se ha ejecutado en el entorno de trabajo de Claude (Linux, bash 5.2.21, OpenSSL 3.0.13, OpenJDK 21 con `keytool`, git 2.43.0), con **bats-core 1.11.1** (npm) y **ShellCheck 0.11.0** (pip, `shellcheck-py`), sobre una copia del árbol: antes de empezar, la copia y tu carpeta tenían la misma suma SHA-256 en los 111 ficheros. Ese OpenSSL no tiene `-jdktrust`; los dos caminos del truststore se prueban con `wrap-openssl.bash` (D63), y la prueba con el `keytool` real se ha ejecutado, no saltado. Como en la iteración 4, el entorno ejecuta como root y las pruebas de la PKI pasan por `pki_test_group`.

Cada estado intermedio de la propuesta de commits se ha montado aparte sobre la copia original y ha pasado `tests/run.sh` entero.

Al terminar, los ficheros nuevos y cambiados se han escrito en tu carpeta (los `.env.schema`, con el shell de tu equipo), y se han vuelto a comparar sumas y bits de ejecución.

Después, en la misma conversación, se instalaron ShellCheck 0.11.0 (pip) y bats-core 1.11.1 (npm) en la máquina virtual que trabaja sobre tu carpeta, y la batería se pasó allí, sobre la carpeta misma (bash 5.1.16, OpenSSL 3.0.2, sin root ni Docker), en dos tandas: esa máquina corta los procesos al terminar cada orden. Destapó una prueba que suponía que `/` es del grupo root, y allí es de `nogroup`; está corregida (D52) y allí se salta. Esa instalación dura lo que la sesión: cada conversación tiene que volver a hacerla (`pip install --user shellcheck-py` y `npm install --prefix ~/.npm-tools bats`), pero ya no hace falta la copia de ida y vuelta.

### Cómo probarlo

```bash
cd wizard
tests/run.sh
tests/run.sh tests/letsencrypt.bats tests/mtls.bats tests/java-keystore.bats tests/gpu.bats
cd examples/demo
./env.sh help                             # ahora con letsencrypt y reload
./env.sh --answers answers/typical.env    # hace falta Docker
./env.sh tls                              # el menú ofrece Let's Encrypt
./env.sh renew
./env.sh check
rm -rf .env .env.bak.* pki
```

### Commits propuestos

Con las iteraciones 1 a 4 ya en `main` (o en su rama):

```bash
git switch -c feat/wizard-5-letsencrypt-mtls-java-gpu

git add wizard/lib/modules/compose.sh wizard/lib/modules/tls.sh \
  wizard/tests/compose.bats wizard/tests/tls.bats
git commit -m "feat(wizard): add compose_run and check the stored tls mode against the certificate"

git add wizard/lib/modules/letsencrypt.sh wizard/lib/modules/letsencrypt.roles \
  wizard/tests/letsencrypt.bats wizard/tests/fixtures/fake-docker.bash wizard/tests/test_helper.bash
git commit -m "feat(wizard): add the letsencrypt module"

git add wizard/lib/modules/mtls.sh wizard/lib/modules/mtls.roles \
  wizard/lib/modules/java-keystore.sh wizard/lib/modules/java-keystore.roles \
  wizard/tests/mtls.bats wizard/tests/java-keystore.bats \
  wizard/tests/fixtures/wrap-openssl.bash wizard/tests/fixtures/fake-keytool.bash
git commit -m "feat(wizard): add the mtls and java-keystore modules"

git add wizard/lib/modules/gpu.sh wizard/lib/modules/gpu.roles wizard/tests/gpu.bats
git commit -m "feat(wizard): add the gpu module"

git add wizard/examples/demo wizard/tests/demo.bats
git commit -m "feat(wizard): use letsencrypt and a reload step in the demo project"

git add wizard/README.md wizard/CHANGELOG.md wizard/VERSION wizard/docs \
  wizard/templates/project/README.snippet.md
git commit -m "docs(wizard): document the modules, decisions and progress of 0.5.0"
```

Cada commit pasa `tests/run.sh` por sí solo (comprobado, ver arriba). Si las cinco iteraciones van juntas, basta añadir estos seis commits detrás de los de la iteración 4.

## Iteración 4 · PKI y TLS (0.4.0)

En una conversación nueva, sobre el mismo árbol sin commits de las iteraciones 1 a 3.

### Hecho

- **Módulos** en `lib/modules/`: `pki` y `tls`, cada uno con su `.sh` y su `.roles` (A12, A13; detalles en D39 a D51).
  - `pki`: estructura con modos y grupo, comprobación del grupo de root y de la pertenencia de quien instala, PKI dentro del proyecto solo si git la ignora, copias en `.backup/<fecha>/` con rotación, y las funciones de A13 más `pki_path`, `pki_is_current` y `pki_install_files` (D40). Su `check` vigila permisos, grupo y la caducidad de todos los certificados de la carpeta.
  - `tls`: autofirmado y propio, con el modo actual por defecto y el fichero de origen; Let's Encrypt solo en el menú si su paso está en la lista. `renew` del autofirmado y `tls-cert`. Función `tls_install` para la 0.5.0.
- **Pruebas**: `tests/pki.bats` (15) y `tests/tls.bats` (12), con `openssl` real y claves de 2048 bits. En `tests/test_helper.bash`: `pki_test_group`, `mode_of`, `fingerprint_of`, `make_ca`, `make_cert` y `newest_backup` (D52). `tests/demo.bats`, ampliado.
- **Demo**: usa `pki` y `tls`, con la PKI dentro de la demo (`pki/`, ignorada por su `.gitignore`). `env.sh` tiene 14 líneas.
- **Documentación**: `docs/modules.md` (`pki` y `tls`), `README.md` (módulos y renovación con cron), `templates/project/README.snippet.md` (grupo y carpeta de la PKI, certificado HTTPS, importar la CA interna, renovación y copias), `CHANGELOG.md`, `VERSION`, decisiones D39 a D52.

### Criterios de «hecho cuando»

| Criterio | Dónde se prueba |
|---|---|
| La CA se crea una vez y se reutiliza | `tests/pki.bats`: «the CA is created once and reused»; `tests/tls.bats`: el autofirmado de otro dominio reutiliza la CA |
| `pki_issue` mantiene un certificado válido y lo reemite si cambia el SAN, la CA o le queda poco | `tests/pki.bats`: SAN, CN, uso, otra CA, CA nueva con el mismo nombre, `WIZARD_PKI_RENEW_DAYS` y `--force`; el SAN reordenado no reemite |
| Un certificado propio caducado, con clave ajena o con contraseña se rechaza y vuelve al menú | `tests/tls.bats`: los tres casos seguidos, el menú cuatro veces y nada escrito; sin preguntas, el error se acumula y no cambia nada |
| Permisos y grupo de A13 | `tests/pki.bats` (raíz, `ca/`, `public/`, `clients/`, carpeta de servicio y privada, y sus ficheros), `tests/tls.bats` (certificado, clave y origen) |
| Lo sustituido queda en `.backup/` | `tests/pki.bats` (ruta dentro de la PKI, 700, rotación con `WIZARD_BACKUPS`, sin copias con 0), `tests/tls.bats` (otro dominio, de propio a autofirmado, `renew`) |
| Cancelar en el resumen no crea ni la carpeta de la PKI | `tests/pki.bats` («n» en «¿Guardar?» y `--dry-run`), `tests/tls.bats` |
| `check` avisa de la caducidad próxima | `tests/pki.bats` (aviso y error con lo caducado; las copias no cuentan), `tests/tls.bats` |
| Además: grupo de root, git, `pki_validate_pair` (cada error y aviso, sin enseñar la contraseña), huella, días, `pki_publish_ca`, funciones fuera de `apply`, argumentos erróneos, CA incompleta o dañada, ajustes erróneos, origen sin `TLS_MODE` enlazado, Let's Encrypt en el menú y `tls_install`, `check` y `renew` de `tls`, orden de los pasos, solo con las herramientas de A2 | `tests/pki.bats`, `tests/tls.bats` |

Total: 396 pruebas (27 nuevas); ShellCheck sin avisos en 49 ficheros.

### Pendiente de esta iteración

1. **Commits**: ninguno; propuesta abajo.
2. **bash 4.4**: verificado por Luis (vale también para las iteraciones 1 a 3).
3. **OpenSSL 1.1.1** (el de RHEL 8): verificado por Luis.
4. **`docs/modules.md`**: el ejemplo de «Recarga tras renovar» llega con la iteración 5, con `letsencrypt`.
5. **Confirmadas por Luis**: `pki_issue` con `--cert` y `--key`, y las funciones `pki_path`, `pki_is_current`, `pki_install_files` y `tls_install` (D39, D40); copias de la PKI con `WIZARD_BACKUPS` (D44); la caducidad, solo en `pki_check` (D47).
6. **Docker real**: sigue pendiente, como desde la iteración 3, pasar la demo una vez en el equipo de Luis con Docker (`./env.sh --answers answers/typical.env` y `./env.sh check`).

### Cambios hechos en `build-prompt.md`

- A12: las copias de la PKI se conservan según `WIZARD_BACKUPS` (D44).
- A13, `pki`: `pki_path`, `pki_issue` con `--cert` y `--key` y su `REPLY`, `pki_is_current` y `pki_install_files` (D39, D40).
- A13, `tls`: nombre del fichero de origen (D48); requiere `domain` y `pki`; la caducidad la comprueba `pki_check` (D47); `tls_install` (D40).

### Dónde se han pasado las pruebas

En tu carpeta no hay ShellCheck ni bats. `tests/run.sh` se ha ejecutado en el entorno de trabajo de Claude (Linux, bash 5.2.21, OpenSSL 3.0.13, git 2.43.0) sobre una copia del árbol: antes de empezar, la copia y tu carpeta tenían la misma suma SHA-256 de los 104 ficheros; al terminar, los ficheros nuevos y cambiados se han escrito en tu carpeta y se ha vuelto a comparar. Herramientas reales: **bats-core 1.11.1** (npm) y **ShellCheck 0.11.0** (pip, `shellcheck-py`). Ese entorno ejecuta como root, así que las pruebas de la PKI han pasado por `pki_test_group` (D52); en tu equipo, sin root, siguen el camino normal.

Para la próxima iteración, al escribir en la carpeta de Luis:

- La herramienta de copia remota rechaza `.env.schema` («Writing to .env. is not permitted»), aunque admitió `.env.example`. Esos ficheros se escriben o editan con el shell de su equipo y después se compara la suma con la copia de trabajo. Afecta sobre todo a las iteraciones 6 y 7, que crean varios.
- Al sobrescribir un fichero con esa herramienta se pierde el bit de ejecución: después de copiar hay que comparar los modos y restaurarlos (`chmod u+x`).
- La máquina virtual que trabaja sobre su carpeta no tiene Docker: allí la demo no carga sus pasos (`compose` necesita `docker`). Las pruebas usan el `docker` falso y no lo necesitan.

### Cómo probarlo

```bash
cd wizard
tests/run.sh
tests/run.sh tests/pki.bats tests/tls.bats
cd examples/demo
./env.sh --answers answers/typical.env    # hace falta Docker
ls -l pki pki/public
./env.sh tls                              # solo el certificado; prueba «custom» con un par malo
./env.sh renew
./env.sh check
rm -rf .env .env.bak.* pki                # la demo no versiona su .env ni su PKI
```

### Commits propuestos

Con las iteraciones 1 a 3 ya en `main` (o en su rama):

```bash
git switch -c feat/wizard-4-pki-tls

git add wizard/lib/modules/pki.sh wizard/lib/modules/pki.roles \
  wizard/lib/modules/tls.sh wizard/lib/modules/tls.roles \
  wizard/tests/pki.bats wizard/tests/tls.bats wizard/tests/test_helper.bash wizard/VERSION
git commit -m "feat(wizard): add the pki and tls modules"

git add wizard/examples/demo wizard/tests/demo.bats
git commit -m "feat(wizard): use pki and tls in the demo project"

git add wizard/README.md wizard/CHANGELOG.md wizard/docs wizard/templates/project/README.snippet.md
git commit -m "docs(wizard): document pki, tls, renewal and the decisions of 0.4.0"
```

Cada commit pasa `tests/run.sh` por sí solo. Si las cuatro iteraciones van juntas, basta añadir estos tres commits detrás de los de la iteración 3.

## Iteración 3 · Módulos sin PKI (0.3.0)

En una conversación nueva, sobre el mismo árbol sin commits de las iteraciones 1 y 2.

### Hecho

- **Pregunta abierta de la iteración 2**: opción 1, elegida por Luis. `wizard_ask --options LISTA` (D31).
- **Módulos** en `lib/modules/`, cada uno con su `.sh` y su `.roles`: `domain`, `mail`, `compose` y `observability` (A13; detalles en D34 a D37).
- **Pruebas**: `tests/domain.bats`, `tests/mail.bats`, `tests/compose.bats`, `tests/observability.bats`, `docker` falso en `tests/fixtures/fake-docker.bash` y `fake_docker` en `tests/test_helper.bash` (D38). En `tests/ask.bats`, `--options`; en `tests/cli.bats`, la prueba de que `core/` no nombra ningún papel ni ajuste de los módulos se alimenta ahora de `lib/modules/`.
- **Demo**: usa los cuatro módulos, con nombres propios en doce papeles (`SITE_DOMAIN`, `SMTP_MODE`, `GRAFANA_ADMIN_PASSWORD`…), no enlaza OAuth2 y trae un `docker-compose.yml` de pega. Sigue con 12 líneas en `env.sh`.
- **Documentación**: `docs/modules.md` (nuevo), `README.md`, `docs/step-contract.md` (`--options`, lo que un módulo puede tener fuera de sus funciones), `CHANGELOG.md`, decisiones D31 a D38.

### Criterios de «hecho cuando»

| Criterio | Dónde se prueba |
|---|---|
| Cada rama del correo: cuatro modos | `tests/mail.bats`: `smtp` (y el 465), `relay` (con y sin `MAIL_TLS`), `oauth2`, `none` |
| Tres proveedores de OAuth2 | `tests/mail.bats`: Microsoft 365, Google Workspace, otro (con y sin `refresh_token`), y sin preguntas |
| Cambio de modo que limpia variables | `tests/mail.bats`: OAuth2 → SMTP → relay, puerto estándar y propio; y a `none` |
| Los perfiles se añaden y quitan sin tocar los demás | `tests/compose.bats`, `tests/observability.bats` |
| `compose_check` falla con una variable del compose ausente del esquema y con una sin definir, con el `docker` falso | `tests/compose.bats` (también sin `config --variables`, leyendo el compose real) |
| `./env.sh mail` solo pregunta el correo | `tests/mail.bats`, `tests/demo.bats` |
| `mail` sobre tres proyectos (bloque de `scaffold` sin tocar, nombres de `sample-sensia/.env.example:45-62`, sin papeles de OAuth2), con los mismos valores estándar; al tercero no se le ofrece OAuth2 | `tests/mail.bats` |
| `examples/demo/` usa nombres propios en al menos tres papeles | `tests/demo.bats` |
| Además: `domain` (9), `observability` (9), `--options` (3), los cuatro módulos con solo las herramientas de A2 y `docker` | `tests/domain.bats`, `tests/observability.bats`, `tests/ask.bats`, `tests/compose.bats` |

Total: 369 pruebas (60 nuevas); ShellCheck sin avisos en 45 ficheros.

Comprobado también a mano contra Docker Compose real (v5.7.1, sin demonio: solo `config`): el formato de `config --variables` y el aviso «variable is not set» son los que leen el módulo y el `docker` falso, y la demo pasa `check`.

### Pendiente de esta iteración

1. **Commits**: ninguno; propuesta abajo.
2. **D33, confirmada por Luis**: `compose` lee del núcleo la lista de claves del esquema (`_WIZARD_VARS`, `_WIZARD_CODE`); pasará a función pública (`wizard_schema_keys`) solo si otro módulo la necesita.
3. **bash 4.4**: sigue sin verificar.
4. **`docs/modules.md`**: el ejemplo de «Recarga tras renovar» (A13) depende de `tls-cert` y llega con la iteración 5.
5. **Docker real con demonio**: las pruebas usan el `docker` falso; en tu equipo, con Docker en marcha, conviene pasar la demo una vez (`./env.sh --answers answers/typical.env` y `./env.sh check`).

### Cambios hechos en `build-prompt.md`

- A6: `wizard_ask` lleva `--options LIST` (D31, elegido por Luis).
- A6: un módulo puede dar valor por defecto a sus ajustes y condicionar una declaración a un ajuste fuera de sus funciones (D32). Lo necesitan los ajustes de A13 y el «con perfil, requiere `compose`» de `observability`.

### Dónde se han pasado las pruebas

En la carpeta de Luis no hay ShellCheck ni bats. `tests/run.sh` se ha ejecutado en el entorno de trabajo de Claude (Linux, bash 5.2.21) sobre una copia del árbol: antes de empezar, la copia y la carpeta tenían la misma suma SHA-256 de todos los ficheros; al terminar, los ficheros nuevos y cambiados se han escrito en la carpeta y se ha vuelto a comparar. Herramientas reales: **bats-core 1.11.1** (npm) y **ShellCheck 0.11.0** (pip, `shellcheck-py`).

### Cómo probarlo

```bash
cd wizard
tests/run.sh
tests/run.sh tests/mail.bats
cd examples/demo
./env.sh help
./env.sh                                  # asistente completo (hace falta Docker)
./env.sh mail                             # solo el correo
./env.sh --answers answers/typical.env    # sin preguntas
./env.sh check
./env.sh scaffold mail                    # el bloque de papeles de un módulo
rm -f .env .env.bak.*
```

### Commits propuestos

Con las iteraciones 1 y 2 ya en `main` (o en su rama, si aún no se ha fusionado):

```bash
git switch -c feat/wizard-3-modules

git add wizard/lib/core/steps.sh wizard/tests/ask.bats
git commit -m "feat(wizard): add --options to wizard_ask to limit an enum menu"

git add wizard/lib/modules wizard/tests/fixtures/fake-docker.bash wizard/tests/test_helper.bash \
  wizard/tests/domain.bats wizard/tests/mail.bats wizard/tests/compose.bats \
  wizard/tests/observability.bats wizard/tests/cli.bats wizard/VERSION
git commit -m "feat(wizard): add the domain, mail, compose and observability modules"

git add wizard/examples/demo wizard/tests/demo.bats
git commit -m "feat(wizard): use the four modules in the demo project"

git add wizard/README.md wizard/CHANGELOG.md wizard/docs
git commit -m "docs(wizard): document the modules, decisions and progress of 0.3.0"
```

Cada commit pasa `tests/run.sh` por sí solo. Si las tres iteraciones van juntas, basta añadir estos cuatro commits detrás de los de la rama `feat/wizard-1-2-core` propuesta en la iteración 2.

## Iteración 2 · Pasos, ciclo y línea de órdenes (0.2.0)

Hecha en la misma conversación que la 1, a petición de Luis, y sobre un árbol sin commits.

### Hecho

- **Núcleo**: `steps` (carga de pasos, declaraciones, API, paso `vars`), `runner` (ciclo de A7, trampas, bloqueo, `renew`), `files`, `cli` completo, migraciones (en `envfile`) y el resto de `check`.
- **API**: toda la de A6. **Opciones**: todas las de A9.
- **`install.sh`**, **`templates/project/`** (`env.sh`, `.env.schema`, `setup/four-eyes.sh`, `README.snippet.md`) y **`examples/demo/`** (paso `vars`, un paso propio, migraciones y un fichero de respuestas).
- **Documentación**: `docs/step-contract.md`, `README.md` ampliado, `CHANGELOG.md`, decisiones D19 a D30.

### Criterios de «hecho cuando»

| Criterio | Dónde se prueba |
|---|---|
| Nada se escribe antes de confirmar; «no» en «¿Guardar?» no cambia nada | `tests/runner.bats` |
| `--dry-run`, `--yes`, `--answers` (errores acumulados) y entrada sin terminal | `tests/runner.bats` |
| Una ejecución parcial reescribe el `.env` conservando lo demás | `tests/runner.bats`, `tests/demo.bats` |
| `--regenerate` y `@regenerate=never` | `tests/runner.bats`, `tests/demo.bats` |
| `wizard_renamed` y `wizard_retired` | `tests/migrations.bats` (8) |
| `@ask @type=enum(A, B, C)`: menú, y `D` rechazado al preguntar, en `--answers` y en `check`, sin código | `tests/ask.bats`, `tests/runner.bats`, `tests/check.bats` |
| `help` lista órdenes, opciones y pasos con su título | `tests/cli.bats`, `tests/demo.bats` |
| Un módulo de prueba funciona sin cambios con papeles enlazados a nombres distintos, con `--answers`, en `check` y con un papel opcional sin enlazar | `tests/module.bats` (9), con `tests/fixtures/modules/notify.*` |
| `scaffold` imprime un bloque que, pegado tal cual, pasa `check` | `tests/module.bats` |
| El `env.sh` de `examples/demo/` tiene menos de 15 líneas (tiene 12) | `tests/demo.bats` |
| Ningún fichero de `lib/core/` menciona `docker`, `compose`, `nginx`, `openssl x509` ni variables de módulos | `tests/cli.bats` |
| Además: API de A6 una a una, preguntas, ficheros, `install.sh`, trampas, bloqueo, `renew` | `tests/steps.bats` (19), `tests/ask.bats` (24), `tests/files.bats` (9), `tests/install.bats` (9), `tests/runner.bats` (38) |

Total con la iteración 1: 309 pruebas; ShellCheck sin avisos en 36 ficheros.

### Pendiente de esta iteración

1. **Commits**: ninguno; propuesta abajo.
2. **bash 4.4**: sigue sin verificar (ver iteración 1).
3. **`README.snippet.md`**: cubre lo que hay (primera instalación, por partes, sin preguntas, claves, copias, `check`). La preparación del grupo y de la carpeta de la PKI, la CA interna y la renovación se añaden con sus módulos (iteraciones 4 y 5).

### Cambios hechos en `build-prompt.md`

- A4: la plantilla trae `setup/four-eyes.sh`, no `setup/example.sh` (`example` es un nombre reservado: D19).
- A9: `wizard` se suma a los nombres que ningún paso puede usar.

### Pregunta abierta para la iteración 3 (resuelta: opción 1, D31)

**Menús de un módulo con opciones filtradas o con texto.** A13 pide que `mail` ofrezca un modo solo si el proyecto ha enlazado los papeles que necesita, y los samples enseñan cada opción con una explicación («Relay del organismo sin autenticación»). Con la API de A6, `wizard_ask MAIL_MODE` enseña siempre todos los valores del tipo, sin texto. Hay que elegir antes de escribir `mail`:

1. Añadir a `wizard_ask` una opción, por ejemplo `--options "none smtp"`, que limite el menú (los textos, como ayuda encima). Cambia la API pública.
2. No tocar la API: el módulo imprime su menú y usa `wizard_prompt` con un `enum` construido al vuelo, y luego `wizard_set`. Sin preguntas hay que duplicar la lógica.

Recomendación: la 1.

### Cómo probarlo

```bash
cd wizard
tests/run.sh
cd examples/demo
./env.sh help
./env.sh                                  # asistente completo
./env.sh reminders                        # solo ese paso
./env.sh --answers answers/typical.env    # sin preguntas
./env.sh check
rm -f .env .env.bak.*                     # la demo no versiona su .env
```

Un proyecto nuevo de cero: `wizard/install.sh /ruta/al/proyecto`.

### Commits propuestos

Con los de la iteración 1 ya hechos y fusionados en `main`:

```bash
git switch -c feat/wizard-2-steps-runner-cli

git add wizard/lib wizard/tests wizard/VERSION
git commit -m "feat(wizard): add steps, the run cycle, the full command line, migrations and renew"

git add wizard/install.sh wizard/templates wizard/examples
git commit -m "feat(wizard): add install.sh, the project template and the demo project"

git add wizard/README.md wizard/CHANGELOG.md wizard/docs
git commit -m "docs(wizard): document the step contract, decisions and progress of 0.2.0"
```

Como las dos iteraciones están en el mismo árbol de trabajo, separar los commits de la 1 de los de la 2 exige elegir a mano. Lo más sencillo es un solo commit en `main` con la preparación y una sola rama `feat/wizard-1-2-core` con estos tres commits para todo el código.

## Iteración 1 · Esquema, `.env` y secretos (0.1.0)

### Hecho

- **Preparación.** Los tres `sample-*` están en `wizard/docs/research/`, sin modificar (30 ficheros, mismas sumas SHA-256 antes y después). Estructura de A4 creada; `README.md`, `.gitignore`, `.editorconfig` y `LICENSE` (descargado por Luis) en la raíz; `tests/run.sh`.
- **Núcleo** (`lib/core/`): `ui`, `types`, `schema`, `envfile`, `secrets`, más `check` (puntos 1 a 3 de A11) y un `cli` mínimo.
- **Órdenes**: `list`, `example`, `version`, `help`, `check`; opción `--no-color`.
- **API pública disponible**: `wizard_project`, `wizard_steps`, `wizard_run`, `wizard_generate`, `wizard_info`, `wizard_ok`, `wizard_warn`, `wizard_error`, `wizard_fail`.
- **Documentación**: `docs/schema.md` (referencia de A5 tal como está implementada), `docs/decisions.md` (D1 a D18), `README.md` y `CHANGELOG.md` de wizard.
- **Revisión con Luis tras la entrega** (misma versión 0.1.0): `UTC` en `timezone` (D15), aviso de variables exportadas (D13), una sola fuente de aleatoriedad y solo herramientas de A2.1 en el núcleo (D16), formato de `MANIFEST.sha256` (D17), `email` menos estricto antes de la `@` (D6). `build-prompt.md` actualizado en A2.3, A5, A7, A11, A17 y la iteración 7.

### Criterios de «hecho cuando»

| Criterio | Dónde se prueba |
|---|---|
| Cada tipo de A5, con valores válidos y no válidos | `tests/types.bats` (19) |
| Cada decorador y regla de coherencia, con errores `fichero:línea` | `tests/schema.bats` (39) |
| Cargar y escribir el `.env` según A10: vacíos, desconocidas, rotación, permisos, comillas, escritura atómica | `tests/envfile.bats` (23) |
| Los seis generadores, con prueba de formato | `tests/secrets.bats` (15) |
| `example` es determinista | `tests/example.bats` (9) |
| Con un fichero de papeles de prueba, `list`, `example` y `.env` solo llevan los nombres del proyecto y los valores estándar del papel; un papel sin enlazar no aparece en ningún fichero | `tests/roles.bats`, `tests/cli.bats`, `tests/check.bats` |
| `@values` guarda el valor del proyecto y, al releer, el código ve el canónico | `tests/roles.bats` |
| Cada error de `@role` y de `@values`, incluidos `@values` junto a `@role` y la correspondencia que no es uno a uno | `tests/roles.bats` (32) |
| `check` sin pasos: esquema, ejemplo y `.env`; no cambia nada; nunca muestra un valor | `tests/check.bats` (20) |
| Órdenes, manifiesto y herramientas permitidas | `tests/cli.bats` (21) |

Total: 178 pruebas; ShellCheck sin avisos en 18 ficheros.

### Pendiente de esta iteración

1. **Commits**. No hay ninguno: en el entorno no hay identidad de git y Luis eligió hacerlos él. Abajo está la propuesta.
2. **bash 4.4**. Las pruebas han pasado con bash 5.2.21, la misma versión que tiene el equipo de Luis; la librería se ha probado además a mano con bash 5.1. No se ha podido conseguir un bash 4.4 para comprobar el mínimo de A2, que es el de un servidor con RHEL 8. El código evita lo posterior a 4.4 (`EPOCHSECONDS`, `${var@U}`, `wait -p`…), pero no está verificado: conviene pasar `tests/run.sh` en un equipo así antes de la 1.0.
3. **Claves retiradas en `check`** (A11, punto 3): dependen de `wizard_retired`, que llega con las migraciones en la iteración 2.

### Decisiones que condicionan las iteraciones siguientes

Quien empiece una iteración lee también `docs/decisions.md` y `docs/step-contract.md`. Lo imprescindible:

| | Decisión | Afecta a |
|---|---|---|
| D3 | `@generate` exige `@sensitive`, también en los papeles | Módulos (3 a 5) y paridad (6 y 7): todo lo generado se trata como secreto |
| D5 | Una variable solo puede llamarse como un papel si está enlazada a ese papel | Módulos (3 a 5): los nombres de papel son un espacio de nombres propio |
| D10 | `<paso>.roles` se busca en `setup/` y luego en `modules/`; un paso sin fichero no declara papeles | `steps` (2), `scaffold` (2) |
| D11 | `core/cli.sh` ya existe con un despacho mínimo; sin orden termina con código 2 | `cli` (2): completarlo, no rehacerlo |
| D13 | Variables exportadas en el entorno: **avisar**. `_wizard_schema_warn_exported` existe y la llama `check` | `runner` (2): llamarla en el paso 4 de A7 |
| D16 | El núcleo nombra cada herramienta externa en una sola función; solo herramientas de A2.1 (ni `cmp`, ni `find`, ni `awk`) | Todo `lib/`. Hay una prueba con `PATH` restringido: ampliarla con cada orden nueva |
| D17 | `MANIFEST.sha256`: salida de `sha256sum`, rutas relativas sin `./`, orden `LC_ALL=C`, sin incluirse | `install.sh` (2) |
| D18 | `docs/research/` se borra o se adapta al final | Cierre (7) |
| D20 | `wizard_requires` solo exige presencia; el orden se pide con `wizard_after` | Módulos (3 a 5) |
| D22 | `wizard_ask` también pregunta un papel sin enlazar; en pantalla, valores canónicos | Módulos (3 a 5) |
| D24 | Las `@computed @required` se validan después de `apply` | Módulos con valores calculados (`pki`, `domain`) |
| D25 | `check` y `preflight` se ejecutan en subshell dentro de `./env.sh check` | Módulos: no pueden dejar estado desde ahí |
| D28 | `wizard_install_file --backup` deja la copia junto al fichero | `pki` (4) necesita su propia carpeta `.backup/` (A12) |

Internas que la iteración 2 reutiliza: `_wizard_schema_require`, `_wizard_schema_apply_defaults`, `_wizard_envfile_load`, `_wizard_envfile_write`, `_wizard_secrets_fill`, `_wizard_schema_check_value`, `_wizard_schema_to_stored`, `_wizard_schema_to_canonical`, `_WIZARD_PREVIOUS`, `_WIZARD_GENERATED`, `_WIZARD_TMP_FILES` con `_wizard_cleanup`.

### Puntos abiertos

1. **bash 4.4** sin verificar (ver «Pendiente»).

Cerrado: `@generate` exige `@sensitive` (D3), confirmado por Luis. En la iteración 7, `REVERB_APP_ID` y `REVERB_APP_KEY` de Minerva llevan `@sensitive`.

### Cómo probarlo

```bash
cd wizard
tests/run.sh                     # ShellCheck y bats; hacen falta los dos instalados
tests/run.sh tests/roles.bats    # un fichero
```

A mano, con un proyecto de pega:

```bash
mkdir -p /tmp/acme && cd /tmp/acme
cat > env.sh <<'EOF'
#!/usr/bin/env bash
set -Eeuo pipefail
cd "$(dirname "$0")"
source ~/Projects/devkit/wizard/lib/wizard.sh

wizard_project "Acme Portal"
wizard_steps vars
wizard_run "$@"
EOF
chmod +x env.sh
# .env.schema: el ejemplo de docs/schema.md
./env.sh list && ./env.sh example && ./env.sh check
```

### Entorno de desarrollo usado

- En la máquina que trabaja sobre la carpeta de Luis no están ni ShellCheck ni bats, y no se pudieron instalar ahí. Las pruebas se han ejecutado en el entorno de trabajo de Claude, sobre una copia idéntica del árbol (misma suma SHA-256), con las herramientas reales: **bats-core 1.11.1** (paquete `bats` de npm) y **ShellCheck 0.11.0** (paquete `shellcheck-py` de pip). No se ha sustituido ninguna por otra cosa.
- En el equipo de Luis: `sudo apt install shellcheck bats` (comprobar que bats sea 1.10 o posterior; si no, `npm install -g bats`).

### Commits propuestos

Reglas de la parte B: primer commit en `main` con la preparación; después, la rama `feat/wizard-1-schema-env-secrets`. El código y sus pruebas van en un solo commit porque `tests/run.sh` solo pasa con todas las piezas del núcleo presentes.

```bash
cd ~/Projects/devkit

# 1. main: preparación
git add README.md .gitignore .editorconfig LICENSE \
  wizard/docs/research wizard/docs/build-prompt.md \
  wizard/tests/run.sh wizard/lib/modules/.gitkeep \
  wizard/templates/project/.gitkeep wizard/examples/.gitkeep
git commit -m "chore: set up the monorepo and move the wizard samples to docs/research"

# 2. rama de la iteración
git switch -c feat/wizard-1-schema-env-secrets

git add wizard/lib wizard/tests wizard/VERSION
git commit -m "feat(wizard): add schema, env file, secrets and the check, example, list, version and help commands"

git add wizard/README.md wizard/CHANGELOG.md wizard/docs/schema.md \
  wizard/docs/decisions.md wizard/docs/progress.md
git commit -m "docs(wizard): document the schema, decisions and progress of 0.1.0"
```

Si prefieres commits más pequeños dentro de la rama, el corte natural es por fichero de `lib/core/` con su `tests/*.bats`, pero los intermedios no pasarán `tests/run.sh`.
