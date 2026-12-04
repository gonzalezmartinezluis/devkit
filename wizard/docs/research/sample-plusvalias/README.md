# Plusvalía municipal · propuestas de liquidación a partir de escrituras

Propone liquidaciones del impuesto sobre el incremento de valor de los terrenos de naturaleza urbana (IIVTNU,
«plusvalía municipal») a partir de la escritura en PDF. Un modelo de lenguaje local copia los hechos con su cita
literal, el código los valida y calcula, y un técnico lo revisa y aprueba todo.

> **Estado del proyecto: versión 0.16.0, en pruebas.** Se ha probado con escrituras ficticias y con una sola escritura
> real. **Siempre hace falta la revisión humana**: el sistema propone y el técnico decide. Ninguna liquidación sale
> sin que un usuario con rol de aprobador la apruebe. No está integrado con ningún sistema tributario: la propuesta
> aprobada se consulta en la pantalla o se descarga.

Documentación: [manual técnico y de despliegue](docs/src/manual-tecnico.md) · [manual de usuario](docs/src/manual-usuario.md)
· [normativa aplicada](docs/normativa.md) ·
[cambios](CHANGELOG.md) · [seguridad](SECURITY.md) · [componentes de terceros](NOTICE.md) ·
[cómo contribuir](CONTRIBUTING.md). Los PDF de los manuales se generan con `make build-docs`.

## Cobertura y limitaciones conocidas

| | Escrituras |
| --- | --- |
| **Se calcula** | Compraventas, donaciones, herencias y legados del pleno dominio, la nuda propiedad o el usufructo de fincas urbanas: una o varias fincas, uno o varios transmitentes y adquirentes con sus cuotas. En una herencia, el devengo es el fallecimiento; la liquidación de gananciales y la renuncia pura y simple que la acompañan no se liquidan (se dice por qué). Con hipoteca, cancelación de hipoteca, obra nueva o división horizontal en la misma escritura (no se calculan esos actos). |
| **Se lee y se bloquea** (el técnico ve por qué) | Permuta, dación en pago, extinción de condominio, aportación a sociedad, constitución de derechos y cualquier otro acto; la liquidación de gananciales o la renuncia sin herencia, y la renuncia en favor de alguien; una escritura que mezcla herencia y compraventa o donación; otros derechos (superficie…); fincas rústicas. |
| **No se admite** | Documentos que no sean una escritura en PDF o imagen (PNG, JPEG, TIFF); más de 50 MB; más de 500 páginas o alguna página demasiado grande para leerla (más de 35 millones de píxeles). |

Limitaciones conocidas:

- **OCR**: los anexos escaneados con texto gris claro se leen peor; la página se muestra siempre al técnico junto al
  dato.
- **Datos que no están en la escritura**: el valor catastral del suelo y la ordenanza del municipio los aporta el
  técnico, con su fuente. Si el anexo trae la certificación catastral, el valor llega ya propuesto, y la ordenanza
  vigente del municipio llega elegida.
