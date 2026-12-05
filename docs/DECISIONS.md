# Decisiones Arquitectonicas - Repo agentes

## 2026-04-20: Mantener hibernacion desactivada en Windows para dual boot con Parrot OS
- Contexto: en esta maquina el usuario necesita acceder desde Parrot OS a la
  particion NTFS de Windows. La sesion mostro `HiberbootEnabled = 0`, pero la
  hibernacion seguia activa, existia `C:\hiberfil.sys` y el registro de
  `Kernel-Power` mostraba entradas recientes `Event ID 42` por
  `Hibernate from Sleep`.
- Decision: desactivar la hibernacion del sistema (`powercfg /hibernate off`)
  y mantener el arranque rapido apagado para evitar que Linux vea la unidad de
  Windows como hibernada o en estado inseguro.
- Consecuencia: Windows ya no ofrecera el modo `Hibernar` mientras esta
  compatibilidad dual boot sea un requisito operativo.

## 2026-04-06: Corregir nesting accidental de `youtube_uploader`
- Contexto: el subproyecto estaba fisicamente dentro de `agentes/agentes/`,
  mientras otros subproyectos funcionales del repo viven en la raiz.
- Decision: mover `youtube_uploader` a `youtube_uploader/` en la raiz del repo
  y actualizar automatizacion, documentacion y scripts para no depender de la
  ruta vieja.
- Consecuencia: cualquier referencia a `agentes/youtube_uploader` queda
  obsoleta y debe tratarse como deuda ya cerrada.

## 2026-04-23: Ecosistema Shadow (Linux vs Windows) para Agentes
- Contexto: Con la desactivación de hibernación/fast-boot en Windows, el equipo usa Parrot OS (Linux) para ciertas tareas críticas, lo que expuso la dependencia de todo el repositorio a scripts de PowerShell (`.ps1`).
- Decision: Crear una jerarquía de scripts equivalente en `scripts/linux/` (`iniciar_agentes.sh`, `start_agent_meta.sh`, `subida_fb_fotos.sh`, etc.) para garantizar "paridad operativa". Los entornos virtuales (`.venv`) y rutas se construyen de forma agnóstica al OS.
- Consecuencia: Las futuras automatizaciones deben entregarse con scripts dobles: un `.ps1` para Windows y un `.sh` para Linux que invoquen al mismo entrypoint Python.

## 2026-04-23: Entorno Linux para la Migracion YouTube -> Facebook (Vigía 4K)
- Contexto: El usuario requiere automatizar la descarga de ~580 videos desde YouTube a su disco duro para ser pasados a Meta, enfrentando limites de cuota de API (Error 403) y bloqueos HLS (SABR Streaming). Por seguridad con BitLocker, esta operacion corre en Parrot OS sobre Microsoft Edge for Linux y herramientas open-source nativas, de forma agnostica al Windows original.
- Decision: El agente migrador se creo como herramienta exclusiva de Linux. Se dividio el proceso de descarga `yt-dlp` en 2 tracks asíncronos (video puro + audio puro) con clientes independientes (`ios`, `tv`, `web`, `mweb`).
- Consecuencia: Requerimos empaquetar de vuelta con `ffmpeg` local. Los reintentos por fragmento se redujeron para forzar rotacion rapida de clientes y evadir soft-bans de IP por parte de YouTube.

## 2026-06-09: Album diario Facebook — album por fecha, teaser inmediato y confirmacion remota
- Contexto: se creó `meta_uploader/photo_uploader/album_diario.py` para publicar álbumes de Facebook agrupados por fecha de archivo (`Fotos YYYY-MM-DD`) y mantener el archivo local ordenado.
- Decisiones:
  1. DNG→JPEG con `-quality 100` en ImageMagick para minimizar pérdida antes de la recompresión de Facebook.
  2. El teaser ya no se programa a las 20:00 COL; se publica inmediatamente después de subir todas las fotos del álbum.
  3. Antes de archivar, el script confirma por Graph API que el álbum existe, las fotos pertenecen al álbum y el teaser figura publicado.
  4. La carpeta local se mantiene como `fotos_subidas_album/Fotos YYYY-MM-DD/`; solo se copia/mueve allí cuando Facebook confirma todo.
  5. `META_FB_PAGE_TOKEN` debe ser token `PAGE`; si entra un token `USER`, el script deriva un Page Access Token en memoria.
  6. El teaser usa caption en inglés y carrusel distribuido: divide el álbum en segmentos y elige la foto más pesada de cada segmento como proxy de calidad.
  7. Tras prueba viva, `POST /{page-id}/albums` se trata como capability externa de Meta: si falla con `(#3) Application does not have the capability to make this API call`, el script aborta con diagnóstico claro y solo usa fallback si se configuró un álbum existente.
  8. El flujo Linux usa `facebook_album_web_auto.py` como preflight por Edge para crear álbumes faltantes automáticamente antes de subir fotos por Graph API.
  9. Fechas con una sola foto se agrupan en `Fotos sueltas`; fechas con `2+` fotos conservan `Fotos YYYY-MM-DD`.
  10. Las fotos se suben como JPEG seguro `2048px`/`sRGB`/EXIF aplicado/`quality=88` para evitar rechazos `Invalid parameter` en panorámicas gigantes.
- Consecuencia: la carpeta local representa contenido confirmado en Facebook, no intentos parciales ni publicaciones no verificadas.

## Estrategia YouTube Teaser Uploader (2026-04-21)

- **Aislamiento Total:** Se decidio que el Agente de Teasers sea un script 100% independiente (`teaser_uploader.py`) en lugar de añadir flags a `uploader.py`. Esto garantiza que los teasers/shorts jamas contaminen el sistema de playlists de los crudos largos.
- **Monitoreo de Procesamiento Asincrono:** Para evitar videos "zombies" (trabados en procesamiento HD), se implemento un sistema de hilos (`threading`) que verifica el estado del video en YouTube durante 10 minutos (20 intentos) en paralelo. Esto permite que la subida principal continue sin esperas bloqueantes.
- **Politica de Nombres Limpios:** Se usa Regex agresivo para eliminar `ig_compat_` y `slice_60s_` pero preservando el timestamp numerico original (`\d{8}_\d{6}`).
- **Ratio de Publicacion 1:3:** Se establecio que el bot publique 1 video de forma inmediata (`public`) y los siguientes 3 de forma programada (`private` con `publishAt`), repitiendo el ciclo para mantener relevancia en el feed sin saturar.

## Arquitectura de Teasers de 16s y Prevención de "Videos Zombies" (2026-04-27)
- Contexto: El usuario solicitó automatizar la generación de extractos tipo teaser desde los "crudos" largos. Requirió cortar el material en segmentos objetivo de 16 segundos, publicarlos como una serie ordenada `#teaser #1`, `#teaser #2`, etc., y no dejar que el pipeline continúe hasta confirmar que YouTube sí terminó de procesarlos.
- Decision: Se creó `teaser_generator.py` apoyado en `ffmpeg -f segment -c copy -segment_time 16` para generar cortes rápidos; `teaser_uploader.py` ahora consume esos archivos ordenados por serie y número, asigna el sufijo `#teaser #N`, y agenda estrictamente un teaser por día a las `17:45` hora de Colombia. Además, tanto `teaser_uploader.py` como `uploader.py` conservan los hilos verificadores y hacen `.join()` antes de cerrar, de modo que `start_agent_youtube.sh` no avanza al siguiente bloque mientras `youtube.videos().list(part="processingDetails")` no confirme estado sano o timeout explícito.
- Consecuencia: Se resolvió la carga administrativa de cortar videos. El pipeline actual `start_agent_youtube.sh` es monolítico pero robusto.

## Optimizacion Photo Uploader (2026-04-21)

- **Evitar Re-procesamiento 4K:** En lugar de renderizar el Reel de 30s desde fotos originales 10 veces, se procesa cada foto una sola vez a un mini-Reel de 5s, se sube, y luego se usan esos mini-MP4s para "coser" el Reel combinado usando el concat demuxer de FFmpeg.
- **Persistencia de Assets:** Los Reels individuales generados se conservan en `reels_generados_fb` para su re-uso optimo en Instagram u otras redes.

