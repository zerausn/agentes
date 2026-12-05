# Registro de Decisiones Tecnicas - YouTube Uploader

Este documento explica el por que de las decisiones clave tomadas en el
proyecto.

## 2026-04-15: Aislar el verificador post-upload del cliente de subida
- **Contexto:** el uploader lanzaba `wait_for_processing()` en un hilo de fondo
  reutilizando el mismo objeto `youtube` que seguia consumiendo
  `insert_request.next_chunk()`. En produccion esto disparo errores como
  `Resume Incomplete`, `WRONG_VERSION_NUMBER` y `BAD_LENGTH`, ademas de dejar
  subidas ambiguas y duplicados.
- **Decision:** crear el verificador post-upload con un cliente autenticado
  independiente para cada hilo de verificacion.
- **Motivo:** evitar que el polling de `videos.list` comparta la misma sesion
  HTTP de una subida resumible y corrompa respuestas entre requests
  concurrentes.

## 2026-04-15: Ignorar artefactos `faststart` en scanner y cola
- **Contexto:** un archivo temporal `*.faststart.tmp.*` llego a entrar al
  indice y termino subido como si fuera un video real, generando una copia
  procesada legitima pero con metadata contaminada.
- **Decision:** tratar los artefactos `faststart` como archivos efimeros: no se
  escanean, no entran a la cola de subida y su stem se normaliza si igual
  aparecen en metadata historica.
- **Motivo:** cortar de raiz la generacion de duplicados por archivos
  temporales y evitar titulos defectuosos en el canal.

## 2026-04-15: Rescate por stem canonico antes que borrado
- **Contexto:** el diagnostico bruto reportaba 31 videos `uploaded`, pero 28 de
  ellos ya tenian una copia hermana `processed` con el mismo stem de origen. El
  problema real no era "31 videos perdidos", sino una mezcla de duplicados
  atascados y copias buenas ya disponibles.
- **Decision:** introducir `rescue_stuck_processing.py` para reconciliar por
  stem canonico, reparar metadata/status de la copia buena cuando haga falta y
  limitar el `nudge` a los casos sin copia procesada.
- **Motivo:** rescatar el material existente sin borrar objetos de YouTube y
  sin depender de archivos locales que ya no estan en disco.

## 2026-04-14: Manejo de videos atascados (YouTube)
- **Contexto:** YouTube API a veces se atasca y deja los videos en estado
  `uploaded` pero nunca llega a `processed`. Al no poseer ya los videos
  originales (borrados de local), no nos es posible borrar en la plataforma y
  re-subirlos.
- **Decision:** ejecutar un metadata touch agregando o quitando un espacio
  invisible en la descripcion por API usando `nudge_stuck_videos.py`, y
  agregar `wait_for_processing` al uploader para verificar el resultado post-
  upload.
- **Motivo:** intentar reactivar el render sin borrar objetos del canal y dejar
  evidencia automatizada del estado real de procesamiento.

## 2026-04-08: No confundir `uploadLimitExceeded` con quota de credencial
- **Contexto:** el canal puede rechazar nuevas subidas o borradores aunque la
  credencial siga sana, y el uploader estaba rotando llaves igual que si fuera
  `quotaExceeded`.
- **Decision:** detener la jornada cuando aparezca `uploadLimitExceeded` y
  reservar la rotacion de credenciales solo para `quotaExceeded` o
  `rateLimitExceeded`.
- **Motivo:** no contaminar `quota_status.json` con falsos agotamientos y dejar
  claro que el siguiente paso operativo es programar o liberar borradores.

## 2026-04-08: Separar la prioridad de subida por carril
- **Contexto:** el uploader estaba ordenando toda la cola pendiente por peso
  global, mezclando `videos` y `shorts`.
- **Decision:** mantener dos colas separadas, una para `videos` y otra para
  `shorts`, ambas ordenadas por `size_mb` descendente.
- **Motivo:** conservar la regla de "mas pesados primero" dentro de cada tipo y
  al mismo tiempo respetar los huecos reales del calendario por carril.

## 2026-04-08: Elegir el siguiente carril por la fecha libre mas cercana
- **Contexto:** con colas separadas, el uploader necesita decidir cual carril
  atacar primero en cada iteracion.
- **Decision:** comparar la siguiente fecha libre de `video` y `short` usando
  el calendario local + YouTube; subir primero el carril con el hueco mas
  cercano. Si ambas fechas empatan, desempatar por el archivo mas pesado en
  cabeza de cola.
- **Motivo:** llenar antes el hueco operativo mas urgente sin perder la
  prioridad por peso dentro de cada carril.

