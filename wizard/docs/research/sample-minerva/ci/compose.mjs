/*
 * Este archivo es parte del proyecto MinervA Chatbot.
 * Repositorio oficial: https://github.com/ctt-gob-es/minervachatbot
 *
 * MinervA Chatbot se distribuye bajo los términos de la Licencia Pública
 * de la Unión Europea (EUPL) v1.2
 *
 * Consulta el archivo LICENSE  en la raíz del proyecto para ver los
 * detalles legales completos, o visita:
 * https://joinup.ec.europa.eu/collection/eupl/eupl-text-eupl-12
 */

// Comprobaciones del compose de make ci. Lee el compose en JSON por la entrada estándar y se ejecuta desde la raíz del
// repositorio (lee los Dockerfile, chatbot/docker/php-fpm.conf y proxy/snippets/php.conf).
// Sin argumentos: bastionado, secretos y FastCGI. Con --gpu: solo la regla de la GPU.
// Uso: env $(CI_ENV) COMPOSE_PROFILES=llm,ollama,obs,generador docker compose config --format json | node ci/compose.mjs
// Uso: VIDEO_GID=<gid> RENDER_GID=<gid> docker compose [-f docker-compose.yml -f ollama/local/gpu-<tipo>.yml] \
//        config --format json | node ci/compose.mjs --gpu <cpu|nvidia|rocm|vulkan> [<VIDEO_GID> <RENDER_GID>]

import { readFileSync } from 'node:fs';
import { basename, resolve } from 'node:path';

// ---------------------------------------------------------------------------------------------------------------------
// Bastionado: lo que el manual técnico promete de cada contenedor. Sin root ni privileged, solo lectura, sin
// capacidades, con no-new-privileges y con límite de memoria, salvo ollama (necesita la de los modelos).

const SIN_LIMITE_DE_MEMORIA = new Set(['ollama']);

const esRoot = (usuario) => ['0', 'root'].includes(String(usuario).trim().split(':')[0]);

// El último USER de la etapa que se construye (build.target o la última); null si no lo cambia (se queda el de la
// imagen de partida, que se toma por root)
function usuarioDelDockerfile(build) {
  const lineas = readFileSync(resolve(build.context, build.dockerfile ?? 'Dockerfile'), 'utf8').split('\n');
  const etapas = [];
  lineas.forEach((l, i) => {
    const m = l.match(/^\s*FROM\s+\S+(?:\s+AS\s+(\S+))?/i);
    if (m) etapas.push({ inicio: i, nombre: m[1]?.toLowerCase() });
  });
  let n = etapas.length - 1;
  if (build.target) n = etapas.findIndex((e) => e.nombre === String(build.target).toLowerCase());
  if (n < 0) return null;
  const fin = etapas[n + 1]?.inicio ?? lineas.length;
  let usuario = null;
  for (const l of lineas.slice(etapas[n].inicio, fin)) {
    const m = l.match(/^\s*USER\s+(\S+)/i);
    if (m) usuario = m[1];
  }
  return usuario;
}

function bastionado(servicios) {
  const fallos = Object.keys(servicios).length ? [] : ['el compose no trae servicios'];
  // Los que usan una imagen que construye otro servicio del compose (queue con la de app) se miran con su Dockerfile
  const construidas = Object.fromEntries(
    Object.values(servicios).filter((s) => s.build && s.image).map((s) => [s.image, s.build]));
  for (const [nombre, s] of Object.entries(servicios)) {
    if (s.privileged === true) fallos.push(`${nombre}: privileged`);
    if (s.user !== undefined && s.user !== '') {
      if (esRoot(s.user)) fallos.push(`${nombre}: user «${s.user}» es root`);
    } else {
      const build = s.build ?? construidas[s.image];
      if (!build) {
        fallos.push(`${nombre}: sin user y con una imagen de fuera (pon el uid de la imagen en user:)`);
      } else {
        let usuario = null;
        try {
          usuario = usuarioDelDockerfile(build);
        } catch {
          fallos.push(`${nombre}: no se puede leer su Dockerfile`);
          continue;
        }
        if (usuario === null || esRoot(usuario)) fallos.push(`${nombre}: sin user y su Dockerfile acaba como root`);
      }
    }
    if (s.read_only !== true) fallos.push(`${nombre}: sin read_only`);
    if (!(s.cap_drop ?? []).includes('ALL')) fallos.push(`${nombre}: sin cap_drop ALL`);
    if (!(s.security_opt ?? []).some((o) => /^no-new-privileges(:true)?$/.test(o))) {
      fallos.push(`${nombre}: sin no-new-privileges`);
    }
    if (!SIN_LIMITE_DE_MEMORIA.has(nombre) && !(s.deploy?.resources?.limits?.memory ?? s.mem_limit)) {
      fallos.push(`${nombre}: sin límite de memoria`);
    }
  }
  return {
    fallos,
    error: 'Contenedores sin el bastionado del manual técnico:',
    bien: `Bastionado: ${Object.keys(servicios).length} servicios sin root ni privileged, en solo lectura, sin capacidades, con no-new-privileges y con límite de memoria (salvo ollama).`,
  };
}