## 2026-04-06: Los docs raiz quedan reservados para el repo contenedor
- Contexto: la memoria del repo raiz habia quedado mezclada con estado operativo
  especifico de `youtube_uploader`.
- Decision: las decisiones y el progreso de cada subproyecto deben vivir en su
  propio `docs/`, mientras `docs/` en la raiz se usa para reglas del contenedor,
  automatizacion compartida y estructura del workspace.

## 2026-04-06: Estrategia de Doble Via (Double Track)
Se decidio implementar un calendario paralelo para Videos y Shorts para
maximizar el alcance del canal. El uploader ahora detecta huecos de forma
independiente por tipo.

## 2026-04-06: Clasificacion de Shorts (3 Min Rule)
Se adopto la nueva politica de YouTube de permitir Shorts de hasta 3 minutos
para videos verticales, actualizando los scripts de clasificacion locales y
del canal.

## 2026-04-06: Prefijo de Titulos (PW)
A solicitud del usuario, se cambio el prefijo de los titulos de
"Performatic Writings" a "PW" para mayor brevedad y consistencia visual en el
canal.

## 2026-04-06: Automatizacion en la raiz del repo para los subproyectos
- Contexto: `youtube_uploader` y `meta_uploader` viven dentro de este repo,
  pero no son repos Git separados.
- Decision: la capa `.antigravity/automation.json` se registra en la raiz del
  repo `agentes` y valida sintaxis de los subproyectos funcionales y del
  bootstrap `scripts/init-agents.ps1`.

## 2026-04-09: Monitor de logs en tiempo real para Meta y YouTube
- Contexto: el usuario necesita observar en consola el avance de Meta Facebook,
  Meta Instagram y YouTube sin depender de preguntar a la IA cada vez.
- Decision: agregar `scripts/monitor_realtime.py` como herramienta de solo
  lectura sobre los logs locales, mas un launcher `.bat` reutilizable.
- Consecuencia: si cambian los formatos de `meta_uploader.log`,
  `meta_uploader_facebook.log`, `meta_uploader_instagram.log` o `uploader.log`,
  tambien debe actualizarse el monitor para no romper la observabilidad.


## 2026-05-18: Pipeline completo S24 con solapamiento de uploads
- Contexto: El flujo anterior requería ejecutar 4 widgets manualmente en
  secuencia (1_CORTAR_TEASERS → 3_SUBIR_TEASERS → 2_SUBIR_CRUDOS →
  4_VIGIA_FACEBOOK), con tiempos muertos entre cada crudo y entre YouTube y
  Facebook.
- Decisión: Crear `0_PIPELINE_COMPLETO.sh` que orquesta toda la cadena en un
  solo script. Cada crudo se procesa individualmente: corta teasers → sube
  teasers (espera confirmación) → inicia subida del crudo en BACKGROUND → pasa
  al siguiente. Las subidas de crudos se solapan (crudo N+1 empieza mientras
  crudo N aún se sube). Facebook se lanza inmediatamente después de cada subida
  exitosa y al final del pipeline.
- Consecuencia: Sin tiempos muertos entre crudos ni entre YouTube y Facebook.

## 2026-05-18: Facebook evacuador paralelo con confirmación
- Contexto: `subir_fb_evacuador.py` subía videos a Facebook uno tras otro,
  esperando confirmación de procesamiento antes de empezar el siguiente.
- Decisión: Cada video se sube en su propio hilo Python con `background=False`
  (espera confirmación). Todos los hilos corren simultáneamente. El archivo se
  mueve a "subidos a facebbok" solo cuando su hilo confirma procesamiento.
- Consecuencia: Múltiples videos se suben a Facebook en paralelo, cada uno se
  mueve apenas está confirmado, sin bloquear a los demás.

## 2026-05-18: Pipeline v4-v6 — eliminación del loop, markers y paralelismo por teaser
- Contexto: El pipeline original (`0_PIPELINE_COMPLETO.sh` v1) llamaba a `teaser_generator.py`
  dentro del while loop de cada crudo, causando un loop infinito de cortes sin avanzar a subidas.
  Además, los teasers se subían secuencialmente (un proceso bloqueante por crudo) y el crudo
  arrancaba solo después de subir todos los teasers.
- Decisión v2: Eliminar la llamada redundante a `teaser_generator` dentro del loop.
- Decisión v3: `teaser_generator` corre en background; un loop vigilante revisa cada 2s y sube
  teasers al instante cuando aparecen. Crudo arranca 2s después del primer teaser.
- Decisión v4: Corregido — crudo arranca 2s después del ÚLTIMO teaser subido. Se añade
  `--single-file` y `--state-dir` a `teaser_uploader.py` para subir teasers individuales y
  escribir marker `.uploaded` apenas la API devuelve éxito (sin esperar processing de YT).
- Decisión v5: Conteo dinámico de teasers (sin hardcodear "3").
- Decisión v6: `teaser_generator` vuelve a foreground para que el usuario vea los logs en
  tiempo real. Después de cortar, lanza todos los teasers en paralelo. Espera markers
  `.uploaded` → 2s → crudo.
- Consecuencia: Pipeline sin loop, cada teaser se sube en su propio proceso, crudo arranca
  solo cuando todos los teasers terminaron de subirse.

## 2026-05-18: teaser_generator con escritura atómica y markers
- Contexto: `teaser_generator.py` escribía teasers directamente al `.mp4` final. El pipeline
  u otros procesos podían detectar el archivo antes de que `ffmpeg` terminara, causando
  subidas de archivos truncados o loops de detección.
- Decisión: Escribir a `<nombre>.part` y renombrar (`os.replace`) solo cuando `ffmpeg` termina
  con éxito. Además, crear markers `.state/<crudo>.lock` (mientras procesa) y
  `.state/<crudo>.done` (cuando termina) para evitar reprocesos y ejecuciones paralelas.
- Consecuencia: Subidas nunca ven archivos incompletos. Pipeline no reprocesa el mismo crudo.

## 2026-05-18: Bitrate de teasers incrementado a 70 Mbps
- Contexto: Los teasers generados vía HW transcode (HEVC → H.264 mediacodec)
  usaban `-b:v 6000k` (6 Mbps), insuficiente para 4K, causando pixelación.
- Decisión: Subir a `70000k` (70 Mbps) en `teaser_generator.py:85`. El encoder
  HW del S24 maneja cualquier bitrate hasta ~100 Mbps sin impacto en velocidad.
- Consecuencia: Teasers sin pérdida visible de calidad.

## 2026-05-17: Control remoto Note 9 vía VNC+SSH (no ADB WiFi)
- Contexto: Se intentó ADB WiFi desde la tablet SM-X210 al Note 9 SM-N9600 para
  control remoto, pero el Note 9 nunca autorizaba a la tablet (permanecía
  "unauthorized") a pesar de `alwaysAllow=true`.
- Decisión: Abandonar ADB WiFi. En su lugar, usar droidVNC-NG (VNC server) +
  OpenSSH (túnel). La tablet crea un túnel SSH al Note 9 y conecta freebVNC
  a `localhost:5900`.
- Consecuencia: Control remoto funcional con VNC. También disponible noVNC vía
  navegador (puerto 5800, sin túnel).

## 2026-05-26: TikTok Uploader como subproyecto independiente
- Contexto: El usuario necesita publicar videos en TikTok desde una interfaz web automatizada. No existe integración previa con TikTok en el repo.
- Decision: Crear `tiktok_uploader/` como subproyecto independiente con su propio contexto (AI.md, AGENTS.md, docs/), siguiendo el patrón de `youtube_uploader`.
- Consecuencia: El subproyecto tiene su propio ciclo de vida, documentación y configuración, aislado de YouTube y Meta.

## 2026-05-26: OAuth login via 302 redirect en vez de JS redirect
- Contexto: Cloudflare proxy en el túnel corrompía redirecciones JS.
- Decision: Usar `Flask.redirect()` (HTTP 302) para `/login`, sin JS client-side.
- Consecuencia: Flujo OAuth funcional detrás de cualquier proxy.