## 2026-04-07: Reparar `uploader.py` sobre la base sana de `HEAD`
- **Contexto:** el working tree quedo con `uploader.py` truncado y sin
  compilar.
- **Decision:** reconstruir el archivo completo y conservar la mejora util del
  watchdog de progreso dentro de una version consistente.
- **Motivo:** recuperar un entrypoint ejecutable sin perder el diagnostico de
  bloqueos de subida.

## 2026-04-07: Raices de video configurables
- **Contexto:** varios scripts seguian amarrados a una ruta absoluta local.
- **Decision:** resolver las bibliotecas por `scanner.video_roots`,
  `YOUTUBE_UPLOADER_VIDEO_ROOTS` o inferencia desde el indice existente.
- **Motivo:** hacer el subproyecto portable entre maquinas y reorganizaciones de
  carpetas.

## 2026-04-07: Pipeline de metadatos auto-reparable
- **Contexto:** el flujo documentado no generaba siempre `type` ni
  `creation_date`, aunque el uploader los consumia.
- **Decision:** hacer que el scanner complete campos basicos, que
  `classify_local_videos.py` complete campos ricos y que `uploader.py` rellene
  faltantes antes de subir.
- **Motivo:** evitar titulos degradados, clasificaciones incompletas y
  dependencias fragiles del orden manual de ejecucion.

## 2026-04-07: Heuristica de borradores alineada con el prefijo `PW`
- **Contexto:** `schedule_drafts.py` seguia reconociendo solo el formato viejo
  "Performatic Writings".
- **Decision:** mover la heuristica de reconocimiento a `video_helpers.py` para
  aceptar formato actual, formato legacy y stems con timestamp.
- **Motivo:** impedir que borradores gestionados por el sistema queden marcados
  como privados intencionales.

## 2026-04-07: Segunda jornada separada para clipping local
- **Contexto:** se necesita mejorar videos localmente para una tanda posterior
  de publicacion, pero sin tocar la subida cruda ya operativa.
- **Decision:** crear `second_pass/` dentro de `youtube_uploader` y prohibir la
  incorporacion automatica de optimizados al indice principal.
- **Motivo:** evitar mezclar jornadas, permitir pruebas locales de clipping y
  mantener trazabilidad entre el material fuente y los derivados.

## 2026-04-07: Overrides de metadata por clip para la jornada 2
- **Contexto:** los clips optimizados necesitan un empaque distinto al titulo
  cronologico de la jornada 1.
- **Decision:** hacer que `video_helpers.py` y `uploader.py` acepten
  `title_override`, `description_override`, `tags_override` y overrides afines.
- **Motivo:** mejorar packaging y viralizacion sin alterar el comportamiento
  historico de los videos fuente.

## 2026-04-07: Scoring local orientado a retencion sin dependencias pesadas
- **Contexto:** el proyecto actual usa Python liviano y no debe depender de un
  stack ML obligatorio para funcionar.
- **Decision:** basar el primer clipping en `ffprobe` y `ffmpeg`, con bonus
  adicional si existe transcript sidecar.
- **Motivo:** obtener una segunda jornada util desde hoy, dejando Whisper, YOLO
  o detectores mas pesados como mejoras opcionales futuras.

## 2026-04-06: Mover `youtube_uploader` a la raiz del repo contenedor
- **Contexto:** el subproyecto habia quedado anidado por error dentro de
  `agentes/agentes/youtube_uploader`.
- **Decision:** ubicarlo en `youtube_uploader/` y reemplazar rutas historicas
  por rutas calculadas desde `__file__`.
- **Motivo:** evitar roturas al reorganizar el repo y alinear la estructura con
  la arquitectura declarada del workspace.

## 2026-04-06: Estrategia de doble via (double track)
- **Decision:** implementar calendarios paralelos para videos y shorts.
- **Motivo:** maximizar alcance y detectar huecos de programacion por tipo.

## 2026-04-06: Clasificacion de shorts (regla de 3 minutos)
- **Decision:** adoptar la politica nueva de YouTube para shorts verticales de
  hasta 3 minutos.
- **Motivo:** alinear la clasificacion local y la del canal con la politica
  vigente.

## 2026-04-06: Prefijo de titulos `PW`
- **Decision:** cambiar el prefijo de "Performatic Writings" a `PW`.
- **Motivo:** ganar brevedad y consistencia visual.