// ---------------------------------------------------------------------------------------------------------------------
// Secretos: cada uno solo llega a los servicios que lo usan (mínimo privilegio). CI_ENV (Makefile) da a cada secreto
// un valor reconocible, «ci-secreto-<VARIABLE>»: además de los nombres, se busca cada valor en todo el servicio
// (entorno, volúmenes, órdenes…), así que un secreto pasado con otro nombre también cuenta.

const APP = ['app', 'queue', 'scheduler', 'reverb', 'migrate'];
// Por nombre de variable de entorno
const QUIEN = {
  APP_KEY: APP,
  DB_PASSWORD: APP,
  REVERB_APP_SECRET: ['app', 'scheduler', 'reverb'],
  MAIL_PASSWORD: ['app', 'queue'],
  MAIL_OAUTH_CLIENT_SECRET: ['app', 'queue'],
  MAIL_OAUTH_REFRESH_TOKEN: ['app', 'queue'],
  LLM_API_TOKEN: ['app', 'queue', 'llm', 'generador'],
  GENERADOR_TOKEN: ['generador', 'app', 'scheduler'],
  ADMIN_PASSWORD: ['migrate'],
  GF_SECURITY_ADMIN_PASSWORD: ['grafana'],
};
// Por valor (la variable del .env): la base de datos recibe su contraseña como MARIADB_PASSWORD, Grafana la suya como
// GF_SECURITY_ADMIN_PASSWORD y la clave de GCP se monta como fichero
const VALOR = {
  ...QUIEN,
  DB_PASSWORD: [...APP, 'db'],
  GF_SECURITY_ADMIN_PASSWORD: undefined,
  GRAFANA_PASSWORD: ['grafana'],
  GCP_KEY_FILE: ['llm'],
};
const marca = (clave) => `ci-secreto-${clave}`;

function secretos(servicios) {
  const fallos = [];
  for (const [nombre, servicio] of Object.entries(servicios)) {
    const entorno = Array.isArray(servicio.environment)
      ? servicio.environment.map((v) => v.split('=')[0])
      : Object.keys(servicio.environment ?? {});
    for (const clave of entorno) {
      if (QUIEN[clave] && !QUIEN[clave].includes(nombre)) fallos.push(`${nombre} recibe ${clave}`);
    }
  }
  for (const [nombre, servicio] of Object.entries(servicios)) {
    const entorno = servicio.environment ?? {};
    if (entorno.BROADCAST_CONNECTION === 'reverb' && !('REVERB_APP_SECRET' in entorno)) {
      fallos.push(`${nombre} emite por Reverb sin sus claves (no arrancaría)`);
    }
  }
  for (const [clave, permitidos] of Object.entries(QUIEN)) {
    for (const nombre of permitidos) {
      const entorno = servicios[nombre]?.environment;
      if (entorno && !(clave in entorno)) fallos.push(`${nombre} no recibe ${clave}`);
    }
  }
  const texto = Object.fromEntries(Object.entries(servicios).map(([nombre, s]) => [nombre, JSON.stringify(s)]));
  for (const [clave, permitidos] of Object.entries(VALOR)) {
    if (!permitidos) continue;
    for (const [nombre, contenido] of Object.entries(texto)) {
      const tiene = contenido.includes(marca(clave));
      if (tiene && !permitidos.includes(nombre)) {
        fallos.push(`${nombre} recibe el valor de ${clave} (con otro nombre o en otro sitio)`);
      }
      // Si falta en uno que debe tenerlo, CI_ENV no lleva el valor de prueba y la búsqueda no sirve
      if (!tiene && permitidos.includes(nombre)) {
        fallos.push(`${nombre} no recibe el valor de ${clave} (¿falta ${marca(clave)} en CI_ENV?)`);
      }
    }
  }
  return {
    fallos,
    error: 'Secretos fuera de su sitio en el compose:',
    bien: `Secretos por servicio: bien (${Object.keys(servicios).length} servicios).`,
  };
}