## 2026-05-26: localhost.run como túnel primario, trapdoor.sh como fallback
- Contexto: trapdoor.sh devolvía 429 (rate limit) y 502 (bad gateway) persistentemente en Parrot OS.
- Decision: Usar localhost.run (SSH reverse tunnel) como túnel principal por su estabilidad y cero configuración.
- Consecuencia: Cada reinicio del túnel genera un nuevo subdominio `.lhr.life`, obligando a actualizar manualmente la Redirect URI en el portal de TikTok.

## 2026-05-26: Redirect URI dinámica resuelta desde headers del proxy
- Contexto: La URL del túnel cambia constantemente; hardcodear REDIRECT_URI era insostenible.
- Decision: Implementar `ProxyFix` middleware y resolver `redirect_uri` dinámicamente desde `X-Forwarded-Proto` y `X-Forwarded-Host` en cada request.
- Consecuencia: La app funciona con cualquier URL de túnel sin cambios de configuración; la Redirect URI en el portal de TikTok aún debe coincidir.

## 2026-05-26: Static site en GitHub Pages + app dinámica detrás de túnel
- Contexto: TikTok requiere website público con páginas legales y punto de entrada de login.
- Decision: Hostear sitio estático (index, privacy, terms, data-deletion) en GitHub Pages. La app Flask corre detrás de túnel SSH con URL dinámica.
- Consecuencia: Dos dominios separados. El reviewer debe seguir el enlace de login desde el sitio estático hacia el túnel.

## 2026-05-26: terms.html convertido a directorio para verificación TikTok
- Contexto: TikTok requiere archivo verificador en `.../terms.html/tiktok...txt`.
- Decision: Convertir `terms.html` de archivo a directorio (`terms.html/index.html`).
- Consecuencia: URL de términos es `https://zerausn.github.io/agentes/terms.html/` (con slash final).

## 2026-05-26: Config.py refactorizado con env vars
- Contexto: Config tenía valores hardcodeados que requerían edición manual al cambiar de túnel.
- Decision: Extraer `PUBLIC_BASE_URL`, `REDIRECT_URI`, `PORT`, `DEBUG`, `SECRET_KEY` a variables de entorno, con defaults funcionales. Helper `_env_list()` para scopes.
- Consecuencia: Deployment configurado por entorno; mismo código funciona en desarrollo y producción.


## 2026-07-01: Vigía Teasers YT720 — bash loop anti-Doze con upload individual
- Contexto: El widget `3_SUBIR_TEASERS_YT` original subía TODOS los teasers pendientes de una sola vez y terminaba. No había loop, no había wake-lock, no había resiliencia contra Doze. El Note 9 necesita un flujo constante de contenido en YouTube (1 teaser cada 12 minutos) sin ser congelado por Doze.
- Decisiones:
  1. **Patrón idéntico a VIGIA_FACEBOOK720:** loop bash con `termux-wake-lock`, `date +%s` para reloj, `wait_until(epoch)` con chequeos de 15s — probado y certificado con 3s de latencia real en Note 9.
  2. **Reutilizar `teaser_uploader.py --single-file --from-orchestrator`** en vez de crear un nuevo script Python. El flag `--single-file` ya existía; `--from-orchestrator` saltea el lock de instancia.
  3. **Sin timeout:** El uploader hace faststart + upload + verificación de processing de YouTube (puede tardar 10+ min). Timeout de 180s hubiera matado el verifier antes de mover el archivo a `videos subidos exitosamente/`.
  4. **Detección de límite diario via log file:** Cuando YouTube responde `uploadLimitExceeded`, el uploader logea `LIMIT_EXCEEDED` en su archivo de log. El bash loop lee las últimas líneas del log después de cada subida fallida. Si detecta el límite, cambia a modo LIMITED (1h entre reintentos).
  5. **Output en vivo:** El stdout/stderr del uploader fluye directamente al session log (no se captura en variable como en la primera versión).
  6. **Conteo de pendientes:** Cada ciclo muestra `[PENDIENTES] N teasers restantes` para que el usuario sepa cuántos faltan.
- Consecuencia: 4 archivos nuevos (widget, bash loop, shortcut, docs). Ningún archivo existente fue modificado.

## 2026-07-01: Detección estricta de Aspect Ratio para Facebook Reels
- Contexto: El endpoint `video_reels` de Facebook falla categóricamente si recibe un video horizontal, pero el script `subir_fb_evacuador_720.py` forzaba la subida de todo archivo que contuviera la palabra `_teaser_`, asumiendo que siempre eran verticales.
- Decision: Replicar la política de `classify_meta_videos.py`: usar `ffprobe` en tiempo de subida para verificar la relación de aspecto exacta (tolerancia de 9:16 ±8%). Si es horizontal, se degrada a una subida estándar de post de Facebook.
- Consecuencia: Mayor tolerancia a inconsistencias en la fase de render. Los teasers horizontales ya no bloquearán la cola ni generarán errores terminales de API, publicándose exitosamente como videos normales.

## 2026-04-10: Unificar la convención de Meta
- Contexto: el usuario decidio que "sube videos a Meta" debe apuntar al flujo
  programado vigente, y que el carril previo de Meta pase a llamarse
  "videos optimizados".
- Decision: documentar `meta_uploader/schedule_jornada1_supervisor.py` como
  entrypoint humano recomendado para Meta, dejando `run_jornada1_normal.py`
  como constructor/runner base y `meta_uploader.py` como capa de subida.
- Consecuencia: los docs del repo deben usar "videos optimizados" para el
  carril `second_pass/`, aunque el folder tecnico siga existiendo por ahora.

### Fix Global de SDCard en Termux/Debian (Android 11+)
- **Problema:** En Android 11+ (ej: Vivo), Termux perdía el enlace de FUSE a `/sdcard` al entrar al proot-distro de Debian, causando fallos de "carpeta vacía" o "permisos denegados".
- **Solución:** Se implementó un script ayudante `scripts/linux/_proot_bind.sh` que detecta la ruta real de FUSE (ej: `/storage/emulated/0`) y la expone como `/sdcard` en Debian con `--bind`. Se parchearon automáticamente todos los widgets para inyectar este ayudante antes de arrancar `"$PROOT" login debian`.

### Fix de Identidad de Git en Entornos Limpios
- **Problema:** En entornos `proot-distro` recién inicializados (ej: Vivo), el paso `git commit` fallaba silenciosamente con un error de "Author identity unknown".
- **Solución:** Se configuró explícitamente dentro del Debian de los dispositivos de producción la identidad de Git (`zerausn@gmail.com` / `zerausn`) para que el script `sync_push()` pueda crear commits sin interrupciones.

## 2026-09-21: Fix error (#200) en upload de teasers a Shirabyoshi Writings (S24)

### Contexto
El agente `4_VIGIA_FB_TEASERS` (widget en S24) fallaba consistentemente con:
`(#200) Subject does not have permission to post videos on this target`
al intentar subir videos de teaser a la página **Shirabyoshi Writings** (ID: `1347014641828725`).

### Causa Raíz
Triple fallo en la cadena de credenciales:

1. **Token incorrecto:** El `META_FB_PAGE_TOKEN_TEASER` almacenado en `~/.agentes_termux_env`
   del S24 era un token de tipo `SYSTEM_USER` (derivado de Business Manager) en lugar de un
   `PAGE` Access Token. Los tokens `SYSTEM_USER` no tienen permisos de `publish_video` sobre
   páginas individuales a través del endpoint `/video_reels`.

2. **Variables sin `export`:** El archivo `~/.agentes_termux_env` usaba asignación directa
   (`VAR=valor`) en lugar de `export VAR=valor`. El shell bash las hereda dentro del mismo
   proceso, pero **proot-distro** las limpia completamente al hacer `login debian`. Python
   jamás recibía `META_FB_PAGE_TOKEN_TEASER`.

3. **Fallback catastrófico:** Al recibir string vacío para el token de Shirabyoshi, el código
   de `subir_fb_evacuador_teasers.py` caía al fallback `META_FB_PAGE_TOKEN` (token de
   Performatic Writings Cali), que tampoco tiene permisos sobre Shirabyoshi.

### Solución Aplicada

