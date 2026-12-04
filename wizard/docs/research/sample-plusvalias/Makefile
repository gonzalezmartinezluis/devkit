# =============================================================================
# Plusvalía municipal
# Targets comunes: help, setup, up, run, stop, test, lint, format, ci, clean, clean-all
# Por proyecto:    <setup|run|lint|format|test|ci|clean|clean-all>-<app|web>
# up arranca la plataforma del docker-compose.yml (producción); run, el desarrollo, con el «make run» de cada componente.
# Cada componente tiene su Makefile; este arranca, para, comprueba y delega:
#   backend-app/   API, trabajadores, bancos y órdenes de uso (Python)   frontend-app/  pantalla (Angular)
#   backend-db/    PostgreSQL (roles, copias)                          backend-llm/   Ollama (modelos, comprobación)
#   proxy/         nginx con la pantalla                               docs/          manuales (Markdown y PDF)
# =============================================================================
.DEFAULT_GOAL := help
MAKEFLAGS += --no-print-directory

PROYECTOS := app web
DIR_app   := backend-app
DIR_web   := frontend-app
DIR_db    := backend-db
DIR_llm   := backend-llm
DIR_proxy := proxy
DIR_docs  := docs

RAIZ         := $(CURDIR)
include compose.mk
# Desarrollo del correo: Keycloak y smtp4dev, y el servicio correo enviando a smtp4dev (con la aceleración
# de Ollama o Cloud Run de COMPOSE_FILE)
COMPOSE_DEV  := $(COMPOSE) $(addprefix -f ,$(subst :, ,$(COMPOSE_FILE))) -f dev/docker-compose.yml --profile dev --profile correo
CERTS_DEV    := dev/correo/certs
# Rutas que se pasan a un componente: absolutas (el Makefile del componente corre en su carpeta)
RUTAS = $(if $(F),F="$(abspath $(F))") $(if $(R),R="$(abspath $(R))") $(if $(O),O="$(abspath $(O))")

POR_PROYECTO := $(foreach t,setup run lint format test ci clean clean-all,$(addprefix $(t)-,$(PROYECTOS)))
# Órdenes que se delegan tal cual en un componente (su descripción, más abajo)
DE_APP := convert extract calculate corpus api user-add user-password user-disable user-unlock users ordinance-add ordinances \
          check-ocr check-conversion check-review evals baseline evals-local evals-extraction baseline-extraction \
          evals-extraction-local evals-calculation typecheck test-ocr notice coverage
DE_WEB := check-ui screenshots
DE_LLM := model-copy model-pull

.PHONY: help setup up run configurado stop status logs test lint format ci clean clean-all \
        configure configure-mail configure-obs gpu backup destroy-data check check-llm scan-images audit-deps contract build-docs \
        hooks \
        check-obs dev-mail-up dev-mail-down dev-mail-logs dev-mail-certs cert-renew \
        $(POR_PROYECTO) $(DE_APP) $(DE_WEB) $(DE_LLM)

help: ## Muestra la ayuda
	@echo "Plusvalía municipal:"
	@awk 'BEGIN {FS = ":.*## "} /^##@ / {printf "\n%s\n", substr($$0, 5)} /^[a-z-]+:.*## / {printf "  make %-24s %s\n", $$1, $$2}' $(MAKEFILE_LIST)
	@echo ""
	@echo "  Por proyecto: make <setup|run|lint|format|test|ci|clean|clean-all>-<app|web>"
	@echo "  Detalle:      make -C <directorio> help"

##@ Común

setup: $(addprefix setup-,$(PROYECTOS)) ## Prepara el desarrollo: el .env de cada subproyecto (con sus claves), uv, npm y el modelo
	@$(MAKE) -C $(DIR_db) dev-env
	@$(MAKE) -C $(DIR_proxy) dev-env
	@$(MAKE) -C $(DIR_llm) setup

up: configurado gpu ## Producción: construye y arranca el docker-compose.yml (tras ./env.sh), con sus opcionales
	@$(MAKE) -C $(DIR_llm) model
	@$(MAKE) -C $(DIR_db) roles
	@scripts/parar_desactivados.sh
	$(COMPOSE) up -d --build
	@$(MAKE) -C $(DIR_proxy) reload
	@$(COMPOSE) ps -a
	@scripts/acceso.sh