// ---------------------------------------------------------------------------------------------------------------------
// FastCGI: PHP-FPM solo atiende por un socket Unix que comparten app y proxy; ningún otro contenedor llega a él.

const VOLUMEN_FPM = 'fpm-socket';
const SOCKET_FPM = '/run/php-fpm/fpm.sock';

function fastcgi(servicios) {
  const fallos = [];
  for (const [nombre, servicio] of Object.entries(servicios)) {
    const monta = (servicio.volumes ?? []).some((v) => v.source === VOLUMEN_FPM);
    const debe = nombre === 'app' || nombre === 'proxy';
    if (monta !== debe) fallos.push(`${nombre} ${debe ? 'no monta' : 'monta'} el volumen ${VOLUMEN_FPM}`);
  }
  if ('web' in (servicios.app?.networks ?? {})) fallos.push('app está en la red web (el proxy le llega por el socket)');

  const fpm = readFileSync('chatbot/docker/php-fpm.conf', 'utf8');
  const listen = new RegExp(`^listen = ${SOCKET_FPM}$`, 'm');
  if (!listen.test(fpm)) fallos.push(`chatbot/docker/php-fpm.conf no escucha en ${SOCKET_FPM}`);
  // Tiene que ser el pool [www] de la imagen: con otro nombre sería un pool más y el [www] de zz-docker.conf seguiría
  // escuchando en el 9000. El listen del socket, dentro de [www]
  const secciones = [...fpm.matchAll(/^\[([^\]]+)\]\s*$/gm)].map((m) => ({ nombre: m[1].trim(), en: m.index }));
  const otras = secciones.filter((s) => s.nombre !== 'www' && s.nombre !== 'global').map((s) => s.nombre);
  if (otras.length) fallos.push(`chatbot/docker/php-fpm.conf define otros pools (${otras.join(', ')}): solo [www]`);
  const posListen = fpm.search(listen);
  const seccionDelListen = secciones.filter((s) => s.en < posListen).at(-1)?.nombre;
  if (seccionDelListen !== 'www') fallos.push('chatbot/docker/php-fpm.conf no pone el socket en el pool [www]');
  // php-fpm carga php-fpm.d/*.conf por orden alfabético y zz-docker.conf de la imagen oficial pone «listen = 9000»
  const destino = readFileSync('chatbot/Dockerfile', 'utf8')
    .match(/^COPY (?:--\S+ +)*docker\/php-fpm\.conf +(\S+)$/m)?.[1] ?? '';
  if (basename(destino) <= 'zz-docker.conf') fallos.push(`${destino || 'php-fpm.conf'} se carga antes que zz-docker.conf`);
  if (!readFileSync('proxy/snippets/php.conf', 'utf8').includes(`fastcgi_pass unix:${SOCKET_FPM};`)) {
    fallos.push(`proxy/snippets/php.conf no usa unix:${SOCKET_FPM}`);
  }
  return { fallos, error: 'FastCGI fuera del socket:', bien: 'FastCGI solo por el socket de app y proxy: bien.' };
}

// ---------------------------------------------------------------------------------------------------------------------
// GPU: llega al servicio ollama, que ejecuta los modelos, y a ningún otro (mínimo privilegio). Con rocm y vulkan,
// ollama tiene que estar justo en los grupos VIDEO_GID y RENDER_GID que se dieron al compose.

const DISPOSITIVOS = { cpu: [], nvidia: [], rocm: ['/dev/kfd', '/dev/dri'], vulkan: ['/dev/dri'] };

