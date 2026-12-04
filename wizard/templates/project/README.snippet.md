<!-- Apartado para el README del proyecto. Los de la carpeta de los certificados, el certificado HTTPS y la renovación solo valen si el proyecto usa los módulos pki y tls; los de Let's Encrypt y los certificados de cliente, si usa letsencrypt y mtls. Borra lo que no aplique. -->

## Instalación

En el servidor solo hacen falta `bash`, `openssl` y Docker. Nada se descarga al instalar, salvo la imagen de certbot si se elige Let's Encrypt.

### Antes de la primera instalación: la carpeta de los certificados

Las claves y los certificados (la CA interna, el certificado del dominio…) van en `../pki`, junto al repositorio y fuera de él. Los contenedores los leen con el grupo de esa carpeta, que no puede ser el de root. Se prepara una vez, con un grupo propio al que pertenezca quien instala:

```bash
sudo groupadd mi-proyecto-certs
sudo usermod -aG mi-proyecto-certs "$USER"    # después, cerrar la sesión y volver a entrar
sudo install -d -o "$USER" -g mi-proyecto-certs -m 750 ../pki
```

Si no existe, el asistente la crea al guardar, con el grupo principal de quien instala. Si es del grupo de root, se para y lo explica.

### Primera instalación

```bash
./env.sh
```

El asistente pregunta lo necesario, genera las claves y, tras enseñar un resumen y pedir confirmación, escribe el `.env`. Hasta que no se confirma no cambia nada en disco. Al terminar indica el siguiente paso.

### Cambiar algo después

```bash
./env.sh            # repasa todo; Enter acepta lo que ya había
./env.sh <paso>     # solo un paso; ./env.sh help lista los pasos
```

Repetir el asistente no cambia las claves ya generadas, salvo que se pida.

### Sin preguntas

```bash
./env.sh --yes                       # valores actuales o por defecto
./env.sh --answers respuestas.env    # respuestas en formato CLAVE=valor
./env.sh --dry-run                   # enseña el resumen y no guarda
```

### El certificado HTTPS

El asistente ofrece un certificado autofirmado por una CA interna (pruebas o intranet), el del organismo o, si el proyecto lo admite, uno de Let's Encrypt. El del organismo va en PEM: el certificado con los intermedios detrás y la clave sin contraseña; antes de instalarlo, el asistente comprueba que la clave es la suya, que no ha caducado y que vale para el dominio. Para cambiarlo después:

```bash
./env.sh tls                # o ./env.sh tls letsencrypt, para pedirlo a Let's Encrypt
```

Para Let's Encrypt, el dominio tiene que resolver al servidor en el DNS público y el puerto 80 tiene que ser accesible desde Internet. Si el proxy está en marcha, Let's Encrypt valida a través de él sin cortar el servicio; si no, certbot atiende él mismo el puerto 80 durante la petición. El entorno de pruebas sirve para comprobarlo sin gastar las peticiones del real; sus certificados no los aceptan los navegadores.

Con el autofirmado, los navegadores avisan hasta que se importa en cada equipo el certificado de la CA interna, `../pki/ca/internal.crt` (el asistente dice la ruta al terminar): por directiva de grupo en Windows, con `update-ca-certificates` en Debian y Ubuntu, y en el almacén propio de Firefox. Ese fichero es público; la clave de la CA (`internal.key`) no sale nunca de su carpeta.

### Renovación

```bash
./env.sh renew
```

Renueva el certificado autofirmado cuando le quedan menos de 30 días y el de Let's Encrypt cuando certbot lo decide (caduca a los 90 días); del certificado del organismo solo avisa. Si el certificado cambia, rehace lo que depende de él y recarga lo que el proyecto haya previsto. No pregunta nada y no toca el `.env`. Conviene programarlo una vez por semana en el `crontab -e` de quien instala:

```
17 4 * * 1  cd /ruta/del/proyecto && ./env.sh renew
```

### Certificados de cliente (mTLS)

Con mTLS, el servicio exige un certificado de cliente. El asistente crea la CA de clientes y el primer certificado: lo deja en `../pki/clients/client.p12`, con su contraseña en `../pki/clients/client.p12.pass` (el asistente dice las rutas al terminar). **Entrégalos por canales distintos**: el `.p12` por un lado y la contraseña por otro. Para emitir otro, `./env.sh mtls` y no reutilizar el actual: el anterior deja de admitirse.

### Dónde están las claves

Las claves generadas no se muestran por pantalla: se consultan en el `.env`, que solo puede leer el usuario que instala (permisos 600) y no se sube al repositorio.

### Copias

Cada vez que se guarda, el `.env` anterior queda en `.env.bak.<fecha>`. Lo que el asistente sustituye en la carpeta de los certificados queda en `../pki/.backup/<fecha>/`. De cada cosa se conservan las tres copias más recientes; llevan secretos.

### Comprobar la instalación

```bash
./env.sh check
```

Valida la configuración sin cambiar nada y termina con código 1 si algo falla; avisa también de los certificados que caducan pronto. Conviene lanzarlo antes de arrancar los servicios.