# Como en SensIA, cada subproyecto arranca lo suyo con su «make run» y la configuración de desarrollo de su .env (de
# su .env.example, con sus claves: make dev-env). No usa el .env de la raíz, que es el de producción (./env.sh). Primero,
# en segundo plano, la base de datos y el modelo; las migraciones (con las ordenanzas de Elche de ejemplo, la 0017) y
# el administrador inicial; el proxy; después, a la vez y en primer plano, la api y los trabajadores (se reconstruyen al cambiar el código)
# y la pantalla con recarga. Ctrl+C para esas dos; make stop, todo.
run: ## Desarrollo: cada subproyecto con su make run y su .env; la pantalla con recarga en http://localhost:4200/revision/
	@$(MAKE) -C $(DIR_db) run
	@$(MAKE) -C $(DIR_llm) run
	@$(MAKE) -C $(DIR_app) migrate
	@$(MAKE) -C $(DIR_proxy) run
	@scripts/acceso.sh http://localhost:4200
	@$(MAKE) -j2 run-app run-web

# Sin .env, make up lanza antes el asistente de instalación (si hay terminal; sin ella, se para)
configurado:
	@[ -f .env ] || [ ! -t 0 ] || ./env.sh
	@[ -f .env ] || { echo "Falta el .env de producción: lanza ./env.sh (lee .env.example, pregunta y genera las claves)"; exit 1; }
	@scripts/comprobar_claves.sh .env .env.example
	@d=$$(sed -n 's/^PLUSVALIA_DIR_CERTIFICADOS=//p' .env | tail -n 1 | tr -d "'\""); d=$${d:-./local/certificados/publico}; \
	  [ -s "$$d/certificado.pem" ] && [ -s "$$d/clave.pem" ] || \
	  { echo "Falta el certificado HTTPS en $$d (certificado.pem y clave.pem): lanza ./env.sh"; exit 1; }
	@[ ! -f .env ] || grep -q '^PLUSVALIA_ACELERACION=' .env || echo "⚠️  El .env no tiene el paso «Modelo» de ./env.sh: Ollama irá sin gráfica (CPU). Lanza ./env.sh."

stop: ## Para los servicios (los datos de postgres se conservan)
	$(COMPOSE) down

status: ## Estado y salud de los servicios
	@$(COMPOSE) ps -a

logs: ## Registros de todos los servicios (JSON)
	$(COMPOSE) logs -f --tail=100

test: $(addprefix test-,$(PROYECTOS)) ## Pruebas de Python (con PostgreSQL efímero si hay pg_ctl) y de la pantalla

lint: $(addprefix lint-,$(PROYECTOS)) ## Estilo y errores comunes

format: $(addprefix format-,$(PROYECTOS)) ## Aplica el formato

ci: $(addprefix ci-,$(PROYECTOS)) ## Estilo, tipos y pruebas de cada componente, sin saltos (sin pg_ctl, Docker o Node, falla); el OCR, en la imagen del trabajador

# Cachés que se regeneran solas. Nunca entra en los entornos (.venv), ni en local/ (documentos, salidas, secretos).
clean: clean-web ## Borra las cachés (__pycache__, .mypy_cache, .pytest_cache, .ruff_cache), la cobertura y la compilación de la pantalla
	rm -f $(DIR_app)/.coverage $(DIR_app)/.coverage.*
	find . \( -name .venv -o -name node_modules -o -name local -o -name copias -o -name .git \) -prune -o \
	  -type d \( -name __pycache__ -o -name .mypy_cache -o -name .pytest_cache -o -name .ruff_cache \) -prune \
	  -exec rm -rf {} + -print

# Ni volúmenes ni local/: los datos solo se borran con destroy-data
clean-all: clean $(addprefix clean-all-,$(PROYECTOS)) ## Además, los entornos (.venv y node_modules); make setup los rehace

##@ Plataforma

configure: ## Asistente de instalación (./env.sh): lee .env.example, pregunta todo y genera las claves → .env
	@./env.sh

configure-mail: ## Solo el correo saliente (SMTP, relay, OAuth2 o ninguno) → .env
	@./env.sh correo

configure-obs: ## Solo la observabilidad: Grafana, Loki y Alloy con los registros (perfil «obs») → .env
	@./env.sh obs

gpu:
	@$(MAKE) -C $(DIR_llm) gpu

cert-renew: ## Renueva el certificado de Let's Encrypt si toca y recarga el proxy (prográmalo, p. ej. cada semana)
	@scripts/certbot.sh renovar

backup: ## Copia de la base de datos, el almacén y la configuración (.env, certificados), con los servicios en marcha → local/copias/<fecha>/
	@$(MAKE) -C $(DIR_db) backup

destroy-data: ## Para y BORRA los volúmenes: postgres y almacén (pide escribir BORRAR; vuelve a crear los roles al arrancar)
	@printf 'Borra la base de datos y el almacén, sin vuelta atrás salvo una copia (make backup). Escribe BORRAR para seguir: '; \
	  read -r r || true; [ "$$r" = BORRAR ] || { echo; echo "No se ha borrado nada."; exit 1; }
	$(COMPOSE) down -v

