# Paridad con SensIA

El asistente de instalación de SensIA (`docs/research/sample-sensia/env.sh`) montado con wizard: las mismas preguntas, los mismos ficheros en la PKI y un `.env` con las mismas variables, nombres y orden. Las diferencias, una a una, están en [`docs/parity.md`](../../docs/parity.md#sensia).

| Fichero | Qué es |
|---|---|
| `env.sh` | Nombre, ajustes de los módulos (carpetas y nombres del original) y lista de pasos |
| `.env.schema` | Las 37 variables del original, con `@role` para las que rellena un módulo |
| `.env.example` | Generado con `./env.sh example` |
| `setup/internal-certs.sh` | Certificados del gRPC entre `backend-ws` y `backend-ner`, y la CA interna en cada servicio |
| `setup/admin.sh` | Email del administrador inicial |
| `setup/tracing.sh` | Variables de trazas según el perfil `obs` |
| `setup/reload.sh` | Recarga nginx y reinicia `backend-ws` o `backend-ner` cuando cambian sus certificados |
| `docker-compose.yml` | De pega: solo para que `./env.sh check` compare variables |
| `answers/` | Instalación típica y la variante más distinta (mTLS, OAuth2 y observabilidad) |

Para probarlo hace falta Docker (los pasos `letsencrypt` y `compose` lo necesitan):

```bash
./env.sh --answers answers/typical.env
./env.sh check
./env.sh tls             # cambia el certificado: rehace el keystore y recarga nginx
rm -rf .env .env.bak.* pki
```

La PKI queda en `pki/`, dentro del ejemplo e ignorada por git. En SensIA va en `../pki`, el valor por defecto de `WIZARD_PKI_DIR`.
