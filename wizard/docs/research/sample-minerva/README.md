# MinervaChatBot

Plataforma para crear y gestionar chatbots de atención ciudadana en organismos públicos, con un modelo de lenguaje (LLM) que se ejecuta en local: ningún dato sale del organismo. El primer caso de uso es el chatbot de Suma (Diputación de Alicante).

Idea de diseño: **el LLM busca y entiende; la BD responde.** El modelo nunca inventa plazos, importes ni requisitos: lo que se envía al ciudadano sale de respuestas aprobadas en el panel (ver el manual técnico, apartado 5.2).

**Estado del proyecto:** en desarrollo. Funcionan el panel de gestión (usuarios, clientes, chatbots, intenciones con datos, listas y tablas, y flujos), el widget para incrustar en webs, el motor con LLM local (`llm-service`) o el modo asistente sin LLM, la atención por una persona (chat de agente integrado o plataforma externa) y el despliegue con Docker.

---

## Arquitectura

```
Navegador / webs de los organismos
        │  siempre HTTPS
        ▼
proxy (nginx) ── :443  /app/<clave>     → reverb:8080   (WebSocket)
              ── :443  /storage/        → volumen de subidas (solo lectura)
              ── :443  /build/, estáticos → ficheros de public/
              ── :443  resto            → app           (PHP-FPM por socket Unix, solo /index.php)
              ── :80   solo redirige a HTTPS

app, queue, scheduler, reverb ──► db (MariaDB)
app, queue, generador ──► llm (llm-service) ──► Ollama (en el servidor, en otro, en el contenedor ollama o en Cloud Run)
                                                por su propia salida: red salida-llm, subred LLM_SUBRED
app, scheduler ──► generador ──► Internet (red salida-generador) y las redes de GENERADOR_REDES_INTERNAS
```

| Servicio | Función |
|---|---|
| `proxy` | Única entrada: TLS, enrutado y cabeceras de seguridad (nginx sin root) |
| `app` | Panel, API y widget (PHP-FPM con Laravel) |
| `queue` | Trabajos en segundo plano (`queue:work`), como el correo o los embeddings de los chatbots internos |
| `scheduler` | Tareas programadas, como cerrar conversaciones inactivas (`schedule:work`) |
| `reverb` | WebSocket del widget (Laravel Reverb) |
| `migrate` | Se ejecuta una vez al arrancar: migraciones y datos iniciales |
| `db` | MariaDB 12.3 |
| `llm` | `llm-service`: API de los modelos de lenguaje, delante de Ollama. Le llegan `app`, `queue` y `generador` por una red interna; sale a Ollama por su propia red (ver `llm-service/README.md`) |
| `generador` | De URL y ficheros a documentos en Markdown, en segundo plano, con su propia salida a Internet y sin acceso a la BD. Perfil `generador` (ver `generador/README.md`) |

`app`, `queue`, `scheduler`, `reverb` y `migrate` usan la misma imagen.

**Principios del despliegue**

- nginx es la única entrada. El otro puerto publicado es el de Grafana (perfil `obs`), solo en `127.0.0.1:3030`: se llega a él desde el propio servidor o con un túnel SSH.
- Todo el tráfico va por HTTPS. El HTTP solo redirige.
- Solo `/index.php` ejecuta PHP: un `.php` subido nunca se ejecuta.
- Los contenedores corren sin root, con sistema de ficheros de solo lectura, `no-new-privileges` y sin capacidades del kernel innecesarias.
- Nada se carga de servidores externos, tampoco en el navegador.

---

## Requisitos