model-copy: ## Copia los modelos del volumen plusvalia_ollama (el Ollama de la antigua PoC) al de la plataforma, sin red

model-pull: ## Descarga un modelo al volumen (único paso con acceso a la red, sin documentos): MODELO=gemma4:12b

##@ Uso

convert: ## Convierte y deja el resultado en local/salidas/<nombre>/: make convert F=ruta.pdf [NUEVA=1]

extract: ## Convierte y analiza: make extract F=ruta.pdf [LLM=simulado] [MODELO=…] [NUEVA=1] → local/salidas/<nombre>/analisis/

calculate: ## El último cálculo revisado de una escritura analizada: make calculate F=ruta.pdf [PROVISIONAL=1] → local/salidas/<nombre>/calculo/

corpus: ## Escribe las escrituras ficticias del banco en local/salidas/corpus/ (para make extract F=…)

api: ## GET a la API a través del proxy (127.0.0.1): make api R=/readyz

user-add: ## Alta de un usuario: make user-add U=ana ROL=revisor|aprobador|administrador NOMBRE="Ana Ruiz"

user-password: ## Cambia la contraseña de un usuario (cierra sus sesiones): make user-password U=ana

user-disable: ## Da de baja un usuario (cierra sus sesiones): make user-disable U=ana

user-unlock: ## Desbloquea un usuario tras 5 intentos fallidos (no se desbloquea solo): make user-unlock U=ana

users: ## Lista los usuarios (rol, activo, bloqueado)

ordinance-add: ## Alta de una ordenanza desde su TOML: make ordinance-add O=backend-app/ejemplos/ordenanzas/villaficticia-2024.toml U=eva

ordinances: ## Lista las ordenanzas dadas de alta

##@ Comprobaciones

check: ## Seguridad y salud de la plataforma en marcha: controles del CIS Docker Benchmark 1.6.0 y de OWASP
	@scripts/comprobar_h0.sh

check-ocr: ## El conversor del trabajador: OCR en español, orientación (OSD) y anexos con casos ficticios

check-conversion: ## Subida, conversión, artefactos, cola de fallidos y métricas por el proxy

check-obs: ## Observabilidad (si está activada): Grafana solo en 127.0.0.1, sin salida, y registros llegando a Loki
	@scripts/comprobar_obs.sh

check-llm: ## El modelo: Ollama local (aislado, sin nube, aceleración real) o Cloud Run (solo extraccion-worker sale), y una respuesta
	@$(MAKE) -C $(DIR_llm) check

check-review: ## Revisión, datos, ordenanza y cálculo por el proxy (ficticio) → local/salidas/comprobaciones/revision.txt

check-ui: ## La pantalla en un navegador: accesibilidad (axe), teclado y el camino de ng serve, en una plataforma aislada con escrituras ficticias

screenshots: ## Capturas del manual de usuario (escrituras ficticias) → docs/src/capturas/

scan-images: ## Vulnerabilidades conocidas de las imágenes (Trivy, al cerrar versión) → local/salidas/vulnerabilidades/
	@scripts/vulnerabilidades.sh

# Las dos aunque falle la primera; sale a la red solo con los nombres y las versiones de los paquetes
audit-deps: ## Vulnerabilidades conocidas de las dependencias (al cerrar versión): npm audit de la pantalla y uv audit (OSV) de Python, sin las de desarrollo
	@s=0; \
	  echo "· Pantalla: frontend-app/package-lock.json"; $(MAKE) -C $(DIR_web) audit-deps || s=1; \
	  echo "· Python: backend-app/uv.lock"; $(MAKE) -C $(DIR_app) audit-deps || s=1; \
	  exit $$s

##@ Bancos de pruebas

evals: ## Banco de la conversión; R=carpeta añade escrituras reales (solo métricas)

baseline: ## Rehace backend-app/evals/linea_base.json con el conversor de referencia (pymupdf-poc, la PoC tal cual)

evals-local: ## El banco de la conversión sin Docker (uv; necesita Tesseract con español en TESSDATA_PREFIX)

evals-extraction: ## Banco de la extracción: [LLM=ollama] [P=personas] [C=caso1,caso2] [R=carpeta] [SIN_CACHE=1] [SIN_CONSTRUIR=1] [MODELOS=…] → backend-app/evals/resultados/extraccion.json

baseline-extraction: ## Rehace backend-app/evals/linea_base_extraccion.json con el modelo real (con la caché, lo ya medido no se repite): [MODELOS="gemma4:12b"]