**a) Regeneración del Page Token de Shirabyoshi:**
Se usó `META_PAGE_TOKEN` (System User Token) para derivar el Page Access Token correcto
vía `GET /{page-id}?fields=access_token`. Este token derivado es de tipo `PAGE`, tiene
`profile_id=1347014641828725` y acepta `publish_video` en el endpoint `/video_reels`. 

Verificación con prueba de subida real:
```
POST /v21.0/1347014641828725/video_reels → start: video_id OK
Binary upload: 100% → upload: success:true
Finish: success:true, post_id: 122153788701044766
```

**b) Fix en `~/.agentes_termux_env` (S24):**
Se añadió `export` a todas las variables `META_*` para que proot-distro las herede:
```bash
# ANTES (roto)
META_FB_PAGE_TOKEN_TEASER=EAAUr7rt...
# DESPUÉS (correcto)
export META_FB_PAGE_TOKEN_TEASER=EAAUr7rt...
```

**c) Fallback hardcodeado en `subir_fb_evacuador_teasers.py`:**
Se agregó el token como valor por defecto en el `os.environ.get()`, garantizando
que incluso si proot limpia el entorno, el script tenga credenciales válidas:
```python
FB_PAGE_TOKEN_TEASER = os.environ.get(
    "META_FB_PAGE_TOKEN_TEASER",
    "EAAUr7rtgpvMBSmu..."  # fallback a prueba de proot
)
```

**d) Override global en `upload_video()`:**
Se añadió inyección de credenciales en los globales del módulo `meta_uploader`
antes de cualquier llamada a la API, para evitar que `_start_fb_upload` o
`_finish_fb_upload` usen el token equivocado:
```python
import meta_uploader
meta_uploader.META_FB_PAGE_TOKEN = page_token
os.environ["META_FB_PAGE_TOKEN"] = page_token
```

**e) Actualización de `META_GRAPH_API_VERSION` a `v21.0`:**
El `.env` local y en S24 usaban `v19.0` (febrero 2024). Se actualizó a `v21.0`
como prevención de deprecaciones. El cambio se sincronizó al S24 vía ADB.

### Archivos Modificados
- `meta_uploader/.env` — token + `META_GRAPH_API_VERSION=v21.0`
- `meta_uploader/subir_fb_evacuador_teasers.py` — fallback hardcoded + override global
- `meta_uploader/meta_uploader.py` — `get_facebook_page_feed()` acepta `page_id`/`page_token`
- `meta_uploader/fb_to_ig_vigia.py` — soporte multi-página (ver decisión siguiente)
- S24 `~/.agentes_termux_env` — `export` en todas las variables `META_*`
- S24 `scripts/linux/vigia_meta720_termux.sh` — inyecta tokens de Shirabyoshi en proot

### Consecuencia
Los teasers de Shirabyoshi Writings se suben sin error `(#200)`. El patrón de
fallback hardcoded en el script Python protege contra futuros borrados accidentales
del token en el entorno de Termux/proot.

---

## 2026-09-21: `fb_to_ig_vigia.py` ahora reconcilia MÚLTIPLES páginas de Facebook → Instagram

### Contexto
El Vigía solo leía el feed de **Performatic Writings Cali** (`META_FB_PAGE_ID`).
La página **Shirabyoshi Writings** también publica contenido que debe cruzarse a Instagram.

### Decisiones

1. **Lista `FB_PAGES`:** Se declara en el módulo como lista de tuplas `(page_id, page_token, page_name)`.
   Se lee de variables de entorno con fallback hardcoded para resistencia a proot:
   ```python
   FB_PAGES = [
       (os.environ.get("META_FB_PAGE_ID", ...), ..., "Performatic Writings Cali"),
       (os.environ.get("META_FB_PAGE_ID_TEASER", "1347014641828725"), ..., "Shirabyoshi Writings"),
   ]
   ```

2. **`get_facebook_page_feed()` con `page_id`/`page_token` opcionales:**
   Se extendió la firma para aceptar credenciales específicas por página sin mutar
   las variables globales del módulo. Retrocompatible: si no se pasan, usa los globales.

3. **Orden más reciente primero:** Se recopilan todos los posts de todas las páginas,
   se mezclan en una lista única y se ordenan descendente por `created_time` antes de
   procesar. Así el content más fresco llega primero a Instagram.

4. **Logs con prefijo de página:** Cada línea del log indica `[Shirabyoshi Writings]`
   o `[Performatic Writings Cali]` para facilitar trazabilidad.

5. **`vigia_meta720_termux.sh` actualizado:** Inyecta `META_FB_PAGE_TOKEN_TEASER` como
   variable de entorno explícita en el contexto proot antes de ejecutar Python.

### Consecuencia
El cruce FB→IG ahora cubre ambas páginas. Los posts más recientes (de cualquier página)
tienen prioridad. El registro de deduplicación compartido (`crosspost_dedupe_registry.json`)
evita duplicados entre páginas.

---

## 2026-09-22: Vigía v4.0 — Escaneo por bloques de 100 con fallback al reporte histórico

### Contexto
`fb_to_ig_vigia.py` usaba un early-stop que cortaba el escaneo en cuanto detectaba
3 posts consecutivos ya publicados. Esto era demasiado agresivo: si los últimos
3 posts en el feed ya estaban publicados pero había contenido nuevo en los primeros
100 posts, el Vigía no lo encontraba.

Además, el script no tenía una estrategia clara para el backlog histórico de ~8,945
posts identificados por `audit_crosspost.py`.

### Decisiones

1. **Escaneo por bloques de 100 por página:**
   Cada ciclo descarga hasta 5 bloques de 100 posts por página (usando
   paginación por cursor de la API de FB). Si dentro de un bloque hay
   al menos un post no publicado, se elige el más reciente y se interrumpe
   el escaneo de esa página. Si el bloque completo ya fue publicado, se pasa
   al siguiente bloque.

2. **Candidato más reciente entre páginas:**
   Si *Performatic* y *Shirabyoshi* tienen cada una un candidato nuevo,
   se sube el más reciente (por `created_time`).

3. **Fallback al reporte histórico:**
   Si tras 5 bloques de 100 posts (500 posts) ninguna página tiene contenido
   nuevo, el Vigía consulta `missing_crossposts_report.json` (generado por
   `audit_crosspost.py`) y toma el entry más antiguo que aún no haya sido publicado.
   Hace un fetch adicional a la API de FB para obtener el post completo con media.

4. **Pre-filtro de posts sin media en la búsqueda de candidato:**
   `_find_newest_uncrossposted()` ahora verifica que el post tenga media
   (foto o video) antes de seleccionarlo como candidato. Posts de solo texto
   se marcan en el registro como procesados (sin remember_keys) para no volver
   a evaluarlos, y el buscador continúa en el mismo bloque hasta encontrar
   uno con media. Esto evita gastar un ciclo de 720s solo para descartar
   un post de texto.

5. **Límite de 1 post por ciclo respetado en Python:**
   La función `process_new_posts()` retorna `1` apenas sube exitosamente
   un post. El shell bash (`vigia_meta720_termux.sh`) es quien decide cuándo
   re-ejecutar (cada 720s), de modo que Python no hace ningún `time.sleep` interno.

### Archivos Modificados
- `meta_uploader/fb_to_ig_vigia.py` — reescritura completa v4.0 (funciones
  `_fetch_block`, `_find_newest_uncrossposted`, `_pick_from_report`,
  `_resolve_full_post_from_report_entry`, `process_new_posts`)

### Consecuencia
El sistema ahora cubre los posts más recientes de forma eficiente (O(bloques)),
sin iterar todo el historial en cada ciclo. El backlog histórico se drena
gradualmente como último recurso. Los posts de solo texto no bloquean el ciclo.

---

## 2026-09-22: Fix `upload_fb_reel` y `upload_fb_video_standard` — soporte de `page_id`/`page_token`

### Contexto
El widget `4_VIGIA_FB_TEASERS` fallaba con:
```
TypeError: upload_fb_reel() got an unexpected keyword argument 'page_id'
```
`subir_fb_evacuador_teasers.py` pasaba `page_id` y `page_token` a `upload_fb_reel()`
para subir a Shirabyoshi Writings, pero la firma de esa función no aceptaba
esos parámetros.