- **Servidor Linux** con Docker Engine y Docker Compose v2 recientes.
- **Salida a internet durante la construcción** de las imágenes: Docker Hub, Packagist (Composer), npm y los repositorios de Debian.
- **Para Let's Encrypt:** el dominio debe resolver al servidor y el puerto 80 debe ser accesible desde internet.
- **Solo IPv4:** el proxy publica sus puertos solo en IPv4, porque la red `web` no tiene IPv6 y Docker entregaría el tráfico IPv6 con su propia IP, la misma para todos los clientes (comparten los límites por IP y los logs pierden la real). No publiques un registro AAAA del dominio. Para servir IPv6, actívalo en Docker (`/etc/docker/daemon.json`) y en la red `web` (`enable_ipv6: true`), y publica también los puertos del proxy en `[::]`.
- **Ollama** (opcional: sin modelo de lenguaje, el chatbot funciona en modo asistente, solo con nodos y FAQ). Se elige en `./env.sh`, paso 6 (detalle en [`ollama/README.md`](ollama/README.md)):
  - en un contenedor de este despliegue, con CPU, GPU NVIDIA o AMD (ROCm o Vulkan); los modelos se descargan solos al arrancar;
  - instalado aparte en el servidor (versión de `ollama/VERSION` o superior), con los modelos descargados (`ollama pull gemma4:12b` y `ollama pull qwen3-embedding:0.6b`) y en su servicio de systemd:
    - `OLLAMA_HOST=<IP de docker0>:11434`. Nunca `0.0.0.0`: Ollama no tiene autenticación. A esa IP llegan todos los contenedores del servidor, así que abre el 11434 solo a `LLM_SUBRED`, la red de salida de `llm-service` (por defecto `172.31.250.0/24`), con una regla de cortafuegos como esta (o su equivalente en nftables, ufw o firewalld), y hazla persistente:
      ```bash
      iptables -I INPUT -p tcp --dport 11434 -j DROP
      iptables -I INPUT -p tcp --dport 11434 -s 172.31.250.0/24 -j ACCEPT
      ```
    - `OLLAMA_CONTEXT_LENGTH=16384` (el mismo valor que `LLM_CONTEXT_TOKENS`);
    - `OLLAMA_NUM_PARALLEL=4` (el mismo valor que `LLM_CONCURRENT_TOTAL`, 4 por defecto): las preguntas que atiende a la vez. Ollama reserva contexto por cada una; si se queda sin memoria, baja los dos;
    - `OLLAMA_NO_CLOUD=1`: ningún dato sale del servidor;
  - en otro servidor de la red interna, con la misma configuración;
  - en producción se recomienda el contenedor (opción 4): solo le llega `llm-service`, por una red interna sin salida, y no hay que mantener ninguna regla de cortafuegos;
  - en Google Cloud Run ([`ollama/cloud-run/`](ollama/cloud-run/README.md)): los textos de las conversaciones salen a Google, que es un servicio privativo; las demás opciones solo usan software libre.

---

## Instalación

### 1. Docker