- **Régimen anterior a la STC 182/2021**: el tipo por tramos no se calcula; la prescripción no se comprueba.
- **Lo que mide cada banco**: [conversión](docs/src/manual-tecnico.md#anexo-b-bancos-de-pruebas),
  [extracción](docs/src/manual-tecnico.md#anexo-b-bancos-de-pruebas) y
  [cálculo](docs/src/manual-tecnico.md#anexo-b-bancos-de-pruebas). Probado con 8 escrituras ficticias y una real.

## Arquitectura

```
          https://valia.tuorganismo.es (443; el 80 redirige)   ·   127.0.0.1:9090 (herramientas del equipo)
                               │
                        ┌──────▼──────┐
  navegador ──────────► │    proxy    │  nginx: la pantalla (Angular) y las rutas de la API
                        └──────┬──────┘
 ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ┼ ─ ─ ─ ─ redes internas, sin acceso a la red del anfitrión ─ ─ ─ ─ ─ ─
                        ┌──────▼──────┐        ┌───────────────────┐
                        │     api     │◄──────►│     postgres      │  estado, cola de trabajos, auditoría
                        └──────┬──────┘        └─────────▲─────────┘
                               │ almacén (por SHA-256)   │
                ┌──────────────┴───────┐                 │
        ┌───────▼─────────┐   ┌────────▼──────────┐      │
        │conversion-worker│   │ extraccion-worker ├──────┘
        │ PDF → texto con │   │ segmenta, extrae, │      ┌──────────┐
        │ página y posición│  │ valida            ├─────►│  ollama  │  gemma4:12b con la gráfica
        └─────────────────┘   └───────────────────┘      └──────────┘
```

Cada flecha va por su red interna: `frontal` (proxy y api), `datos` (postgres con la api, los trabajadores, el correo y
las migraciones) y `modelo` (ollama y extraccion-worker). Cada servicio solo ve a los de sus redes.

| Servicio | Qué hace |
| --- | --- |
| `proxy` | nginx sin privilegios: sirve la pantalla y solo las rutas necesarias de la API. Único servicio expuesto a la red del anfitrión: HTTPS del dominio (y HTTP, que redirige) y, solo en `127.0.0.1`, el de las herramientas. |
| `api` | API HTTP (FastAPI): documentos, análisis, revisión, cálculo, ordenanzas, usuarios y sesión. Toda petición lleva identidad. |
| `migraciones` | Aplica el esquema de la base de datos (Alembic) y termina. |
| `postgres` | PostgreSQL 18: estado, cola de trabajos, decisiones del técnico y auditoría. |
| `conversion-worker` | Convierte el PDF en texto con su página y posición (PyMuPDF; OCR con Tesseract para lo escaneado; endereza páginas y aparta los anexos). |
| `extraccion-worker` | Segmenta la escritura, pide al modelo cada grupo de hechos con su cita y valida (citas, NIF, referencia catastral, fechas, importes, coherencia, bloqueos). |
| `ollama` | El modelo de lenguaje (`gemma4:12b`, Apache-2.0) en este equipo, con la aceleración elegida en `./env.sh` (ROCm, Vulkan, NVIDIA o CPU); sin puertos y con los modelos en solo lectura. Con el modelo en Google Cloud Run (opcional) no arranca y `extraccion-worker` llama a ese servicio privado. |
| `correo` (opcional) | Envía los enlaces para elegir la contraseña; el único con salida. |
| `grafana`, `loki`, `alloy`, `docker-proxy` (opcionales) | Observabilidad: los registros de los servicios en Grafana, solo en `127.0.0.1:9092`. |
| volúmenes | `pgdatos` (base de datos), `almacen` (PDF y artefactos, por SHA-256), `modelos` (modelos de Ollama); con la observabilidad, `grafana`, `loki` y `alloy`. |

El detalle (flujo, puertos, datos almacenados) está en el [manual técnico](docs/src/manual-tecnico.md).

## Requisitos

| | Mínimo | Equipo de referencia (probado) |
| --- | --- | --- |
| Sistema | Linux x86-64 con Docker | Ubuntu, núcleo 7.0 |
| CPU | 8 núcleos | AMD Ryzen AI 9 365 |
| Memoria | 32 GB (el modelo ocupa ~12 GB en la gráfica o la memoria compartida) | 96 GB |
| Gráfica | AMD con ROCm, gráfica con Vulkan o NVIDIA (con el NVIDIA Container Toolkit); sin gráfica, CPU con un modelo pequeño (lento), o el modelo en Google Cloud Run | Radeon 890M integrada (gfx1150, ROCm) |
| Disco | 25 GB libres (imágenes ~7 GB, modelo ~8 GB, más los documentos) | — |
| Docker | Engine 28 o posterior (redes `isolated`) | 29.10 |
| Docker Compose | v2.30 o posterior | v5.8 |
| Otros | `make`, `git`, `python3` (para generar las claves) | — |

Para desarrollar, además: [uv](https://docs.astral.sh/uv/), Node 22 (la pantalla) y PostgreSQL (`pg_ctl`, para las
pruebas de integración).

## Instalación

1. **Código**, desde una versión etiquetada:

   ```sh
   git clone https://github.com/gonzalezmartinezluis/plusvalia-municipal.git
   cd plusvalia-municipal
   git checkout v0.16.0
   ```

2. **Configuración**, con el asistente (al estilo del de SensIA; Enter acepta lo propuesto). Parte de
   [`.env.example`](.env.example), pregunta el dominio (propone `valia.tuorganismo.es`) y los puertos, el certificado
   HTTPS (autofirmado con una CA interna, el del organismo o Let's Encrypt), el modelo, el correo y la
   observabilidad; genera todas las claves, también la contraseña del administrador inicial (`admin`, sin
   preguntarlo), detecta la gráfica, deja el certificado en `local/certificados/publico/`, escribe el `.env` (600) y
   lo comprueba con Docker Compose. Las contraseñas no se muestran por pantalla: se consultan en el `.env`
   (`PLUSVALIA_CLAVE_*`). Se puede repetir (`make configure`; conserva las claves y el certificado, y el anterior queda
   en `.env.bak.<fecha>`); sin `.env`, `make up` lo lanza solo:

   ```sh
   ./env.sh
   ```

3. **Arranque**: deja el modelo en su volumen si falta (es el único paso con acceso a la red del anfitrión, y no
   lleva documentos), construye las imágenes, aplica las migraciones (la 0017 carga las ordenanzas de Elche, 03065,
   como ejemplo) y da de alta al administrador inicial si la base no tiene usuarios:

   ```sh
   make up
   ```

4. **Primer acceso**: <https://valia.tuorganismo.es/revision/> (el dominio del `.env`, que debe resolver a este equipo
   en el DNS del organismo; con el autofirmado, importa antes `local/certificados/ca/ca_interna.crt` como CA de
   confianza en el navegador o el equipo) con el usuario del administrador (`admin`) y la contraseña de
   `PLUSVALIA_CLAVE_ADMIN_INICIAL` en el `.env`, que la aplicación pide cambiar nada más entrar (8 caracteres o más). El resto de
   usuarios y ordenanzas, desde la pantalla (o `make user-add`, `make ordinance-add`; ejemplo ficticio:
   [`backend-app/ejemplos/ordenanzas/villaficticia-2024.toml`](backend-app/ejemplos/ordenanzas/villaficticia-2024.toml)).

## Verificación

| Orden | Debe acabar en | Qué comprueba |
| --- | --- | --- |
| `make check` | `… todo OK` | Controles del CIS Docker Benchmark 1.6.0 y de OWASP, cada uno con su identificador (tabla en el [manual técnico, 9.1](docs/src/manual-tecnico.md#91-controles-de-seguridad-comprobados)): salud, usuario sin root, sin capacidades ni privilegios, raíz de solo lectura, solo el proxy publicado y en `127.0.0.1`, segmentación de red, la API sin `/docs` y registros JSON |
| `make check-llm` | `… todo OK` | El modelo: Ollama aislado, nube desactivada, modelo instalado, usa la aceleración elegida (la de verdad, del registro) y responde; con Cloud Run, sin Ollama local, solo `extraccion-worker` con salida y responde |
| `make check-ocr` | tres líneas `OK` | OCR en español, orientación y anexos con documentos ficticios |
| `make check-conversion` | `… todo OK` | Subida, conversión, artefactos, cola de fallidos y métricas por el proxy |
| `make check-review` | `TODO OK` | Revisión, datos del expediente, ordenanza, cálculo y aprobación de punta a punta con una donación ficticia → `local/salidas/comprobaciones/revision.txt` |
| `make check-ui` | `TODO OK` | La pantalla en un navegador (Playwright) con escrituras ficticias: accesibilidad WCAG 2.1 AA con axe, contraste incluido, recorrido con teclado y el camino de desarrollo (`ng serve` con su proxy: cookies y testigo XSRF). Usa una plataforma aparte (proyecto `plusvalia-pantalla`, LLM simulado, `127.0.0.1:9091` mientras dura) que nunca ve escrituras reales; necesita `make setup-web` → informe en `local/salidas/pantalla/` |

Después, abre <https://valia.tuorganismo.es/revision/> (el dominio del `.env`) y entra con el administrador.

## Uso

El técnico trabaja en la pantalla ([manual de usuario](docs/src/manual-usuario.md)): sube la escritura, revisa cada
hecho junto a la página de la que sale, completa los datos del expediente, calcula y, con rol de aprobador, aprueba
la propuesta.

### Dónde está cada cosa

| Quiero… | Dónde |
| --- | --- |
| Usar la aplicación | <https://valia.tuorganismo.es/revision/> (el dominio del `.env`) tras `make up` |
| Desarrollar | Como en SensIA, sin preguntas ni el `.env` de la raíz: `make setup` (una vez: el `.env` de desarrollo de cada subproyecto desde su `.env.example`, con sus claves generadas — `backend-app/`, `backend-db/`, `backend-llm/`, `proxy/` —, uv, npm y el modelo) y `make run` (Ctrl+C para la API y la pantalla; `make stop`, todo): cada subproyecto con su `make run` y su `.env` sobre el mismo `docker-compose.yml`; las migraciones (con las ordenanzas de Elche de ejemplo) y el administrador inicial (`make -C backend-app migrate`), el proxy (también en <https://localhost:9443>, autofirmado de `local/certificados/desarrollo/`) y la pantalla con recarga en <http://localhost:4200/revision/>; las migraciones, la API y los trabajadores se reconstruyen al cambiar `backend-app/` (`backend-app/docker-compose.dev.yml`). Uno solo: `make run-app`, `make run-web`, `make -C backend-db run`… |
| Ver todas las órdenes | `make help` (por secciones) |
| Ver cómo ha quedado la conversión de un PDF | `make convert F=ruta.pdf` → `local/salidas/<nombre>/`: `resumen.txt`, `documento.md` y `documento.json`. `NUEVA=1` reconvierte |
| Ver los datos extraídos de un PDF | `make extract F=ruta.pdf [LLM=simulado] [MODELO=…] [NUEVA=1]` → `local/salidas/<nombre>/analisis/`: `resumen.txt`, `hechos.md` (cada dato con su cita y su semáforo), `resultado.json`, `secciones.json` y `pasadas/` |
| Ver el cálculo y la propuesta | `make calculate F=ruta.pdf [PROVISIONAL=1]` → `local/salidas/<nombre>/calculo/`: `resumen.txt`, `calculo.md` (cada paso con su fuente), `calculo.json` y, si está aprobada, `propuesta.md` y `propuesta.json` |
| Escrituras ficticias para probar | `make corpus` → `local/salidas/corpus/*.pdf`; con `LLM=simulado` salen todas en verde |
| Instalación y configuración | `./env.sh` (`make configure`): dominio y puertos, certificado HTTPS, claves generadas (también la del administrador inicial, `admin`), modelo (Ollama local con su aceleración o Google Cloud Run), correo y observabilidad: lee [`.env.example`](.env.example) y escribe el `.env` (con las claves, `PLUSVALIA_CLAVE_*`); solo una parte, `make configure-mail` o `make configure-obs` |
| Las claves | En el `.env` (`PLUSVALIA_CLAVE_*`); `docker-compose.yml` pasa a cada servicio solo las suyas, como variables, como en SensIA. Las órdenes de uso las toman de los contenedores en marcha (`scripts/testigo.sh`, `scripts/en_marcha.sh`) |
| El certificado HTTPS | `local/certificados/publico/` (`certificado.pem` con la cadena y `clave.pem`); la CA interna del autofirmado, en `local/certificados/ca/`. Lo hace `./env.sh` (paso 2); Let's Encrypt con `scripts/certbot.sh` y `make cert-renew` para renovarlo (prográmalo) |
| Configuración de desarrollo | Un `.env.example` por subproyecto (`backend-app/`, `backend-db/`, `backend-llm/`, `proxy/`); `make dev-env` en cada uno (o `make setup`) escribe su `.env` con sus claves generadas (`scripts/env_desarrollo.sh`) |
| El modelo en Google Cloud Run (opcional) | Un servicio que ya existe: `./env.sh`, paso «Modelo», opción 2, con su dirección, la clave de la cuenta invocadora y el modelo (`gemma4:26b`). El servicio se despliega aparte, a mano, con [`cloud-run/`](cloud-run/README.md) (utilidad independiente y genérica, con `gcloud`) |
| Correo (opcional) | `make configure-mail` (`./env.sh correo`) → `.env` (las claves del correo, `PLUSVALIA_CORREO_CLAVE`, `_OAUTH_SECRETO` y `_OAUTH_REFRESCO`); código en `backend-app/src/plusvalia/correo/` y `enlaces.py`. Para desarrollar, `make dev-mail-up` (`dev/docker-compose.yml`: smtp4dev y Keycloak; correos en <http://127.0.0.1:5080>, o en `PLUSVALIA_SMTP4DEV_PUERTO`) y `make dev-mail-down` |
| Observabilidad (opcional) | `make configure-obs` (`./env.sh obs`) y `make up`; Grafana en <http://127.0.0.1:9092> (usuario `admin`, contraseña en `PLUSVALIA_CLAVE_GRAFANA_ADMIN` del `.env`), panel «Plusvalía · registros»; configuración en `observability/` (`docker-compose.yml`, `config.alloy`, `loki.yaml`, `grafana/`); `make check-obs` |
| Usuarios | Pantalla → Usuarios (administrador); o `make user-add U=… ROL=revisor\|aprobador\|administrador NOMBRE="…"`, `make users`, `make user-password U=…`, `make user-disable U=…`, `make user-unlock U=…` |
| Catálogos (documentos que se piden, tipos de transmisión, municipios) | Pantalla: sección Catálogos, con rol de administrador; cada cambio, en Actividad |
| Ordenanzas | Pantalla: sección Ordenanzas; o `make ordinance-add O=backend-app/ejemplos/ordenanzas/….toml U=…` y `make ordinances`. Ejemplo ficticio en `backend-app/ejemplos/ordenanzas/` |
| Consultar la API sin la pantalla | `make api R=/v1/analisis/<id>/revision`, `R=/v1/metricas`, `R='/v1/analisis?estado=fallida'`, `R=/openapi.json` |
| Saber si funciona todo | `make check`, `make check-llm`, `make check-ocr`, `make check-conversion`, `make check-review`, `make check-ui` |
| Medir la conversión, la extracción y el cálculo | `make evals`, `make evals-extraction [LLM=ollama]`, `make evals-calculation` → `backend-app/evals/resultados/` ([Anexo B](docs/src/manual-tecnico.md#anexo-b-bancos-de-pruebas)) |
| Copia de seguridad | `make backup` → `local/copias/<fecha>/` (base de datos, almacén y la configuración: `.env`, `local/certificados/` y `local/secretos/`) |
| Los manuales | En Markdown en `docs/src/`; en PDF, `make build-docs` → `docs/pdf/` (al cerrar versión) |
| Las capturas del manual de usuario | `make screenshots` → `docs/src/capturas/` (escrituras ficticias) |
| Análisis de vulnerabilidades de las imágenes | `make scan-images` → `local/salidas/vulnerabilidades/` |
| Vulnerabilidades conocidas de las dependencias | `make audit-deps` (`npm audit` de la pantalla y `uv audit` de Python, sin las de desarrollo) |
| Cobertura de las pruebas | `make coverage` (informe por fichero en la terminal; umbral de las partes que deciden la cuota en `UMBRAL_COBERTURA`) |
| `make ci` antes de cada `git push` | `make hooks` (una vez): gancho [`.githooks/pre-push`](.githooks/pre-push) |
| Licencia del proyecto | [`LICENSE`](LICENSE) (EUPL-1.2 en español; en inglés, [`LICENSE.en`](LICENSE.en)) |
| Componentes de terceros y licencias | [`NOTICE.md`](NOTICE.md) (`make notice` lo rehace) |
| Cambiar un ajuste | [`.env.example`](.env.example) → `.env` ([Referencia de configuración](#referencia-de-configuración)) |
| Registros | `make logs` (JSON, una línea por evento) |
| Estado de las colas y fallidas | `make api R=/v1/metricas`, `make api R='/v1/conversiones?estado=fallida'` |
| Mis escrituras reales para probar | En `local/documentos/` (fuera de git): `make convert F=local/documentos/…`, `make extract F=local/documentos/…`, `make evals R=local/documentos` (solo números) |
| Textos de las ordenanzas que se han dado de alta | En `local/normativa/<municipio>/` (fuera de git): los PDF del BOP y de los libros de ordenanzas y, en `ordenanzas/`, el TOML de cada versión para `make ordinance-add`; las fuentes y la tabla de versiones, en el diseño de la fase (`docs/diseno/fase9.md`, 9g para Elche) |
| Los PDF subidos, sus conversiones y análisis | En el volumen `almacen` (por SHA-256): se sacan con `make convert`, `make extract` o por la API |
| El diseño | El de la fase en curso, en [`docs/diseno/`](docs/diseno/), y el de las anteriores, en [`docs/historico/`](docs/historico/) |
| El código, por componente | Cada carpeta con su `Makefile` (`make -C <carpeta> help`): `backend-app/` (Python: `src/plusvalia/` con `api/`, `worker/`, `conversion/`, `analisis/` y sus prompts, `calculo/`, `actos.py`, `catalogo.py` (tipos de transmisión y documentos que se piden: el catálogo inicial, lo que fija el código y los cambios del administrador), `revision.py`, `identidad.py`, `repositorio*.py`; `tests/`, `evals/` (bancos), `migraciones/` (Alembic), `scripts/` (órdenes de uso y comprobaciones; `municipios_ine.py` regenera el catálogo), `src/plusvalia/datos/` (catálogo de municipios y provincias del INE con su fuente y la regla del dígito de control) y `ejemplos/`); `frontend-app/` (la pantalla en Angular: la aplicación en `projects/app/` y las pantallas en `projects/revision/src/lib/`, una carpeta por pantalla (el expediente nuevo y sus documentos en `expedientes/`, los catálogos del administrador en `catalogos/`); secciones de la cabecera en `secciones.ts`, rutas en `rutas.ts`, la banda de cada página con «←» en `cabecera-pagina/`, diálogos con `dialogo/`; iconos de Material con `npm run iconos`); `backend-db/` (PostgreSQL: roles y sus tiempos, quién entra en `pg_hba.conf`, y copias); `backend-llm/` (el modelo: Ollama local con sus aceleraciones en `local/`, el uso de un Ollama de Google Cloud Run en `cloud-run.yml`, `VERSION` de Ollama, modelos y comprobación); `cloud-run/` (independiente, sin `Makefile`: la utilidad que despliega a mano Ollama en Google Cloud Run, con su paso a paso); `proxy/` (nginx: la plantilla `nginx.conf`, `rutas.conf` y `arranque.sh`); `docs/` (manuales en `src/` y `pdf/`, diseño); `scripts/` (lo de toda la plataforma: el `.env` de desarrollo de cada subproyecto, las claves y el testigo de la plataforma en marcha, Let's Encrypt, comprobación y vulnerabilidades); `dev/` (servicios solo de desarrollo: el correo de prueba) |

## Operación

### Copias de seguridad

```sh
make backup  # → local/copias/AAAA-MM-DD-HHMMSS/: plusvalia.dump (pg_dump), almacen.tar.gz, configuracion.tar.gz
```

Se hace con los servicios en marcha. Con una clave pública de [age](https://age-encryption.org) en
`PLUSVALIA_COPIA_DESTINATARIO` del `.env`, cada fichero se cifra al escribirlo (`.age`) y nada queda en claro; sin
ella, queda sin cifrar y `make backup` lo avisa. Guarda `copias/` fuera del equipo: contiene datos personales y las
claves. Cómo crear la clave y restaurar, en el
[manual técnico](docs/src/manual-tecnico.md#copias-de-seguridad-y-restauración).

### Actualización

```sh
make backup
git fetch --tags && git checkout vX.Y.Z
make up      # reconstruye y aplica las migraciones pendientes (servicio migraciones)
make check && make check-review
```

Lee antes el [CHANGELOG](CHANGELOG.md): si una versión pide un paso manual, lo dice.

### Registros

`make logs` (todos) o `docker compose logs -f api`. JSON, una línea por evento, con el identificador de la petición
o del trabajo; no llevan el texto de los documentos.

### Parar y borrar

`make stop` conserva los datos. `make destroy-data` **borra** la base de datos y el almacén (no tiene vuelta atrás
sin una copia); antes pide escribir `BORRAR`.

## Seguridad

- Por defecto, todo en local: ni documentos ni datos salen del equipo; sin servicios externos ni CDN. Solo el proxy
  está expuesto a la red del anfitrión: HTTPS del dominio (TLS 1.2 y 1.3, HSTS; el HTTP solo redirige y nunca deja
  pasar la API) y, solo en `127.0.0.1`, el de las herramientas; y Grafana, también en `127.0.0.1`, si se
  activa la observabilidad. El resto de servicios, también Ollama, no tienen acceso a la red del anfitrión.
- **Let's Encrypt (opcional)**: solo al pedir o renovar el certificado sale un contenedor de certbot, sin datos de la
  aplicación.
- **Excepción opcional, el modelo en Google Cloud Run** (`./env.sh`, paso «Modelo»): el texto que se manda
  al modelo (las secciones de la escritura) sale a Google, encargado del tratamiento (hay que reflejarlo en el
  registro de actividades y, en su caso, en la evaluación de impacto). Solo `extraccion-worker` sale, por su red
  `nube`, autenticado con una cuenta de servicio; servicio privado en una región de la UE.
- Contenedores sin root, con raíz de solo lectura y sin capacidades (Ollama solo añade los dispositivos de su
  aceleración).
- Claves en el `.env` (600), generadas por `./env.sh`; cada servicio recibe solo las suyas, como variables (como en
  SensIA; se ven con `docker inspect`, solo para quien ya controla Docker), y con su propio usuario de base
  de datos.
- Usuarios del catálogo local con contraseña (scrypt), sesión con *cookie* `HttpOnly` (y `Secure` por HTTPS) y roles `revisor` <
  `aprobador` < `administrador`. Revisión, datos y aprobaciones de solo añadir, con autor.
- El texto del documento es dato, nunca instrucción para el modelo; el modelo no calcula ni decide.
- Avisos de vulnerabilidades: [`SECURITY.md`](SECURITY.md). Detalle: [manual técnico](docs/src/manual-tecnico.md#9-seguridad).

## Referencia de configuración

Origen: **`.env`** (se puede cambiar copiando [`.env.example`](.env.example) a `.env`), **compose** (fija en
[`docker-compose.yml`](docker-compose.yml)), **código** (valor por defecto del código si no se define).

### Docker Compose (`.env`)

| Variable | Por defecto | Para qué |
| --- | --- | --- |
| `PLUSVALIA_DOMINIO` | `valia.tuorganismo.es` | Dominio de la aplicación: el nombre del certificado y el único al que responde el HTTPS |
| `PLUSVALIA_PUERTO_HTTP`, `PLUSVALIA_PUERTO_HTTPS` | `80`, `443` | Puertos publicados del proxy, en todas las interfaces (`IP:puerto` lo limita a una); el HTTP solo redirige a HTTPS |
| `PLUSVALIA_CERTIFICADO` | `autofirmado` | `autofirmado`, `propio` o `letsencrypt`: lo usan `./env.sh` y `make cert-renew` |
| `PLUSVALIA_DIR_CERTIFICADOS` | `./local/certificados/publico` | Carpeta con `certificado.pem` y `clave.pem` que monta el proxy (`make up` se para si faltan) |
| `PLUSVALIA_GID_CERTIFICADOS` | el de `local/certificados/` | Grupo con el que el proxy lee la clave (640); lo pone `./env.sh` |
| `PLUSVALIA_PUERTO_LOCAL` | `9090` | Puerto de las herramientas de este equipo (HTTP, solo `127.0.0.1`): `make api`, los `check-*`, los bancos, `ng serve` |
| `PLUSVALIA_LOG_NIVEL` | `INFO` | Nivel de los registros de la API y los trabajadores (`DEBUG`, `INFO`, `WARNING`) |
| `PLUSVALIA_CONVERSOR` | `pymupdf` | Conversor: `pymupdf` (el de la plataforma) o `pymupdf-poc` (el de la prueba de concepto) |
| `PLUSVALIA_LLM` | `ollama` | Modelo de los análisis nuevos: `ollama` o `simulado` (respuestas ideales, para probar) |
| `PLUSVALIA_MODELO` | `gemma4:12b` | Modelo de Ollama de los análisis nuevos y el que deja `make up` en el volumen (con CPU, `./env.sh` propone `gemma4:e4b`) |
| `PLUSVALIA_ADMIN_USUARIO`, `PLUSVALIA_ADMIN_NOMBRE` | `admin`, `Administrador` | Administrador inicial: lo da de alta `migraciones` si la base no tiene usuarios, con la contraseña de `PLUSVALIA_CLAVE_ADMIN_INICIAL`, que se cambia al entrar |
| `COMPOSE_FILE` | `docker-compose.yml:backend-llm/local/rocm.yml` | Lo que lee Docker Compose: `docker-compose.yml` y la aceleración de Ollama (`backend-llm/local/{rocm,vulkan,nvidia,cpu}.yml`) o Cloud Run (`backend-llm/cloud-run.yml`); lo pone `./env.sh`. Sin él, Ollama con CPU |
| `PLUSVALIA_ACELERACION` | `rocm` | La elegida en `./env.sh` (`rocm`, `vulkan`, `nvidia`, `cpu` o `cloud-run`): la comprueba `make check-llm` |
| `PLUSVALIA_CLOUD_RUN_URL` | vacío | Con Cloud Run, la dirección del servicio (`https://….run.app`); la clave de la cuenta invocadora, en `local/secretos/cloud_run_invoker.json` |
| `PLUSVALIA_GID_VIDEO`, `PLUSVALIA_GID_RENDER` | `44`, `110` | Grupos del anfitrión que abren `/dev/kfd` y `/dev/dri` (ROCm y Vulkan); los pone `./env.sh` |
| `PLUSVALIA_URL_PUBLICA` | `https://valia.tuorganismo.es` | Dirección con la que los usuarios abren la aplicación (los enlaces del correo y la redirección de HTTP); `./env.sh` la saca del dominio y del puerto HTTPS, salvo que se cambie a mano |
| `COMPOSE_PROFILES` | vacío | `correo` arranca el servicio de correo y `obs` la observabilidad; los pone `./env.sh` |
| `PLUSVALIA_PUERTO_GRAFANA` | `9092` | Puerto de Grafana, siempre en `127.0.0.1` (con `obs`) |
| `PLUSVALIA_GID_DOCKER` | vacío | Grupo de `/var/run/docker.sock`, por número, para el proxy del socket (con `obs`); lo pone `./env.sh` |
| `PLUSVALIA_COPIA_DESTINATARIO` | vacío | Clave pública de age (`age1…`; varias, separadas por espacios) con la que `make backup` cifra la copia; solo la lee el script, ningún contenedor. Vacía, sin cifrar y con un aviso |
| `PLUSVALIA_CORREO_MODO` | `ninguno` | `ninguno`, `smtp`, `relay` u `oauth2`; lo pone `make configure-mail`, con las demás `PLUSVALIA_CORREO_*` (servidor, puerto, `TLS`, usuario, remitente, nombre y, con OAuth2, `OAUTH_URL`, `OAUTH_CLIENTE`, `OAUTH_CONCESION`, `OAUTH_SCOPE`); ver [`.env.example`](.env.example) |

### `api`

| Variable | Valor | Origen | Para qué |
| --- | --- | --- | --- |
| `PLUSVALIA_DB_HOST`, `PLUSVALIA_DB_NOMBRE` | `postgres`, `plusvalia` | compose | Base de datos |
| `PLUSVALIA_DB_PUERTO` | `5432` | código | Puerto de PostgreSQL |
| `PLUSVALIA_DB_USUARIO`, `PLUSVALIA_DB_CLAVE` | `plusvalia_api`, `PLUSVALIA_CLAVE_PG_API` | compose | Usuario propio y su clave (o `PLUSVALIA_DB_CLAVE_FICHERO`, un fichero: las pruebas) |
| `PLUSVALIA_ALMACEN` | `/almacen` | compose | Almacén de ficheros |
| `PLUSVALIA_LLM`, `PLUSVALIA_MODELO`, `PLUSVALIA_LOG_NIVEL` | ver arriba | `.env` | |
| `PLUSVALIA_TESTIGO_SISTEMA` | `PLUSVALIA_CLAVE_TESTIGO_SISTEMA` | compose | Testigo del rol `sistema` (órdenes de `make`, que lo toman de la api en marcha: `scripts/testigo.sh`) |
| `PLUSVALIA_SESION_MINUTOS` | `60` | `.env` | Duración de la sesión sin actividad |
| `PLUSVALIA_MAX_BYTES` | `52428800` (50 MB) | `.env` | Tamaño máximo de un documento; solo para bajarlo (el proxy no deja pasar más de 51 MB) |
| `PLUSVALIA_COOKIE_SEGURA` | `0` | `.env` | Las *cookies* llevan `Secure` cuando se entra por HTTPS (el proxy lo dice en `X-Forwarded-Proto`); `1` lo fuerza siempre |
| `PLUSVALIA_CUATRO_OJOS` | `0` | `.env` | `1`: quien ha revisado un expediente no puede aprobarlo; lo pregunta `./env.sh` (recomendado con dos aprobadores o más) |
| `PLUSVALIA_API_PUERTO` | `8000` | código | Puerto interno de la API |
| `PLUSVALIA_CORREO_MODO`, `PLUSVALIA_URL_PUBLICA` | ver arriba | `.env` | Si hay correo y la dirección de los enlaces |

### `correo` (perfil `correo`)

Las `PLUSVALIA_DB_*` con el usuario `plusvalia_correo` (`PLUSVALIA_CLAVE_PG_CORREO`) y las `PLUSVALIA_CORREO_*` del
`.env`, también `PLUSVALIA_CORREO_CLAVE`, `_OAUTH_SECRETO` y `_OAUTH_REFRESCO` (las escribe `make configure-mail`).
Única red con salida: `salida`.

### `migraciones`

Las mismas `PLUSVALIA_DB_*` que la API, con el usuario `plusvalia_admin` (`PLUSVALIA_CLAVE_PG_ADMIN`), dueño del
esquema. Tras las migraciones (la 0017 carga las ordenanzas de Elche de ejemplo si no están), `python -m
plusvalia.usuarios inicial`: con la base sin usuarios, da de alta a `PLUSVALIA_ADMIN_USUARIO`
(`PLUSVALIA_ADMIN_NOMBRE`) con la contraseña de `PLUSVALIA_ADMIN_CLAVE` (`PLUSVALIA_CLAVE_ADMIN_INICIAL`).

### `conversion-worker` y `extraccion-worker`

| Variable | Valor | Origen | Para qué |
| --- | --- | --- | --- |
| `PLUSVALIA_DB_*`, `PLUSVALIA_ALMACEN`, `PLUSVALIA_LOG_NIVEL` | como la API, con `plusvalia_worker` / `plusvalia_extraccion` | compose | |
| `PLUSVALIA_TRABAJO` | `conversion` / `analisis` | código / compose | Qué cola atiende |
| `PLUSVALIA_CONVERSOR` | ver arriba | `.env` | Solo en la conversión |
| `PLUSVALIA_OLLAMA_URL` | `http://ollama:11434` | compose | Solo en la extracción |
| `PLUSVALIA_OLLAMA_TIMEOUT` | `900` | compose | Segundos máximos por petición al modelo |
| `PLUSVALIA_OLLAMA_KEEP_ALIVE` | `30m` | compose | Tiempo que el modelo sigue cargado |
| `PLUSVALIA_INTERVALO` | `2` | código | Segundos entre consultas a la cola |
| `PLUSVALIA_LATIDO`, `PLUSVALIA_LATIDO_MAX_S` | `/tmp/latido`, `30` | código | Comprobación de salud del trabajador |
| Parámetros del OCR (`UMBRAL_GRISES`, `DPI_UMBRAL`…) | ver `backend-app/src/plusvalia/conversion/conversor.py` | código | Cada conversión guarda los suyos |
| `MAX_PAGINAS`, `MAX_MEGAPIXELES_PAGINA` | `500`, `35` | código | Solo en la conversión: lo que pasa de ahí falla sin reintentos (por qué esos valores, en `conversor.py`) |

### `ollama` (todas fijas en compose)

`OLLAMA_HOST=0.0.0.0:11434`, `OLLAMA_MODELS=/modelos`, `OLLAMA_NO_CLOUD=1` (sin nube), `OLLAMA_NOPRUNE=1`,
`OLLAMA_IGPU_ENABLE=1` (gráfica integrada), `OLLAMA_FLASH_ATTENTION=0`, `OLLAMA_KV_CACHE_TYPE=f16`,
`OLLAMA_CONTEXT_LENGTH=32768`, `OLLAMA_KEEP_ALIVE=30m`, `OLLAMA_MAX_LOADED_MODELS=1`, `OLLAMA_NUM_PARALLEL=1`.

### `postgres` y `proxy`

`postgres`: `POSTGRES_USER=postgres`, `POSTGRES_PASSWORD` (`PLUSVALIA_CLAVE_PG_SUPERUSUARIO`), `POSTGRES_DB=plusvalia`
y las `PLUSVALIA_CLAVE_PG_*` de cada rol (compose); los usuarios de cada servicio, con sus tiempos
(`statement_timeout` e `idle_in_transaction_session_timeout`), los crea
[`backend-db/initdb/10-roles.sh`](backend-db/initdb/10-roles.sh); quién entra y cómo,
[`backend-db/pg_hba.conf`](backend-db/pg_hba.conf) (el superusuario, solo por el socket).
`proxy`: `PLUSVALIA_DOMINIO` y `PLUSVALIA_URL_PUBLICA`, que [`proxy/arranque.sh`](proxy/arranque.sh) valida y pone en
la plantilla [`proxy/nginx.conf`](proxy/nginx.conf); las rutas y cabeceras, en [`proxy/rutas.conf`](proxy/rutas.conf).

### Claves (`PLUSVALIA_CLAVE_*` del `.env`, las genera `./env.sh`)

Como en SensIA, `docker-compose.yml` pasa a cada servicio solo las suyas, como variables; `make up` se para si falta
alguna (`scripts/comprobar_claves.sh`). `PLUSVALIA_CLAVE_PG_SUPERUSUARIO`, `_PG_ADMIN`, `_PG_API`, `_PG_WORKER`,
`_PG_EXTRACCION`, `_PG_CORREO` (bases de datos; `10-roles.sh` las aplica en cada arranque), `_TESTIGO_SISTEMA` (rol
`sistema`), `_ADMIN_INICIAL` (la contraseña del administrador inicial, legible: `kx7mp-2qahv`) y `_GRAFANA_ADMIN`;
y las del correo (`PLUSVALIA_CORREO_CLAVE`, `_OAUTH_SECRETO`, `_OAUTH_REFRESCO`). La clave JSON de Cloud Run es un
fichero, `local/secretos/cloud_run_invoker.json`. Nunca en git.

## Desarrollo y pruebas

```sh
make setup       # una vez: el .env de desarrollo de cada subproyecto (con sus claves), uv, npm y el modelo
make run         # la plataforma en desarrollo: cada componente con su make run y las migraciones
make hooks       # una vez: el gancho pre-push (.githooks/pre-push), que pasa make ci antes de cada git push
make ci          # ruff, mypy estricto, pytest y la pantalla (formato, Vitest con axe, compilación)
make coverage    # cobertura de las pruebas de Python, por fichero (sin saltos, como make ci)
make evals-calculation && make evals-extraction && make evals   # los bancos deciden
make contract    # tras cambiar la API: frontend-app/openapi.json y el cliente de la pantalla
```

Las pruebas de integración arrancan un PostgreSQL efímero si hay `pg_ctl`; si no, se saltan y lo dicen. En `make ci`
no: si falta `pg_ctl` o Node, falla y dice qué falta. Las del OCR las pasa en la imagen del trabajador
(`make test-ocr`, con Docker), con el mismo Tesseract que producción: no hay que instalarlo en el equipo. Forma de
trabajar: [`CONTRIBUTING.md`](CONTRIBUTING.md).

No hay CI en GitHub: las comprobaciones son locales. `make hooks` (una vez por copia del repositorio) hace
`git config core.hooksPath .githooks`, y desde entonces cada `git push` ejecuta antes `make ci`
([`.githooks/pre-push`](.githooks/pre-push)); si no está en verde, no se sube nada. Va en `pre-push` y no en
`pre-commit` porque `make ci` tarda minutos. El gancho usa el `PATH` de quien hace el push (ahí tienen que estar
`pg_ctl`, Node y Docker); se quita con `git config --unset core.hooksPath`.

`make coverage` mide la cobertura con `pytest-cov` y da el informe por fichero, con las líneas sin cubrir, y después
el de `calculo/`, `revision.py` y `api/revision.py`; con `UMBRAL_COBERTURA=<porcentaje>` (en `backend-app/Makefile`,
por fijar) falla si alguna de esas tres queda por debajo. `make audit-deps`, al cerrar versión, busca vulnerabilidades
conocidas en las dependencias que se distribuyen, sin las de desarrollo: `npm audit` sobre
`frontend-app/package-lock.json` y `uv audit` (la base de OSV) sobre `backend-app/uv.lock`; sale a la red solo con los
nombres y las versiones de los paquetes.

## Pila técnica

Python 3.14 (FastAPI, psycopg 3, Alembic, Pydantic, PyMuPDF), PostgreSQL 18, Tesseract OCR, Ollama con
`gemma4:12b`, Angular 22 con Angular Material 3, nginx, Docker Compose, uv. Versiones y licencias en
[`NOTICE.md`](NOTICE.md).

## Licencia

[EUPL-1.2](LICENSE), en su versión oficial en español (Decisión de Ejecución (UE) 2017/863, DOUE L 128 de
19/05/2017); la inglesa, en [`LICENSE.en`](LICENSE.en). Todas las versiones lingüísticas valen igual. Sin dependencias
AGPL salvo PyMuPDF, que se admite de momento.