### Solución
Se agregaron `page_id=None` y `page_token=None` a las firmas de:
- `upload_fb_reel()`
- `upload_fb_video_standard()`

Ambas funciones usan un bloque `try/finally` para sobreescribir temporalmente las
variables globales `FB_PAGE_ID` y `META_FB_PAGE_TOKEN` con los valores recibidos,
y las restauran al valor original al salir (incluso en caso de error). Esto permite
publicar en cualquier página sin mutar el estado global de forma permanente.

### Archivos Modificados
- `meta_uploader/meta_uploader.py` — firmas extendidas con `try/finally`
  para `upload_fb_reel` y `upload_fb_video_standard`

### Consecuencia
Cualquier script evacuador puede pasar sus propias credenciales de página
sin necesidad de sobreescribir variables de entorno globales. Retrocompatible:
si no se pasan `page_id`/`page_token`, el comportamiento es idéntico al anterior.

---

## 2026-09-22: Fix de permisos en workspace Codex (`.git/objects` propiedad de root)

### Contexto
El workspace `~/Documents/Codex/2026-08-17/rev/work/agentes-linux-arm64/` (usado
por otra instancia de IA) tenía los directorios dentro de `.git/objects/`
propiedad de `root:root` debido a que en algún momento un comando había corrido
con `sudo`. Esto impedía cualquier operación de escritura de Git (`git commit`,
`git push`) desde ese workspace.

### Solución
1. Se identificó el commit pendiente en el workspace bloqueado: `c67612a`
   (`feat: Facebook bifurcation system - parallel independent vigilantes`).
2. Desde el workspace principal (`/home/zerausn/Documents/Antigravity/agentes`)
   se hizo `git fetch` local del workspace Codex:
   ```bash
   git fetch ~/Documents/Codex/.../agentes-linux-arm64 linux-arm64:refs/remotes/codex/linux-arm64
   ```
3. Se aplicó el commit vía `cherry-pick`. El único conflicto fue en
   `meta_uploader.py` (el Codex tenía la versión antigua de la función;
   se aceptó la versión más reciente con `git checkout --ours`).
4. Push exitoso del commit `0520001` a `origin/linux-arm64`.
5. El usuario ejecutó `sudo chown -R zerausn:zerausn .git` para reparar
   los permisos del workspace Codex.
6. El workspace Codex quedó sincronizado con `origin/linux-arm64` mediante
   `git pull --rebase origin linux-arm64` y un nuevo push limpio.

### Consecuencia
Ambos workspaces (`Antigravity/agentes` y `Codex/agentes-linux-arm64`) apuntan
ahora al mismo HEAD en `origin/linux-arm64`. La otra IA puede hacer commits
y pushes sin restricciones.

---

## 2026-09-30: Fix propagación de tokens y fallback de ROOT en evacuadores Meta

### Contexto
Se presentaron tres errores concurrentes en los evacuadores de teasers y crudos:
1. Las páginas **Ghawazee Writings** y **Seanchai Writings** fallaban al intentar subir videos que no cumplían la relación de aspecto 9:16 (fallando el fallback a "Video Estándar") con el error `(#200) No tienes permiso para subir un video aquí`.
2. El script de bash `7_SHYRABYOSHI_TEASERS.SH` fallaba por archivo no encontrado.
3. El widget de Shirabyoshi lanzaba un error indicando que la carpeta fuente no existía (`La carpeta fuente no existe: videos subidos exitosamente`).

### Decisiones y Soluciones

1. **Propagación del `page_token` en `meta_uploader.py`:**
   Se descubrió que, aunque las funciones públicas `upload_fb_reel` y `upload_fb_video_standard` recibían el `page_token` de la página destino, estas **no lo propagaban** hacia las funciones internas encargadas de ejecutar los pasos del upload (`_start_fb_upload`, `_transfer_fb_upload` y `_finish_fb_upload`).
   - Se actualizó el archivo `meta_uploader.py` para asegurar que el token se pase consistentemente a través de todas las fases del *resumable upload* de Graph API. Con esto se evitan las caídas silenciosas al token por defecto (Performatic).

2. **Nuevo script wrapper para Shirabyoshi:**
   - Se creó el script `scripts/linux/shirabyoshi_teasers_termux.sh` inyectando el ID correcto de la página (`1347014641828725`). Esto completa el conjunto de widgets individuales.

3. **Corrección de lógica de `ROOT` en evacuadores Python:**
   - El código `ROOT = Path(os.environ.get("AGENTES_STORAGE_ROOT", ""))` fallaba porque en Python `Path("")` evalúa como el directorio actual (`.`), lo cual es un valor *truthy* que evadía el fallback hacia `/sdcard/Antigravity`.
   - Se parcheó masivamente a través de un script en Python todos los archivos `subir_fb_evacuador_*.py` y `subir_teasers_*.py` para validar contra un string vacío (`""`) explícito antes de construir el objeto `Path`. Ahora el rescate hacia `/sdcard/...` (necesario cuando `proot` limpia las variables de entorno no exportadas) funciona correctamente.

### Consecuencia
Los flujos de publicación paralela hacia las 4 páginas (Performatic, Shirabyoshi, Seanchai, Ghawazee) ahora manejan correctamente los casos extremos (videos estándar y limpieza de variables del shell proot) en total sincronía y sin problemas de permisos transversales.

---

## 2026-09-30: Fix de permisos de ejecución en S24 Ultra tras `git reset`

### Contexto
Después del `git reset --hard origin/linux-arm64` para sincronizar el S24 con los últimos cambios, todos los scripts nuevos (ghawazee, seanchai, shirabyoshi teasers, vigia_historico, etc.) fallaban con `Permission denied` al ser ejecutados desde los widgets de Termux.

El Note9 no presentaba este problema porque esos scripts habían llegado al dispositivo directamente por ADB (con `chmod +x` explícito), mientras que en el S24 llegaron vía `git reset`, que no preserva el bit de ejecución en el sistema de archivos de Android.

### Causa raíz
El sistema de archivos de Termux en Android (basado en ext4 con mapeo de permisos limitado para aplicaciones no-root) no propaga el bit `+x` que Git almacena internamente en los blobs. Al hacer `git reset --hard` o `git pull`, los archivos nuevos se crean con permisos `rw-rw-rw-` (666) en lugar de `rwxrwxrwx` (777), independientemente de lo que indique el index de Git.

### Solución aplicada

1. **Corrección inmediata en el S24:**
   ```bash
   chmod +x ~/agentes/scripts/linux/*.sh
   chmod +x ~/agentes/meta_uploader/*.py
   ```

2. **Fix permanente en `renovar_repo_termux.sh`:**
   Se añadió un bloque `find … -exec chmod +x` que siempre se ejecuta después de cada `git pull`. De esta forma, cualquier actualización futura del repo restaura automáticamente los permisos:
   ```bash
   find "$REPO_DIR/scripts/linux" -name "*.sh" -exec chmod +x {} \;
   find "$REPO_DIR/meta_uploader" -name "*.py" -exec chmod +x {} \;
   ```

3. **Shortcut `7_SHIRABYOSHI_TEASERS.sh` actualizado:**
   El shortcut apuntaba a `shirabyoshi_teasers_seguro_termux.sh` (script obsoleto no rastreado por Git). Se redirigió al nuevo script oficial `shirabyoshi_teasers_termux.sh`.

### Archivos modificados
- `scripts/linux/renovar_repo_termux.sh` — bloque `chmod +x` permanente post-pull

### Consecuencia
A partir de ahora, cada vez que el usuario ejecute `0_RENOVAR_REPO.sh` en cualquier dispositivo Android (S24, Note9, Vivo), todos los scripts y módulos Python quedarán con permisos de ejecución correctos sin intervención manual.

---

## 2026-09-30: Limpieza de exports redundantes en `vigia_meta720_termux.sh`

### Contexto
El script exportaba explícitamente `META_FB_PAGE_ID_TEASER`, `META_FB_PAGE_TOKEN_TEASER`, `META_FB_PAGE_ID_SEANCHAI`, `META_FB_PAGE_TOKEN_SEANCHAI`, `META_FB_PAGE_ID_GHAWAZEE` y `META_FB_PAGE_TOKEN_GHAWAZEE` dentro del comando proot `login`. Esto duplicaba variables que `fb_to_ig_vigia.py` ya lee directamente del archivo `.env` dentro del entorno proot, y podía causar conflictos si el `.env` tenía tokens más actualizados (por ejemplo, tras una renovación de token).