evals-extraction-local: ## El banco de la extracción sin Docker (uv), con el simulado

evals-calculation: ## Banco del cálculo: casos de backend-app/evals/calculo/ contrastados con el BOE, exactos al céntimo → backend-app/evals/resultados/calculo.json

##@ Desarrollo

typecheck: ## Tipos de Python (mypy estricto); los de la pantalla, al compilarla

test-ocr: ## Las pruebas del OCR en la imagen del trabajador (con su Tesseract, el de producción); make ci las incluye

coverage: ## Cobertura de las pruebas de Python, por fichero y sin saltos (como make ci): [UMBRAL_COBERTURA=…] para calculo/, revision.py y api/revision.py

# Sin CI en GitHub: el gancho pre-push de .githooks/ ejecuta make ci antes de cada git push (pre-push y no pre-commit:
# make ci tarda). Una vez por copia del repositorio; para quitarlo, git config --unset core.hooksPath.
hooks: ## Activa el gancho pre-push (.githooks/pre-push): make ci antes de cada git push
	git config core.hooksPath .githooks
	@echo "Gancho activado: cada git push pasa antes por make ci (.githooks/pre-push)"

contract: ## Contrato de la API (frontend-app/openapi.json) y cliente de la pantalla generado desde él
	@$(MAKE) -C $(DIR_app) contract
	@$(MAKE) -C $(DIR_web) client

notice: ## Escribe NOTICE.md: componentes de terceros y sus licencias (desde los ficheros de bloqueo)

build-docs: ## Los manuales técnico y de usuario en PDF (al cerrar versión) → docs/pdf/
	@$(MAKE) -C $(DIR_docs) build

# Certificado de desarrollo de Keycloak y smtp4dev (fuera de git), válido para sus nombres en la red interna
dev-mail-certs:
	@openssl x509 -in $(CERTS_DEV)/keycloak.crt -noout -ext subjectAltName 2>/dev/null | grep -q 'DNS:smtp4dev' || { \
	  mkdir -p $(CERTS_DEV) && \
	  openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -keyout $(CERTS_DEV)/keycloak.key \
	    -out $(CERTS_DEV)/keycloak.crt -subj "/CN=keycloak" \
	    -addext "subjectAltName=DNS:keycloak,DNS:smtp4dev,DNS:localhost" \
	    2>/dev/null && chmod 644 $(CERTS_DEV)/keycloak.key $(CERTS_DEV)/keycloak.crt && echo "creado $(CERTS_DEV)/"; }

dev-mail-up: configurado gpu dev-mail-certs ## Desarrollo: la plataforma con correo a smtp4dev (OAuth2 con Keycloak) → http://127.0.0.1:5080
	@$(MAKE) -C $(DIR_db) roles
	$(COMPOSE_DEV) up -d --build --wait
	@echo "Correo de desarrollo: http://127.0.0.1:5080 (make up vuelve a la configuración del .env)"

dev-mail-logs: ## Desarrollo: registros del servicio correo, Keycloak y smtp4dev
	$(COMPOSE_DEV) logs -f --tail=100 correo keycloak smtp4dev

dev-mail-down: ## Desarrollo: para Keycloak y smtp4dev y vuelve a la configuración del .env
	$(COMPOSE_DEV) rm -sf keycloak smtp4dev
	@$(MAKE) up


# Delegación

$(DE_APP):
	@$(MAKE) -C $(DIR_app) $@ $(RUTAS)

$(DE_WEB):
	@$(MAKE) -C $(DIR_web) $@

$(DE_LLM):
	@$(MAKE) -C $(DIR_llm) $@

$(addprefix setup-,$(PROYECTOS)): setup-%:
	@$(MAKE) -C $(DIR_$*) setup

$(addprefix run-,$(PROYECTOS)): run-%:
	@$(MAKE) -C $(DIR_$*) run

$(addprefix lint-,$(PROYECTOS)): lint-%:
	@$(MAKE) -C $(DIR_$*) lint

$(addprefix format-,$(PROYECTOS)): format-%:
	@$(MAKE) -C $(DIR_$*) format

$(addprefix test-,$(PROYECTOS)): test-%:
	@$(MAKE) -C $(DIR_$*) test

$(addprefix ci-,$(PROYECTOS)): ci-%:
	@$(MAKE) -C $(DIR_$*) ci

$(addprefix clean-,$(PROYECTOS)): clean-%:
	@$(MAKE) -C $(DIR_$*) clean

$(addprefix clean-all-,$(PROYECTOS)): clean-all-%:
	@$(MAKE) -C $(DIR_$*) clean-all