## 2026-04-17: Priorizar Títulos Limpios y Visibilidad de Playlist
- **Contexto:** El usuario solicitó eliminar la fecha redundante del título y asegurar que las redes sociales sean el único contenido de la descripción.
- **Decision:** Modificar `video_helpers.py` para usar f-strings simplificados y `manage_playlist.py` para forzar el estado `public` de la lista de reproducción.
- **Motivo:** Mejorar la estética del canal para SEO y asegurar que la playlist sea visible para espectadores externos sin intervención manual.

## 2026-07-01: Detección automática de HW encoding y stream copy en teaser_generator
- **Contexto:** El Note 9 (Exynos 9810) se ahogaba generando teasers porque `teaser_generator.py` forzaba `libx264` (software) para recortar videos que ya venían en h264+yuv420p (descargados de YouTube). Velocidad de 0.01x-0.17x, la mayoría de segmentos fallaban por thermal throttling.
- **Decision:** Modificar `build_ffmpeg_teaser_cmd()` para que: (1) si el source ya es h264+yuv420p con dimensiones pares, use `-c:v copy` (stream copy, instantáneo); (2) si no, y `h264_mediacodec` está disponible, lo use con `-b:v 20M`; (3) si no, caiga a `libx264` como antes. Se añadieron `detect_available_encoders()` y `probe_video_stream_info()` con caching.
- **Motivo:** Evitar re-codificar videos ya compatibles (pérdida de calidad + tiempo + thermal throttle). Aprovechar HW encoder MediaCodec en ARM64 cuando hay que re-codificar.

## 2026-08-07: Quitar `--force-ipv4` de yt-dlp por bot-check de YouTube
- **Contexto:** El 2026-08-07 todos los lotes del descargador (Note 9 y PC) fallaban con `Sign in to confirm you're not a bot` y `HTTP 429 Too Many Requests`. El registro ya no marcaba ningún descargado nuevo y los 5 videos del lote 2026-08 quedaron `fallido`.
- **Diagnóstico:** Se reprodujo el error en el PC y dentro del proot-Debian del Note 9 (serial 29396e8c1e3f7ece) con el yt-dlp más reciente (2026.07.04). La misma descarga sin `--force-ipv4` funcionó en ambos: 2160p, 168 MB en 75s en el Note 9. El flag fue añadido el 2026-07-07 (commit `cb83eebf`) y funcionó hasta el 2026-07-23; YouTube endureció la detección de bots sobre conexiones IPv4 forzadas.
- **Decision:** Eliminar `--force-ipv4` de los cuatro scripts que construyen comandos yt-dlp: `yt_downloader_lotes_sin_limite.py`, `yt_downloader_lotes.py`, `youtube_to_fb_watcher.py` y `youtube_to_fb_watcher_termux.py`. Dejar `--js-runtimes node` intacto.
- **Motivo:** `--force-ipv4` dispara el bot-check de YouTube y hace fallar el 100% de las descargas; sin él, las descargas funcionan sin cookies ni PO token.
- **Verificación:** probado en producción en el Note 9 con el lote 2026-08; descarga 4K completada (`Descarga OK 288.4 MB`) y transcodificación iniciada antes de detener la prueba manualmente.

## 2026-12-05: Escaneo incompleto no poda y pre-chequeo de procesamiento

- **Contexto:** un escaneo parcial del canal podía interpretar los videos
  ausentes como teasers/privados y borrar cientos de entradas del registro.
  Además, el lote 2026-10 tenía 9 videos atascados en `processing` desde
  octubre y el descargador repetía 4 selectores inútiles por video.
- **Decisión:** `fetch_all_public_videos()` devuelve `ChannelScan`, una lista
  que conserva `.complete` y `.error`. `sync_registry_with_channel()` solo
  agrega por defecto (`prune=False`); la poda requiere `prune=True` y un
  escaneo completo. Los descargados nunca se borran.
- **Pre-chequeo:** `split_unavailable()` consulta
  `videos().list(part="status,processingDetails")` en lotes de 50 y omite
  `processing`/`uploaded` y `failed`/`rejected`/`deleted`.
- **Guarda:** 3 fallos consecutivos por `Requested format is not available`
  activan una espera con reintentos; el video queda pendiente y el registro
  no se toca.
- **Estado:** `descargado` solo lo escribe el paso 2 (MP4 final). Los crudos
  listos se cuentan por sidecar `dl_<vid>.json` con `status: crudo_listo`.
- **Documentación:** `docs/YOUTUBE_DESCARGA_CRUDOS_4K.md`.
- **Verificación:** 2026-10 omite 9 y procesa 15; 2026-11 omite 1 y procesa
  68; `PVtsQ8Ehbdo` descargado (721.1 MB en 3m 28s); `bash -n` y
  `py_compile` OK.