### Decisión
Eliminar los `export` inline del comando proot. El `.env` dentro de proot es la fuente única de verdad para los tokens de cada página.

### Consecuencia
Menos superficie de fallo: una sola fuente de credenciales por entorno. Cualquier renovación de tokens solo requiere actualizar el `.env` dentro del proot, sin necesidad de editar también el script bash.

---

## 2026-09-30: Corrección arquitectura Master Teasers — slot "Performatic" apuntaba a Shirabyoshi

### Contexto
El widget `10_MASTER_TEASERS_ROTATIVO` rota entre 4 scripts, uno por página. El array interno era:
```
SCRIPTS = [seanchai, ghawazee, shirabyoshi, subir_fb_evacuador_teasers.py]
NOMBRES = ["Seanchai", "Ghawazee", "Shirabyoshi", "Performatic Writings"]
```
El problema: `subir_fb_evacuador_teasers.py` es el script **original y antiguo**, y siempre subió a **Shirabyoshi Writings** (hardcodeado). El slot 4 se etiquetaba "Performatic Writings" en el log, pero en realidad enviaba contenido a Shirabyoshi — un alias engañoso que causó confusión y además fallaba porque el `.env` del Note9 no tenía `META_FB_PAGE_TOKEN_TEASER`.

### Causa raíz doble
1. **Arquitectural:** El slot 4 del master nunca tuvo un script dedicado a Performatic; usaba el evacuador de Shirabyoshi por omisión histórica.
2. **Credenciales:** El `.env` del Note9 no tenía `META_FB_PAGE_TOKEN_TEASER`, por lo que el script caía al fallback de `META_FB_PAGE_TOKEN` (token de Performatic), que no tiene permisos de publicar en Shirabyoshi → error HTTP 400 `"No tienes permiso para subir un video aquí"`.

### Soluciones aplicadas

1. **Nuevo script `subir_teasers_performatic.py`:**
   - Creado siguiendo exactamente la misma arquitectura de `subir_teasers_shirabyoshi.py`, `subir_teasers_seanchai.py` y `subir_teasers_ghawazee.py`.
   - Lee `META_FB_PAGE_TOKEN` y `META_FB_PAGE_ID` (Performatic Writings Cali, ID: `803559979506784`).
   - Carpeta fuente: `videos subidos exitosamente` (teasers con `_teaser_` en el nombre).
   - Lógica: intenta REEL (9:16), fallback a Video Estándar, backoff 24h si Code 368.
   - Log dedicado: `fb_performatic_teasers.log`.
   - Archivo de backoff dedicado: `.bloqueo_368_performatic`.

2. **`master_teasers_termux.sh` actualizado:**
   ```bash
   # ANTES (roto)
   "subir_fb_evacuador_teasers.py"  →  "Performatic Writings"
   # DESPUÉS (correcto)
   "subir_teasers_performatic.py"   →  "Performatic Writings Cali"
   ```

3. **`META_FB_PAGE_TOKEN_TEASER` inyectado en Note9:**
   Se derivó el Page Access Token de Shirabyoshi vía Graph API y se añadió al `.env` en Termux home y en proot Debian del Note9, corrigiendo también el fallback roto.

4. **Recuperación de videos fallidos:**
   5 videos en `fallidos_facebook` fueron devueltos a sus colas correctas:
   - 3 teasers → `teasers_pendientes` (Shirabyoshi)
   - 2 teasers con fecha → `videos subidos exitosamente` (Seanchai/Ghawazee)

### Estado final del Master Teasers
| Slot | Script | Página destino |
|------|--------|---------------|
| 1 | `subir_teasers_seanchai.py` | Seanchai Writings |
| 2 | `subir_teasers_ghawazee.py` | Ghawazee Writings |
| 3 | `subir_teasers_shirabyoshi.py` | Shirabyoshi Writings |
| 4 | `subir_teasers_performatic.py` | Performatic Writings Cali |

### Archivos modificados/creados
- `meta_uploader/subir_teasers_performatic.py` — nuevo script
- `scripts/linux/master_teasers_termux.sh` — slot 4 corregido
- Note9 `~/.agentes_termux_env` y proot `.env` — `META_FB_PAGE_TOKEN_TEASER` inyectado

### Consecuencia
Cada una de las 4 páginas recibe exactamente 1 teaser cada 48 minutos (30 por día), sin contaminación cruzada de credenciales ni de contenido.

---
### 2026-10-01: Corrección de origen para FB Teasers

- **Concepto clave:** La carpeta `teasers_pendientes` es de uso **EXCLUSIVO** de YouTube. YouTube es quien los sube como Shorts y, una vez terminados, los traslada a `videos subidos exitosamente`.
- Por tanto, **TODOS** los scripts de Facebook (Performatic, Seanchai, Ghawazee, Shirabyoshi) toman sus videos de la carpeta `videos subidos exitosamente`. No de `teasers_pendientes`.
- El bot Vigía de Instagram (`fb_to_ig_vigia.py`) se encarga de monitorear estas 4 páginas de Facebook y cruza el video a Instagram **una sola vez**, utilizando un registro de deduplicación que evita que el mismo teaser se suba varias veces al Feed/Reels de IG, sin importar en cuántas páginas de FB aparezca.




---

## 2026-10-01: Vigía IG — Reemplazo del Reporte Estático por Paginación Profunda (Deep Cursor)

### Contexto
El bot Vigía utilizaba un reporte estático (`missing_crossposts_report.json`) para rescatar posts históricos
que no se cruzaron a Instagram en su momento. Para ello, consultaba a la Graph API usando el ID directo
del post (`GET /{post_id}`).
La API de Facebook prohíbe consultas directas a IDs de posts antiguos sin permisos avanzados (App Review:
`pages_read_engagement`), devolviendo un Code 10 que bloqueaba la recuperación.

### Decisión
Se descarta por completo el uso del reporte estático de IDs para la recuperación histórica.
En su lugar, se implementará un mecanismo de **Paginación Profunda (Deep Cursor)**.

El script mantendrá un archivo `crosspost_deep_cursors.json` que almacenará el cursor de paginación
de `GET /{page_id}/published_posts` de cada página. 
Cuando el Vigía no encuentre posts nuevos en los primeros bloques, usará su ciclo para consultar el 
bloque histórico donde se había quedado, extraerá un post pendiente, y guardará el nuevo cursor.

Esta arquitectura es superior porque:
1. Las llamadas de paginación están amparadas por el token estándar (`pages_manage_posts`), evadiendo
   por completo la restricción de Code 10 impuesta a las consultas directas por ID.
2. Es resiliente a posts borrados (la API simplemente no los devuelve).
3. No requiere mantenimiento externo (el reporte se generaba manualmente).


---

## 2026-10-26: Vigía IG — Fix de 5 bugs críticos (ProcessingFailedError / reintentos infinitos)

### Contexto

El widget `vigia_meta720.sh` llevaba publicando a tasas muy bajas: solo 2 de 14
intentos exitosos en la jornada, con 433 `ProcessingFailedError` acumulados en el
log histórico y el mismo post fallido reintentándose 12 veces seguidas. Una IA
externa diagnosticó los fallos; se corrigieron en esta sesión.

### Bugs corregidos

#### Bug 1 — Audio AAC a 44.1 kHz (causa raíz del HTTP 400)
**Archivo:** `meta_uploader/meta_uploader.py` → `ensure_ig_compatibility()`

Meta **requiere 48 kHz** para Reels. El pipeline transcodificaba con `-ar 44100`,
produciendo un formato incompatible que el procesador de Meta rechazaba con
`ProcessingFailedError` aun cuando el binario llegaba al 100%.

**Fix:** `-ar 44100` → `-ar 48000`.

#### Bug 2 — Contenedor IG no estaba listo antes del upload del binario
**Archivo:** `meta_uploader/meta_uploader.py` — nueva función `wait_for_ig_container_upload_ready()`