Instala Docker Engine y el plugin Compose siguiendo la [guía oficial](https://docs.docker.com/engine/install/).

**Subredes de Docker.** Docker asigna por defecto subredes de los rangos 172.17–172.31.x.x y 192.168.x.x. Si coinciden con rangos del organismo (usuarios, VPN, servidores), la aplicación dejará de responder desde esas redes. Antes de desplegar, acuerda con el equipo de red un rango reservado y fíjalo en `/etc/docker/daemon.json` (ejemplo; los rangos deben ser los que os asignen):

```json
{
  "bip": "10.200.0.1/24",
  "default-address-pools": [
    { "base": "10.201.0.0/16", "size": 24 }
  ]
}
```

```bash
sudo systemctl restart docker
```

### 2. Código

```bash
mkdir -p /opt/minerva && cd /opt/minerva
git clone <URL del repositorio> MinervaChatBot
```

El asistente de configuración crea la carpeta `pki/` junto al repositorio:

```
/opt/minerva/
├── MinervaChatBot/   repositorio, .env y docker-compose.yml
└── pki/              la genera env.sh
    ├── ca/           clave de la CA interna. No se monta en ningún contenedor
    └── publico/      certificado del dominio → proxy
```

### 3. Configuración

Si tu organismo tiene valores fijos (dominio, servidor de correo, puertos…), ajústalos antes en `.env.example`: el asistente los usa como valores por defecto. Los secretos de ese fichero se ignoran siempre.

```bash
cd /opt/minerva/MinervaChatBot
./env.sh
```

El asistente pregunta, entre otras cosas:

1. **Dominio y puertos** publicados.
2. **Certificado HTTPS del dominio:**
   - *Autofirmado* con la CA interna (pruebas o intranet). Hay que importar `pki/ca/ca_interna.crt` como CA de confianza en los equipos que usen la web.
   - *Certificado del organismo*: PEM con la cadena intermedia y clave sin contraseña.
   - *Let's Encrypt*: lo obtiene con `certbot.sh`. La instalación no programa su renovación (ver «Certificados»).
3. **Webs de los organismos** que incrustarán el widget (`WIDGET_FRAME_ANCESTORS` y `CORS_ALLOWED_ORIGINS`).
4. **Administrador inicial** (nombre y correo).
5. **Correo saliente** (recuperar contraseña). Por defecto, `log`: no envía nada.

Los secretos (`APP_KEY`, contraseña de la base de datos, claves de Reverb, contraseña del administrador) los genera el asistente. Al terminar escribe el `.env` y comprueba que `docker compose` lo acepta.

Se puede volver a ejecutar en cualquier momento. Reutiliza la CA interna y los secretos existentes, con estas excepciones:

- `DB_PASSWORD` no se regenera nunca: MariaDB guarda la del primer arranque en su volumen.
- `APP_KEY` y las claves de Reverb solo se regeneran si se pide. Cambiar `APP_KEY` cierra todas las sesiones e invalida los identificadores de conversación en curso.

La contraseña inicial del administrador es `ADMIN_PASSWORD` del `.env`: cámbiala tras el primer acceso.

### 4. Arranque

```bash
make up          # docker compose up -d --build y muestra el estado
```

La primera construcción tarda: compila el front y descarga las dependencias.

### 5. Verificación

Estados de `docker compose ps`:
- `Up (healthy)`: el healthcheck pasa.
- `health: starting`: el servicio está en periodo de arranque.
- `Exited (0)` en `migrate`: es lo normal, solo se ejecuta una vez.
- `Restarting`: el proceso termina con error y Docker lo relanza. Revisa `docker compose logs <servicio>`.

Las pruebas se hacen desde el servidor, en la carpeta del repositorio. nginx solo atiende al nombre del dominio: si aún no resuelve por DNS, añade `127.0.0.1 dominio` a `/etc/hosts`. Los comandos suponen los puertos por defecto (80 y 443).

```bash
D=chatbot.tuorganismo.es                       # tu dominio
CA="--cacert ../pki/ca/ca_interna.crt"         # solo con certificado autofirmado; si no, CA=""

curl -sI http://$D/ | head -1                                       # 301
curl -s -o /dev/null -w '%{http_code}\n' $CA https://$D/up          # 200
curl -sk -o /dev/null -w '%{http_code}\n' https://127.0.0.1/        # 000 (nombre desconocido)
```

**Exposición y privilegios**
```bash
docker compose ps --format '{{.Service}} {{.Ports}}' | grep 0.0.0.0      # solo proxy
for s in app queue scheduler reverb proxy; do echo -n "$s: "; docker compose exec -T $s id -u; done   # ninguno debe ser 0
```

**Prueba funcional:** entra en `https://dominio` con `ADMIN_EMAIL` y `ADMIN_PASSWORD` del `.env` y prueba el widget desde la pantalla «Prueba de script» del panel.

### Confiar en la CA interna (certificado autofirmado)

Con la opción de certificado autofirmado, los equipos que usen la web deben confiar en `pki/ca/ca_interna.crt`. Distribuye solo el `.crt`: `ca_interna.key` no debe salir del servidor.

> Esta CA no tiene restricción de nombres: un equipo que la importe confiará en cualquier certificado que firme, sea del dominio que sea. Úsala solo en pruebas o intranet y mantén `pki/ca` con permisos 700/600. En producción, usa el certificado del organismo o Let's Encrypt.

| Sistema o navegador | Cómo importarla |
|---|---|
| Ubuntu/Debian (sistema, curl) | `sudo cp ca_interna.crt /usr/local/share/ca-certificates/minerva-ca-interna.crt && sudo update-ca-certificates` |
| Chrome/Chromium en Linux | `certutil -d sql:$HOME/.pki/nssdb -A -t "C,," -n "MinervaChatBot CA interna" -i ca_interna.crt` (paquete `libnss3-tools`) |
| Firefox (cualquier sistema) | Ajustes → Privacidad y seguridad → Certificados → Ver certificados → Autoridades → Importar → marcar «Confiar en esta CA para identificar sitios web» |
| Windows (Chrome, Edge) | En una consola de administrador: `certutil -addstore -f Root ca_interna.crt`. En un dominio de Active Directory, distribúyela por GPO |
| macOS | `sudo security add-trusted-cert -d -r trustRoot -k /Library/Keychains/System.keychain ca_interna.crt` |

Reinicia el navegador tras importarla. Si los equipos no resuelven el dominio por DNS, añade `IP_DEL_SERVIDOR dominio` a su fichero de hosts.

---

## Operación

Todos los comandos, desde la carpeta del repositorio.

```bash
make ps          # estado
make logs        # logs de todos los servicios (Ctrl+C para salir)
make down        # para el despliegue y conserva los datos
```

### Logs

Los servicios escriben en la salida estándar y Docker los rota. Para uno concreto: `docker compose logs -f app`.

### Subidas

Las fotos de usuario y los logos de los clientes viven en el volumen `subidas` y se sirven en `/storage/...`. Admiten imágenes (jpg, png, webp) de hasta 2 MB; las plantillas Excel, hasta 10 MB. El límite está en dos sitios que hay que mantener coherentes: `client_max_body_size` en `proxy/nginx.conf` (12m) y `upload_max_filesize`/`post_max_size` de PHP (10M/12M) en la imagen de la app.

### Copias de seguridad

Guarda periódicamente, en un lugar protegido (los nombres de los volúmenes salen de `docker volume ls`):

- **La base de datos** (volumen de `db`).
- **El volumen `subidas`.**
- **`../pki/ca`**: clave de la CA interna. Sin ella hay que reemitir los certificados.
- **`../pki/publico`**, si el certificado es del organismo.
- **`.env`**: contiene todos los secretos.

### Actualización

```bash
# 1. Copia de seguridad (ver arriba)
git pull
make up
```

El servicio `migrate` aplica las migraciones en cada arranque y solo crea los datos iniciales (catálogos, roles y administrador) si faltan.

### Cambiar la configuración

Vuelve a ejecutar `./env.sh` y aplica con `docker compose up -d --force-recreate`. `docker compose restart` no relee el `.env`.

### Certificados

MinervaChatBot no programa ninguna renovación por su cuenta: corresponde al organismo.

- **Certificado del organismo:** deja el nuevo PEM (con la cadena) y su clave en `pki/publico`, ejecuta `./env.sh` y elige de nuevo esa opción.
- **Let's Encrypt:** `./certbot.sh` pide el certificado (consulta su cabecera para los argumentos). Para renovarlo, programa en el cron un `make cert-renovar` diario desde la carpeta del despliegue, por ejemplo `17 4 * * * cd /ruta/minerva && make cert-renovar`: renueva cuando faltan menos de 30 días, copia el certificado y recarga nginx (necesita el proxy en marcha). Let's Encrypt no avisa por correo.
- **Autofirmado:** `./env.sh` lo regenera en cada ejecución.
- Después de cualquiera de ellos: `docker compose up -d --force-recreate`.

---

## Seguridad

- Una sola entrada (nginx) y siempre HTTPS: TLS 1.2/1.3, cabeceras de seguridad y rechazo de nombres de dominio desconocidos.
- El widget solo se puede incrustar en las webs indicadas en `WIDGET_FRAME_ANCESTORS`; el panel, en ninguna.
- Contenedores sin root, de solo lectura, con `no-new-privileges`, sin capacidades innecesarias y con límites de memoria.
- Producción segura por defecto: `APP_DEBUG=false`, logs a la salida estándar y cookie de sesión `Secure` y cifrada. La app no arranca sin `APP_KEY` ni con `APP_DEBUG=true` en producción.
- Límites de peticiones en la API, en el inicio de sesión y en las conversaciones nuevas del widget. CORS limitado a los dominios indicados.
- El identificador de conversación del widget está firmado: no se puede adivinar ni usar para leer conversaciones ajenas.
- Subidas validadas por tipo de imagen y con nombre aleatorio; nunca se ejecutan.
- Secretos solo en `.env`. Claves de la CA fuera de los contenedores.
- Dependencias auditadas (`composer audit`, `npm audit` y `pip-audit` en `make ci`); Composer bloquea paquetes vulnerables o abandonados, y un aviso de npm solo se admite en `chatbot/audit-excepciones.json`, con motivo y fecha de caducidad.

---

## Referencia de configuración

Las variables del `.env` que genera `env.sh`:

| Variable | Uso |
|---|---|
| `DOMAIN_NAME` | Dominio servido |
| `CERT_FILE`, `KEY_FILE` | Certificado y clave del dominio en `pki/publico` |
| `PORT_PROXY_HTTP`, `PORT_PROXY_HTTPS` | Puertos públicos (80 y 443) |
| `PROXY_DELANTE`, `PROXY_ESCUCHA_*` | Otro proxy en el servidor delante de Minerva: `si` y las direcciones internas (manual técnico, 4.8) |
| `PKI_DIR`, `CERTS_GID` | Ruta de la PKI y grupo con lectura sobre ella (los fija el asistente) |
| `APP_KEY`, `APP_URL`, `LOG_LEVEL` | Clave de cifrado de Laravel, URL pública y nivel de log |
| `ZONA_HORARIA` | Zona horaria del organismo (en Canarias, `Atlantic/Canary`) |
| `CONSERVACION_DIAS` | Días que se guardan las conversaciones (RGPD 5.1.e); vacío: sin plazo. Lo fija el organismo con su DPD |
| `CONSERVACION_ACCESOS_DIAS` | Días que se guarda el historial de accesos al panel (IP y navegador de cada inicio de sesión); vacío: sin plazo. Lo aplica cada noche la tarea `conservacion:purgar` |
| `DB_DATABASE`, `DB_USERNAME`, `DB_PASSWORD` | Base de datos |
| `REVERB_APP_ID`, `REVERB_APP_KEY`, `REVERB_APP_SECRET` | Credenciales de Reverb |
| `ADMIN_NAME`, `ADMIN_EMAIL`, `ADMIN_PASSWORD` | Administrador inicial (solo se crea si aún no hay usuarios) |
| `WIDGET_FRAME_ANCESTORS` | Webs que pueden incrustar el widget |
| `CORS_ALLOWED_ORIGINS` | Dominios con acceso CORS a la API |
| `MAIL_*` | Correo saliente; `MAIL_MAILER=log` no envía nada |
| `DOBLE_FACTOR` | Segundo factor por correo (`true`); a qué perfiles se exige, en los ajustes generales del panel |
| `LLM_ACTIVO` | `false`: modo asistente, sin modelo de lenguaje |
| `OLLAMA_URL` | Servidor Ollama (`http://host.docker.internal:11434` si está en el mismo servidor) |
| `OLLAMA_AUTH`, `GCP_KEY_FILE` | Acceso a Ollama: `ninguna`, o `google` (Cloud Run) con la clave de una cuenta de servicio |
| `LLM_MODEL`, `EMBEDDINGS_MODEL` | Modelos de los alias `chat` y `embeddings` de `llm-service` |
| `LLM_CONTEXT_TOKENS` | Contexto de Ollama: hasta la mitad, el conocimiento va entero en cada pregunta; si no cabe, por fragmentos |
| `LLM_REASONING_EFFORT` | Razonamiento antes de responder: `none` (por defecto, lo más rápido), `low`, `medium` o `high` |
| `LLM_API_TOKEN` | Token de la app ante `llm-service` (lo genera el asistente) |
| `LLM_SUBRED` | Subred de la salida propia de `llm-service` (`172.31.250.0/24`), a la que se abre el 11434 del Ollama del servidor. El asistente la escribe sin preguntar |
| `OLLAMA_GPU`, `OLLAMA_IGPU`, `VIDEO_GID`, `RENDER_GID` | Contenedor `ollama`: aceleración, si se usa la gráfica integrada con Vulkan (`1`) y grupos video y render del servidor |
| `GENERADOR_ACTIVO`, `GENERADOR_TOKEN` | Generador de conocimiento (además, el perfil `generador`) y su token (lo genera el asistente) |
| `GENERADOR_REDES_INTERNAS`, `GENERADOR_IGNORAR_ROBOTS` | Redes de la intranet que puede leer el generador y sitios propios cuyo robots.txt no consulta |
| `COMPOSE_PROFILES`, `COMPOSE_FILE` | Perfiles (`llm`, `ollama`, `obs`, `generador`) y ficheros del compose |
| `GRAFANA_PASSWORD`, `DOCKER_GID` | Observabilidad: contraseña de Grafana y grupo del socket de Docker |

Otras variables tienen valor por defecto en el compose y el asistente no las pregunta. Para cambiarlas, se añaden a mano al `.env` (el asistente las conserva), por ejemplo:

| Variable | Uso |
|---|---|
| `LLM_CONCURRENT_TOTAL` | Preguntas al modelo a la vez (4): el mismo valor llega a la app, a `llm-service` y al contenedor `ollama`; con Ollama fuera, pon igual su `OLLAMA_NUM_PARALLEL` |
| `LLM_RAG_FRAGMENTS` | Si el conocimiento de un chatbot no cabe en la mitad del contexto, cuántos fragmentos (los más parecidos a la pregunta; necesita `EMBEDDINGS_MODEL`) llegan al modelo (8) |
| `GENERADOR_RETENCION_DIAS` | Días que el generador guarda los trabajos terminados y sus paquetes (7) |

---

## Desarrollo y pruebas

Se necesitan PHP 8.5.12 o superior, Composer, Node 26 y Docker (para la base de datos de desarrollo).

```bash
make help        # lista de objetivos
make setup       # lo prepara todo: .env con claves, dependencias, BD, datos de prueba y el ejemplo de Acme
make run         # web, Vite, cola, Reverb, tareas programadas y correo de pruebas en http://localhost:5080 (Ctrl+C para todo)
make test        # tests
make deps-audit  # auditoría de dependencias
make ci          # comprobación completa (a mano, antes de integrar)
make ci-ollama   # prueba el contenedor ollama solo (MODELO=qwen3:0.6b para probar una respuesta)
make ci-clean    # borra las imágenes que dejan las pruebas
```

Las herramientas de la raíz están en dos carpetas: `ci/`, las comprobaciones de `make ci` (`compose.mjs`, el bastionado, los secretos, FastCGI y la GPU del compose; `prueba-certbot.sh`), y `scripts/`, las ayudas de desarrollo (`liberar-puertos.py`, de `make run`).

Los datos de prueba traen el cliente «Acme Gestión Tributaria» con el chatbot «Chat tributario Acme» (inactivo, con festivos, las listas «municipios» e «impuestos», 25 intenciones en 4 temáticas con su flujo, dos tablas de datos de muestra, «gestionado» y «oficina», y una guía de trámites como documento, en `chatbot/database/seeders/ejemplo/`) y el chatbot interno «Manual del personal Acme» (inactivo, con la Ley 39/2015 del Procedimiento Administrativo Común como documento, en `chatbot/database/seeders/ejemplo/interno/`); en producción los crea el servicio `migrate` una sola vez (borrados desde el panel, no vuelven). `make setup` añade el cliente y los chatbots de ejemplo también a una base de datos de desarrollo que ya tiene datos, sin duplicar nada y volviendo a crearlos si se borraron; en el despliegue los vuelve a crear `make ejemplo` (en desarrollo, `make -C chatbot ejemplo`). La base de datos de desarrollo es MariaDB en Docker (`make db-up`, `db-down`, `db-fresh`…). Los tests usan una base de datos propia (`chatbot_test`) para no tocar la de desarrollo. Detalle en `chatbot/Makefile`.

Antes de arrancar, `make run` comprueba los puertos 8000 (web), 8080 (Reverb), 8001 (`llm-service`) y 8002 (generador): si los tiene un proceso de un `make run` anterior que no se paró bien, para todo aquel `make run`, también su cola, su programador y Vite, para que no queden dos a la vez (`scripts/liberar-puertos.py`); si los tiene otro programa, o un proceso que no cuelga de aquel `make run` (un `php artisan serve` lanzado a mano), dice cuál y no arranca. `make run` no migra ni carga datos: lo hace `make setup`, que se puede repetir. Para empezar de cero y comprobar las migraciones como en una instalación nueva, con `make run` parado:

```bash
make db-clean                                # para la BD de desarrollo y borra su volumen (se pierden sus datos)
make setup                                   # BD nueva: todas las migraciones, datos de prueba y el ejemplo de Acme
(cd chatbot && php artisan migrate:status)   # todas tienen que salir como «Ran»
```

`make db-fresh` hace lo mismo sin recrear el contenedor de la BD (borra las tablas y repite migraciones y datos). Después hay que volver a entrar en el panel; si el cliente que recordaba el navegador ya no existe, pasa solo al primero. `make clean-all` borra además las dependencias, los compilados y la BD del despliegue: no hace falta para esto.

Para ver lo que procesa el modelo, `make run CAPTURA=1` guarda cada llamada de `llm-service` (los mensajes que van al modelo, con el conocimiento y el historial, y lo que contesta) en `llm-service/captura/`, y `make -C llm-service captura` la va mostrando según llega (`SISTEMA=0` oculta el conocimiento). Lleva los textos de los ciudadanos: es solo para desarrollo, el despliegue no la activa, y `make -C llm-service captura-borrar` la borra. Detalle en `llm-service/README.md`.

No hay usuarios con contraseña fija: el administrador (SuperAdmin) de desarrollo es `ADMIN_EMAIL` con `ADMIN_PASSWORD` de `chatbot/.env`, que `make setup` genera si está vacía; `make setup` y `make db-fresh` fallan si el correo no es válido o la contraseña tiene menos de 12 caracteres. Los usuarios con el rol Api se dan de alta desde el panel.

### Variables de `chatbot/.env` (desarrollo)

`make setup` (`chatbot/bin/preparar-env.sh`) lo crea a partir de `chatbot/.env.example`, añade a un `.env` existente las variables nuevas con su valor de ejemplo y genera las claves vacías (`APP_KEY`, `DB_PASSWORD`, `REVERB_APP_*`, `ADMIN_PASSWORD`, `KEYCLOAK_ADMIN_PASSWORD`); nunca cambia un valor ya puesto. Después instala las dependencias, levanta la BD, crea las tablas y carga los datos de prueba (solo si la BD no tiene usuarios). Se puede repetir. En Docker, la app no lee este fichero: usa el `.env` de la raíz (tabla anterior).

| Variable | Para qué | Valor de desarrollo |
|---|---|---|
| `APP_NAME` | Nombre de la app (títulos y remitente de los correos) | `Chatbot` |
| `APP_ENV`, `APP_DEBUG` | Entorno de Laravel y errores detallados | `local`, `true` |
| `APP_KEY` | Clave de cifrado de Laravel (sesiones, datos cifrados) | generada |
| `APP_URL` | URL de la web (`php artisan serve`) | `http://localhost:8000` |
| `APP_LOCALE`, `APP_FALLBACK_LOCALE`, `APP_FAKER_LOCALE` | Idioma del panel y de los datos de prueba | `es`, `es`, `es_ES` |
| `APP_MAINTENANCE_DRIVER` | Dónde se guarda el modo mantenimiento | `file` |
| `ZONA_HORARIA` | Zona del organismo: festivos, horarios de atención, días del panel y fecha que ve el modelo (la BD guarda en UTC) | `Europe/Madrid` (Canarias: `Atlantic/Canary`) |
| `BCRYPT_ROUNDS` | Coste del cifrado de contraseñas | `12` |
| `CONSERVACION_DIAS` | Días que se guardan las conversaciones (RGPD 5.1.e); después las borra `conversaciones:purgar` | vacío: sin plazo |
| `CONSERVACION_ACCESOS_DIAS` | Días que se guarda el historial de accesos al panel; después lo borra `conservacion:purgar` | vacío: sin plazo |
| `LOG_CHANNEL`, `LOG_STACK`, `LOG_DEPRECATIONS_CHANNEL`, `LOG_LEVEL` | Logs en `storage/logs`, uno por día | `stack`, `daily`, `null`, `debug` |
| `DB_CONNECTION`, `DB_HOST`, `DB_PORT`, `DB_DATABASE`, `DB_USERNAME`, `DB_PASSWORD` | MariaDB de desarrollo (`docker-compose.dev.yml`) | `mariadb` en `127.0.0.1:3306`, `chatbot`; contraseña generada |
| `SESSION_DRIVER`, `SESSION_LIFETIME`, `SESSION_ENCRYPT` | Sesiones del panel en la BD, minutos y cifradas | `database`, `120`, `true` |
| `SESSION_PATH`, `SESSION_DOMAIN`, `SESSION_SECURE_COOKIE` | Cookie de sesión (solo HTTPS en producción) | `/`, `null`, `false` |
| `BROADCAST_CONNECTION` | Tiempo real (chat y avisos) | `reverb` |
| `FILESYSTEM_DISK` | Disco de las subidas | `local` |
| `QUEUE_CONNECTION`, `CACHE_STORE` | Cola y caché | `database` |
| `CORS_ALLOWED_ORIGINS` | Dominios que pueden llamar a la API desde el navegador | vacío: ninguno |
| `TRUSTED_PROXIES` | Proxies de confianza delante de la app. En el despliegue no hace falta: el proxy de Minerva vacía las `X-Forwarded-*` que manda el navegador antes de que lleguen a PHP; solo se rellena si la app se sirve detrás de otro proxy que las ponga | vacío: ninguno |
| `SANCTUM_EXPIRATION` | Caducidad máxima de los tokens de la API, en minutos | `1440` |
| `ALTCHA_ACTIVO`, `ALTCHA_COSTE`, `ALTCHA_DIFICULTAD` | Captcha ALTCHA del acceso al panel | `true`, `1000`, `5000` |
| `MAIL_MAILER`, `MAIL_HOST`, `MAIL_PORT`, `MAIL_SCHEME`, `MAIL_USERNAME` | Correo saliente; `smtp-oauth` es SMTP con OAuth2; `log` no envía nada | smtp4dev en `127.0.0.1:2525` |
| `MAIL_FROM_ADDRESS`, `MAIL_FROM_NAME` | Remitente | `noreply@minerva.local`, `APP_NAME` |
| `MAIL_OAUTH_*` | Token OAuth2 del correo (Keycloak de desarrollo) | solo valen para desarrollo |
| `KEYCLOAK_ADMIN_PASSWORD` | Contraseña del usuario `admin` de la consola de Keycloak (https://localhost:18443/admin) | generada |
| `DOBLE_FACTOR` | Segundo factor por correo en el acceso al panel; los perfiles, en los ajustes generales (sin ninguno, no se exige) | `true` |
| `ADMIN_NAME`, `ADMIN_EMAIL`, `ADMIN_PASSWORD` | SuperAdmin de los datos de prueba (`make setup`, `make db-fresh`) | `Administrador`, `admin@minerva.local`; contraseña generada (12 caracteres o más) |
| `REVERB_APP_ID`, `REVERB_APP_KEY`, `REVERB_APP_SECRET` | Credenciales de Reverb | generadas |
| `REVERB_HOST`, `REVERB_PORT`, `REVERB_SCHEME` | Dónde escucha Reverb | `localhost:8080`, `http` |
| `REVERB_PUBLIC_PORT` | Puerto con el que el navegador llega a Reverb (vacío: el de la página) | `8080` |
| `REVERB_ALLOWED_ORIGINS` | Dominios desde los que se puede abrir el WebSocket | `localhost,127.0.0.1` |
| `LLM_ACTIVO` | Motor con LLM; `false`: modo asistente (solo nodos y FAQ) y `make run` no arranca `llm-service` | `true` |
| `LLM_SERVICE_URL`, `LLM_API_TOKEN` | `llm-service` de `make run-llm` y su token (el mismo que su Makefile) | `http://127.0.0.1:8001/v1` |
| `LLM_PROMPT_VERSION` | Prompt del motor (`resources/prompts/<versión>.md`) | `v9` |
| `LLM_PROMPT_CONVERSACION_VERSION` | Prompt de los chatbots con el motor «Conversación» | `conversacion-v1` |
| `LLM_CONVERSACION_LIBRE` | Tras responder a una pregunta libre (o a una opción que propuso el asistente), el flujo no avanza y el ciudadano sigue preguntando; `false`: sigue la salida del nodo | `true` |
| `LLM_COBERTURA` | Antes de enviar una respuesta aprobada, una llamada corta comprueba si contesta a la pregunta (total, parcial o ninguna); `false`: se envía siempre | `true` |
| `LLM_COBERTURA_TIMEOUT_SECONDS` | Tope de esa llamada; no se hace si no quedan al menos 5 s del plazo de la pregunta (`LLM_TIMEOUT_SECONDS`) | `20` |

---

## Stack tecnológico

- **Backend:** PHP 8.5, Laravel 13, Sanctum, Reverb
- **Frontend:** Vue 3, Vuetify 4, Vite 8 (compilado con Node 26)
- **Base de datos:** MariaDB 12.3
- **Proxy:** nginx 1.30
- **LLM (en construcción):** Ollama, a través de `llm-service`
- **Despliegue:** Docker y Docker Compose

---

## Licencia

Este proyecto se distribuye bajo licencia **EUPL v1.2** (European Union Public License).