// Según la versión de compose, cada dispositivo es «origen:destino[:permisos]» o un objeto con source
const dispositivos = (s) => (s.devices ?? []).map((d) => (typeof d === 'string' ? d.split(':')[0] : d.source));
const reservaGpu = (s) => (s.deploy?.resources?.reservations?.devices ?? [])
  .some((d) => d.driver === 'nvidia' || (d.capabilities ?? []).flat().includes('gpu'));
// También gpus:, runtime: nvidia y privileged (este último ve todos los dispositivos del servidor)
const conGpu = (s) => reservaGpu(s) || dispositivos(s).some((d) => d === '/dev/kfd' || d.startsWith('/dev/dri'))
  || (s.gpus !== undefined && s.gpus !== null && s.gpus.length !== 0) || s.runtime === 'nvidia' || s.privileged === true;

function gpu(servicios, tipo, gidVideo, gidRender) {
  const { ollama, 'ollama-descarga': descarga } = servicios;
  const fallos = [];
  if (!ollama) {
    fallos.push('no está el servicio ollama (COMPOSE_PROFILES sin ollama)');
  } else {
    const tiene = dispositivos(ollama);
    for (const d of DISPOSITIVOS[tipo]) if (!tiene.includes(d)) fallos.push(`ollama no recibe ${d}`);
    const grupos = (ollama.group_add ?? []).map(String).sort();
    const esperados = DISPOSITIVOS[tipo].length ? [String(gidVideo), String(gidRender)].sort() : [];
    if (grupos.join(',') !== esperados.join(',')) {
      fallos.push(esperados.length
        ? `ollama está en los grupos ${grupos.join(', ') || 'ninguno'}; deben ser VIDEO_GID y RENDER_GID (${esperados.join(', ')})`
        : `ollama está en grupos del servidor (${grupos.join(', ')}) sin necesitarlos`);
    }
    if (tipo === 'nvidia' && !reservaGpu(ollama)) fallos.push('ollama no reserva la GPU NVIDIA');
    if (tipo === 'cpu' && conGpu(ollama)) fallos.push('ollama recibe una GPU sin pedirla');
    if (tipo === 'rocm' && !String(ollama.build?.args?.OLLAMA_IMAGEN ?? '').includes('-rocm')) {
      fallos.push('ollama no se construye con la imagen -rocm');
    }
    if (descarga && descarga.image !== ollama.image) fallos.push('ollama-descarga no usa la imagen que construye ollama');
  }
  if (descarga?.group_add?.length) fallos.push('ollama-descarga está en grupos del servidor');
  for (const [nombre, s] of Object.entries(servicios)) {
    if (nombre !== 'ollama' && conGpu(s)) fallos.push(`${nombre} recibe la GPU`);
  }
  return {
    fallos,
    error: `GPU fuera de su sitio en el compose (${tipo}):`,
    bien: tipo === 'cpu' ? 'GPU (cpu): en ningún servicio.' : `GPU (${tipo}): solo en ollama.`,
  };
}

// ---------------------------------------------------------------------------------------------------------------------

function uso() {
  console.error('Uso: docker compose config --format json | node ci/compose.mjs');
  console.error(`Uso: docker compose config --format json | node ci/compose.mjs --gpu <${Object.keys(DISPOSITIVOS).join('|')}> [<VIDEO_GID> <RENDER_GID>] (los gid, con rocm y vulkan)`);
  process.exit(2);
}

const args = process.argv.slice(2);
let reglas;
if (args.length === 0) {
  reglas = [bastionado, secretos, fastcgi];
} else if (args[0] === '--gpu' && args.length <= 4) {
  const [, tipo, gidVideo, gidRender] = args;
  if (!Object.hasOwn(DISPOSITIVOS, tipo ?? '') || (DISPOSITIVOS[tipo].length && !(gidVideo && gidRender))) uso();
  reglas = [(servicios) => gpu(servicios, tipo, gidVideo, gidRender)];
} else {
  uso();
}

const servicios = JSON.parse(readFileSync(0, 'utf8')).services ?? {};
let mal = false;
for (const regla of reglas) {
  const { fallos, error, bien } = regla(servicios);
  if (fallos.length) {
    console.error(`${error}\n  ${fallos.join('\n  ')}`);
    mal = true;
  } else {
    console.log(bien);
  }
}
process.exit(mal ? 1 : 0);