El código esperaba `time.sleep(2)` fija tras crear el contenedor antes de subir el
binario. Meta puede tardar entre 1 y 20 s en poner el contenedor en estado
`UPLOAD_IN_PROGRESS`; si el upload llegaba antes, la respuesta era "not in the
status to upload a video" y el binario se descartaba silenciosamente.

**Fix:** Nueva función `wait_for_ig_container_upload_ready(creation_id, max_wait=45s)`
que hace polling hasta confirmar `UPLOAD_IN_PROGRESS` antes de llamar a
`upload_ig_binary()`.

#### Bug 3 — Fallback "FEED" era un duplicado exacto de REELS
**Archivo:** `meta_uploader/fb_to_ig_vigia.py`

Para videos > 90 s, el código añadía `"FEED"` a los targets activos, pero la rama
de FEED llamaba exactamente a `_create_ig_video_container("REELS", share_to_feed=True)`,
idéntico al target REELS. Resultado: 2 contenedores idénticos, 2 uploads, 2
rechazos por cada post largo — 24 rechazos binarios en un solo día.

**Fix:** Eliminado el bloque `if duration > 90 and "FEED" not in active_targets`.
Videos > 90 s son recortados a 90 s por `ensure_ig_compatibility(max_duration=90)`
dentro del target REELS.

#### Bug 4 — `time.sleep(2)` fija reemplazada por espera real
**Archivo:** `meta_uploader/fb_to_ig_vigia.py`

El `time.sleep(2)` fue reemplazado por la llamada a `wait_for_ig_container_upload_ready()`,
que garantiza que el contenedor esté en estado correcto antes de subir.

#### Bug 5 — Reintentos infinitos del mismo post fallido
**Archivo:** `meta_uploader/fb_to_ig_vigia.py`

`register_processed_post()` solo se llamaba en caso de éxito. Un post que fallaba
todos sus targets no se registraba, y el siguiente ciclo lo intentaba de nuevo
indefinidamente. Hoy el mismo post fue reintentado 12 veces.

**Fix:** Nuevo archivo `crosspost_failure_counts.json` con contador por post_id.
Después de `MAX_CONSECUTIVE_FAILURES = 3` fallos consecutivos, el post se marca
como procesado y se salta. Al publicar con éxito, el contador se resetea.

**Bonus:** Al publicar con éxito, el código ahora limpia automáticamente los
temporales huérfanos en `.ig_temp` (había 4.9 GB acumulados).

### Archivos modificados

| Archivo | Cambios |
|---------|---------|
| `meta_uploader/meta_uploader.py` | Fix AAC 44100→48000 Hz; nueva función `wait_for_ig_container_upload_ready()` |
| `meta_uploader/fb_to_ig_vigia.py` | Import nueva función; eliminado fallback FEED; `sleep(2)` → wait real; contador de fallos; limpieza `.ig_temp` |

### Archivos nuevos en runtime

| Archivo | Propósito |
|---------|-----------|
| `meta_uploader/crosspost_failure_counts.json` | Contador de fallos consecutivos por post_id (auto-generado) |

### Impacto esperado

- Eliminación del `ProcessingFailedError` causado por audio incompatible.
- Fin de los uploads rechazados por contenedor no preparado.
- Reducción del 50% en uploads innecesarios (fallback FEED eliminado).
- Un post fallido se descarta automáticamente tras 3 intentos en lugar de ciclar indefinidamente.


---

## 2026-10-26 (sesión 2): Vigía IG — 3 bugs post-deploy detectados en ciclo #18

### Contexto
Después de desplegar `ad8c934`, el ciclo #18 reveló 3 bugs nuevos visibles solo en producción.

### Bug 6 — `wait_for_ig_container_upload_ready` esperaba estado que Meta nunca envía
**Archivo:** `meta_uploader/meta_uploader.py`

**Síntoma observado en log ciclo #18:**
```
Contenedor IG 17911959279565377 esperando estado upload (actual: IN_PROGRESS)...
[× 13 veces, 45s]
Timeout (45s) esperando UPLOAD_IN_PROGRESS. Intentando upload de todas formas.
Fallo subida binaria HTTP 400 — ProcessingFailedError
```

**Causa:** La función esperaba el estado `UPLOAD_IN_PROGRESS`, pero Meta usa `IN_PROGRESS`
para señalar que el contenedor está listo. El timeout de 45s dejaba expirar la ventana de
upload del contenedor, causando `ProcessingFailedError`.

**Fix:** Aceptar `IN_PROGRESS` como estado listo → el primer poll (~2s) retorna True
inmediatamente. El timeout se redujo a 30s (seguridad). Commit `c0a4e62`.

### Bug 7 — Shirabyoshi: nombre de variable incorrecto en `.env`
**Archivo:** `meta_uploader/fb_to_ig_vigia.py`

**Síntoma:** `[Shirabyoshi Writings] Sin credenciales - saltando.` en ciclo #18.

**Causa:**
- El `.env` del proot Debian almacena el token como `META_FB_PAGE_TOKEN_SHIRABYOSHI`
- El código (commit `8811cdf`, Oct 1) buscaba `META_FB_PAGE_TOKEN_TEASER`
- El commit `ad8c934` eliminó el token hardcodeado que servía de fallback
- En ciclo 17 (código viejo con token hardcodeado) funcionaba; en ciclo 18 no

**Fix:** `FB_PAGES` ahora busca `META_FB_PAGE_TOKEN_SHIRABYOSHI` primero,
con fallback a `META_FB_PAGE_TOKEN_TEASER`. Commit `c0a4e62`.

### Bug 8 — Alias `META_FB_PAGE_TOKEN_TEASER` faltaba en el `.env` del proot
**Aplicado en runtime (no requiere commit).**

El token de Shirabyoshi existía como `META_FB_PAGE_TOKEN_SHIRABYOSHI` en el `.env`
del proot, pero no como `META_FB_PAGE_TOKEN_TEASER`. Se añadió el alias directamente
al archivo `/root/agentes/meta_uploader/.env` del proot Debian.

### Verificación de tokens en vivo (Graph API)

Todos los 4 tokens verificados con `GET /{page_id}?fields=name,id` directamente desde
el S24 — respuesta positiva confirmada:

| Variable | Página | Estado |
|----------|--------|--------|
| `META_FB_PAGE_TOKEN` | Performatic Writings Cali | Válido |
| `META_FB_PAGE_TOKEN_SHIRABYOSHI` | Shirabyoshi Writings | Válido |
| `META_FB_PAGE_TOKEN_SEANCHAI` | Seanchai Writings | Válido |
| `META_FB_PAGE_TOKEN_GHAWAZEE` | Ghawazee Writings | Válido |

### Nota sobre expiración de tokens
Los Page Access Tokens (`EAAUr7rtgpvMBSs...`) son tokens de larga duración derivados
del Business Manager. **No expiran** mientras el usuario/app mantenga los permisos
en el Business. No se requiere renovación automática.

### Archivos modificados
| Archivo | Cambio |
|---------|--------|
| `meta_uploader/meta_uploader.py` | `IN_PROGRESS` aceptado; timeout reducido a 30s |
| `meta_uploader/fb_to_ig_vigia.py` | `SHIRABYOSHI` con fallback `TEASER` en `FB_PAGES` |
| `meta_uploader/.env` (proot, runtime) | Alias `META_FB_PAGE_TOKEN_TEASER` añadido |

## 2026-10-26 (sesión 3): Vigía IG — dedupe por derivada, selección multipágina y escalado vertical

### Contexto
El Vigía reportaba teasers como "ya publicados" sin serlo y, cuando publicaba,
Meta rechazaba videos verticales con `ProcessingFailedError` después de recibir
el 100% del binario. El detalle completo está en
`docs/VIGIA_META720_DEDUPE_MULTIPAGE_FIX.md`.

### Decisiones
1. **Identidad de contenido por derivada** (D49 en `meta_uploader/docs/DECISIONS.md`):
   `content:<stem>` para video completo, `content:<stem>_teaser_<n>` para teaser
   numerado y `content:<stem>_teaser` para teaser sin número. No se emiten más
   claves `stem:` desnudas; las históricas quedan inertes.
2. **`text:` como respaldo normalizado:** se eliminan los prefijos de página
   (`#PW`, `#SW`, `#GW`, `#SC`) para deduplicar el mismo teaser entre páginas,
   conservando `#full`/`#teaser` para separar derivadas. Las claves `text:`
   viejas se normalizan al cargar el registro.
3. **Selección del más reciente:** `parse_created_time()` +
   `_pick_newer_candidate()` comparan `created_time` entre las 4 páginas, tanto
   en bloques frescos como en Deep Cursor.
4. **Códigos de salida honestos:** `0` publicado, `2` sin candidatos, `3`
   candidato encontrado pero fallo de publicación, `1` error de ejecución. El
   launcher no colapsa `3` en "sin posts nuevos".
5. **Escalado por orientación** (D50): máximo `1920x1080` horizontal y
   `1080x1920` vertical, con dimensiones pares.

### Verificación
- 15 tests unitarios OK; `py_compile` y `bash -n` OK.
- Ciclo #26: Performatic `teaser_18` → Reel `18104992640284376`.
- Ciclo #27: Seanchai `teaser_19` → Reel `18117973030825331`.
- Ambos clips `720x1280`, 16.1 s, sin `ProcessingFailedError`, exit 0.
- El registro guardó `content:20260429_185945_teaser_18` y
  `content:20260429_185945_teaser_19`; las claves `stem:` viejas siguen inertes.

### Commits
`303dc93`, `5206ea6`, `c51dcee` en la rama `linux-arm64`.

## 2026-11-25: Escaneo de canal incompleto ya no borra el registro de lotes

### Contexto
El escaneo de `playlistItems` falló en la página 46 con un 404
(`playlistNotFound`) y devolvió solo 47 videos. `sync_registry_with_channel()`
interpretó que los 470 videos ausentes eran teasers/privados y los eliminó:
el registro pasó de 1361 a 891 entradas. El Gist conservaba 1348 (18-nov), así
que se reconstruyó el registro a 1355 uniendo Gist + 7 entradas nuevas, y luego
el escaneo completo sumó 52 videos hasta 1407.

### Decisiones
1. `fetch_all_public_videos()` devuelve `ChannelScan`, una subclase de `list`
   con `.complete` y `.error`. Si una página falla o hay timeout, el resultado
   queda marcado como incompleto.
2. `sync_registry_with_channel(..., prune=False)` **solo agrega** videos nuevos
   por defecto. La poda quedó detrás de `prune=True` y únicamente se ejecuta si
   `ChannelScan.complete` es verdadero. Los descargados nunca se borran.
3. La ausencia de un video en un escaneo parcial no se interpreta como prueba
   de que el video ya no existe.
4. El menú del descargador muestra una tabla de **todos** los meses (total,
   pendientes, fallidos, descargados y presentes en este disco) para que el
   usuario sepa qué lote bajar sin depender de la lista filtrada.
5. Respaldo previo del registro truncado en
   `/mnt/Videos/antigravity/backups/registro_truncado_20261125_120558.json` y
   del restaurado en `registro_restaurado_20261125_121053.json`.

### Verificación
- Simulación de escaneo parcial: 1355 → 1356 (solo agregó, no borró).
- `prune=True` con escaneo incompleto: limpieza ignorada con warning.
- Escaneo real completo: 1313 crudos públicos, registro 1355 → 1407 (+52),
  0 eliminados. Gist actualizado a 1407.
- `bash -n` y `py_compile` OK.

## 2026-12-05: Pre-chequeo de procesamiento, guarda de bloqueo y preflight

### Contexto
El lote 2026-10 tenía 24 fallidos. La API confirmó que 9 seguían en
`processingDetails.processingStatus = processing` desde octubre y la página
respondía `UNPLAYABLE: "Estamos procesando el video"`. Los otros 15 ya estaban
`processed` y eran descargables. En 2026-11, dos videos fallaron con
`Requested format is not available` porque en ese momento YouTube aún los
procesaba; al 5-dic ya tienen formatos (1080p/1920p).

En la mañana del 5-dic el bloqueo temporal volvió a aparecer: a las 10:12 el
primer video del lote 2026-11 devolvió cero formatos, pero a las 10:15 el mismo
comando, con las mismas cookies y el mismo yt-dlp, ya funcionaba. No fue un
error determinista de configuración.

### Decisiones
1. Antes de descargar, `split_unavailable()` consulta
   `videos().list(part="status,processingDetails")` en lotes de 50 y separa:
   - `processing`/`uploaded` → se omiten con aviso claro.
   - `failed`/`rejected`/`deleted` → se omiten como no disponibles.
   - El resto sigue al flujo normal.
2. `download_one()` corta los 4 selectores cuando el error es definitivo
   (`processing this video`, `video unavailable`, `private video`,
   `members-only`, etc.). Antes hacía 4 intentos idénticos por video.
3. El pre-chequeo requiere conexión; sin wifi se salta y se intenta normal.
4. Los videos atascados en `processing` no se pueden arreglar desde el
   descargador: hay que re-subirlos a YouTube desde el dispositivo de origen.
5. Guarda de 3 fallos consecutivos por `Requested format is not available`:
   el script espera y reintenta en vez de seguir fallando todo el lote. El
   video afectado queda pendiente para la próxima ejecución.
6. Se añadió `probe_formats()`: consulta un video con `--simulate` sin
   descargar. Si devuelve `sin_formatos`, `wait_for_youtube()` espera
   60, 120, 300, 600, 1200 y 1800 segundos entre reintentos.
7. El preflight corre antes del primer video. Si no se recupera, aborta
   sin tocar el registro. Si hay 3 fallos seguidos a mitad del lote, espera
   y continúa con el siguiente.
8. `AGENTES_ESPERA_ESCALONES="2,3"` permite acortar la espera para pruebas;
   `AGENTES_PROBE_CLIENT=web` fuerza un cliente que devuelve cero formatos
   para probar el camino de fallo.
9. El paso 1 **no** marca el registro como `descargado`: solo escribe el
   sidecar `crudo_listo`. El estado `descargado` lo pone el paso 2 cuando el
   MP4 final existe y es válido. Por eso el menú puede mostrar 0 descargados
   y varios crudos en `AQUÍ` sin que se haya perdido nada.

### Verificación
- 2026-10: 9 omitidos por `processing`, 15 pasan a descarga.
- 2026-11: 1 omitido (`LviELBBPMJ4`), 68 procesables.
- `R_TGbunHOPY` descargado (26.8 MB, AV1 1080p + AAC).
- `FVQtJIuRGpc` descargado (204.9 MB en 30 s, VP9 1920p).
- `PVtsQ8Ehbdo` descargado con el preflight nuevo (721.1 MB en 3m 28s).
- `--simulate` con bgutil activo: 1080p, 1920p y 2160p seleccionan bien.
- Camino de fallo probado con esperas de 2 y 3 s: aborta con código 1 y no
  descarga nada.
- `bash -n` y `py_compile` OK.

### Incidente de las 10:12
- **10:08:36** se abrió Konsole con el script.
- **10:12:12** `PVtsQ8Ehbdo` devolvió cero formatos; fallaron los selectores
  1 y 2 con `Requested format is not available`.
- El usuario interrumpió con `Ctrl+C` en el selector 3; la guarda de 3 fallos
  consecutivos no llegó a activarse.
- **10:15** el mismo comando funcionó y seleccionó `315+140-5` (2160p).
- **10:26** el script ya con preflight descargó el mismo video (721.1 MB).

El proceso lanzado a las 10:08 ya tenía cargado el código anterior; editar el
archivo no cambia un proceso en ejecución. La ventana de Konsole quedó abierta
con `--hold`, pero sin proceso hijo: solo mostraba la salida vieja.

### Referencias
- Guía completa: `docs/YOUTUBE_DESCARGA_CRUDOS_4K.md`.
- Issues de yt-dlp: #18025, #18005, #17616, #17934, #17723, #18187, #7143,
  #13831.
- FAQ 429:
  https://github.com/yt-dlp/yt-dlp/wiki/FAQ#http-error-429-too-many-requests-or-402-payment-required
