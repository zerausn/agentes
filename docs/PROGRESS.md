# Estado de Progreso - Repo agentes

## Infraestructura del repo
- Se resolvio la parte de hibernacion de una incidencia operativa de dual boot
  Windows 11 + Parrot OS en esta maquina: Windows quedo con hibernacion
  desactivada, `HiberbootEnabled` confirmado en `0` y sin `hiberfil.sys`.
- En el mismo diagnostico se confirmo que `C:` sigue con BitLocker
  `FullyEncrypted` (`XTS-AES 128`) aunque la proteccion esta en `Off`; por eso
  el acceso transparente desde Parrot sigue requiriendo una decision aparte:
  descifrar completamente `C:` o usar una ruta Linux compatible con BitLocker.
- Se dejo trazabilidad local de la correccion en
  `workspace-local/fix_dualboot_windows_access.ps1` y su log asociado.
- **Ecosistema Dual-Boot Consolidado:** Se construyo una suite paralela de scripts Bash ubicados en `scripts/linux/` para proveer paridad operativa en Parrot OS frente a los scripts PowerShell originales de Windows.
  - Scripts generados: `iniciar_agentes.sh`, `mejorador.sh`, `monitor_logs.sh`, `procesamiento_masivo.sh`, `start_agent_meta.sh`, `start_agent_youtube.sh`, `subida_fb_fotos.sh`, `subida_yt_teaser.sh`, `vigia_meta.sh`.
  - El sistema detecta y activa automaticamente los entornos virtuales correctos para ambos ecosistemas.
- `youtube_uploader/` ya vive en la raiz del repo contenedor.
- Se eliminaron las referencias operativas al nesting accidental
  `agentes/agentes/youtube_uploader`.
- La automatizacion raiz ahora valida `youtube_uploader/`, `meta_uploader/` y
  `scripts/init-agents.ps1`.
- `meta_uploader/` ya tiene contexto local minimo y setup base, aunque su
  implementacion funcional sigue en desarrollo.
- Se agrego un monitor de logs en tiempo real para Meta y YouTube en
  `scripts/monitor_realtime.py`, con launcher `.bat` y nota para futuras IAs.
- La convencion operativa de Meta quedo unificada en documentacion: "sube
  videos a Meta" significa usar `schedule_jornada1_supervisor.py`, y el carril
  previo de Meta pasa a llamarse "videos optimizados" en los docs.

## Sincronizador Vigía: YouTube -> Facebook (Linux/4K)
- Se implemento `youtube_to_fb_watcher.py` en `youtube_uploader/` especificamente para el entorno **Linux (Parrot OS)**.
- **Filtrado:** Identifica videos publicos subidos antes del 1 de marzo de 2026 que aun no estan en `sync_history.json`.
- **Estrategia Anti-403 (SABR Streaming):** Para evadir los bloqueos persistentes de YouTube al descargar fragmentos (HLS/m3u8), se implemento una arquitectura de descargas de 3 pasos usando `yt-dlp` y `ffmpeg`:
  1. Descarga del video 4K (solo video) rotando clientes (`ios`, `tv`, `web`).
  2. Descarga del audio usando los mismos clientes con cookies de Microsoft Edge.
  3. Fusión (`ffmpeg -movflags +faststart`).
- **Resiliencia:** Reintentos limitados por fragmento (`--fragment-retries`, `--retries`) para permitir `fail-fast` y saltar al siguiente cliente `yt-dlp` disponible.
- **Archivos de control:** Trabaja de la mano con `checklist_sincronizacion.md` (como backup visual del lote) y guarda en el disco dual (`D69493CF9493B08B`).

## YouTube Teaser Uploader (Nuevo Agente)
- Se implemento `teaser_uploader.py` como un agente independiente y aislado.
- **Funcionalidad:** Recicla material de descarte de IG (60s slices) y los sube a YouTube.
- **Avances del 2026-04-27:** Se creó adicionalmente `teaser_generator.py` que fragmenta de manera programática en teasers objetivo de `16s` usando `ffmpeg` sin recodificar.
- **Aislamiento:** No interactua con el sistema de playlists de los crudos largos en metadatos, pero sí corren de forma secuencial (`Teaser` -> `Crudo`).
- **Nomenclatura (2026-04-27):** Detecta la secuencia numérica del archivo `_teaser_000`, `_teaser_001`, etc. para crear el sufijo final (ej. `#teaser #1`, `#teaser #2`).
- **Orden (2026-04-27):** La cola de teasers quedó ordenada por serie y número, evitando que un `#teaser #3` salga antes que su `#teaser #1`.
- **Monitoreo Cero Zombies (2026-04-27):** Ambos scripts de subida detienen la secuencia bash completamente usando `.join()` en sus verificadores paralelos. Ninguno cerrará el proceso hasta que YouTube API `processingDetails` reporte éxito, impidiendo generar colas de videos zombies en el fondo.
- **Programación Rígida (2026-04-27):** Ahora está configurado para programar rígidamente un teaser por día a las `17:45` hrs de Colombia, sin publicaciones inmediatas que rompan la secuencia.
- **Lanzadores:** Acceso indirecto por medio del archivo principal consolidado de carga: `start_agent_youtube.sh`.

## Optimizacion Meta (Photo Uploader)
- Rediseño del pipeline para evitar doble procesamiento de fotos 4K.
- Generacion de Reels individuales de 5s y concatenacion ultra-rapida de Reel combinado de 30s usando demuxer de FFmpeg.
- Carpeta de salida persistente para Reels generados: `reels_generados_fb`.


## Seguimiento operativo heredado de `youtube_uploader`

## Resumen de Inventario (Carpeta 1)
- Shorts detectados: 96
- Videos largos detectados: 24
- Procesados en esta sesion: 2 (y un tercero en curso)

## Calendario de Publicacion (Gaps llenos)
- 2026-04-06: OK (V:1 S:1)
- 2026-04-07: Short programado (borrador previo o nuevo)
- 2026-04-08: Short programado (ID: ctntHGdGY-o)
- 2026-04-09: Short programado (ID: Z9_qrkXMkHo - pendiente confirmar)

## Proximos huecos a llenar
- Shorts faltantes del 10 de abril al 4 de mayo.
- Videos largos a partir del 5 de mayo (cuando se agoten los ya programados).

## Estado de la cuota (4 cuentas)
- Cuenta 0: en uso.
- Cuentas 1, 2 y 3: disponibles.

## Infraestructura de automatizacion
- `.antigravity/automation.json` agregado en la raiz del repo.
- Workflow `agent-validate.yml` agregado para validar PRs sin depender solo
  del contexto Markdown.
- El flujo de publicacion automatica ya puede validar el subproyecto anidado
  antes de abrir una rama o PR.

## ARM64 movil: tablet Samsung `SM-X210`
- Validacion remota completada el `2026-04-27` sobre una tablet Samsung
  `SM-X210` (`Android 16`, `arm64-v8a`) con usuario Termux `u0_a309` e IP
  observada `192.168.1.7`.
- El dispositivo ya tenia `debian` y `debian-gui` dentro de `proot-distro`,
  pero `~/agentes` no existia y el home de Termux seguia casi vacio.
- Se subio por ADB un bundle filtrado de la rama `linux-arm64` a
  `/sdcard/Download/agentes-linux-arm64-samsung.tgz` y se extrajo en
  `~/agentes`.
- `scripts/linux/bootstrap_termux_arm64.sh` quedo mejorado para reinstalar en
  Debian, de forma idempotente, `yt-dlp` y las dependencias Python de
  `youtube_uploader/requirements.txt` y `meta_uploader/requirements.txt`.
- Tras correr `bash ~/agentes/scripts/linux/bootstrap_termux_arm64.sh generic`,
  la tablet quedo con:
  - `~/.termux/boot/start_sshd.sh`
  - `~/.shortcuts/Arrancar_SSH.sh`
  - `~/.shortcuts/Estado_Remoto.sh`
  - `~/.shortcuts/Monitor_Logs.sh`
  - `~/.shortcuts/Monitorear_Temperaturas.sh`
  - `~/.shortcuts/sincronizar_yt_a_fb.sh`
  - `~/.shortcuts/vigia_meta.sh`
  - `/root/agentes -> /data/data/com.termux/files/home/agentes`
- Verificacion funcional final:
  - `yt-dlp 2026.03.17` presente en `/usr/local/bin/yt-dlp`
  - imports `google.auth`, `googleapiclient`, `google_auth_oauthlib`,
    `requests` y `dotenv` correctos
  - `fb_to_ig_vigia.py --help` responde
  - dry-run del watcher movil: `352` videos pendientes y primera muestra
    `2026-02-19 - 20251108 182940`

## ARM64 movil: Samsung S24 Ultra `SM-S928B`
- Validacion remota completada el `2026-04-28` sobre un Samsung S24 Ultra
  `SM-S928B` (`Android 16`, `arm64-v8a`) por USB, con serial
  `RFCX91HV4GD` y usuario Termux `u0_a447`.
- El telefono solo tenia `com.termux.api` y `com.termux.x11`, asi que por ADB
  se instalaron `com.termux`, `com.termux.boot` y `com.termux.widget` desde
  APK local; antes hubo que desactivar temporalmente la verificacion de
  paquetes ADB porque devolvia `INSTALL_FAILED_VERIFICATION_FAILURE`.
- En el host Termux quedaron instalados `curl`, `git`, `openssh`,
  `proot-distro`, `rsync`, `tar` y `termux-api`, con
  `~/.ssh/authorized_keys` ya cableado para el host controlador.
- El puerto WiFi directo `10.44.0.1:8022` quedo filtrado, por lo que el acceso
  estable se termino resolviendo con:
  - `adb -s RFCX91HV4GD forward tcp:38022 tcp:8022`
  - `ssh -p 38022 u0_a447@127.0.0.1`
- Debian se instalo desde cero con `proot-distro install debian`; luego hubo
  que corregir su `resolv.conf` desde `8.8.8.8` y `8.8.4.4` hacia
  `192.168.248.58` y `192.168.248.37` para que `apt` resolviera en esta red.
- El repo `~/agentes` se rehidrato desde un bundle filtrado de la rama
  `linux-arm64` copiado por `scp`. Hallazgo importante: no usar
  `--strip-components=1` al extraer este tar, porque rompe rutas como
  `scripts/linux/` y `meta_uploader/`.
- Tras correr `bash ~/agentes/scripts/linux/bootstrap_termux_arm64.sh generic`,
  el S24 quedo con:
  - `~/.termux/boot/start_sshd.sh`
  - `~/.agentes_termux_env`
  - `~/.shortcuts/Arrancar_SSH.sh`
  - `~/.shortcuts/Estado_Remoto.sh`
  - `~/.shortcuts/Monitor_Logs.sh`
  - `~/.shortcuts/Monitorear_Temperaturas.sh`
  - `~/.shortcuts/sincronizar_yt_a_fb.sh`
  - `~/.shortcuts/vigia_meta.sh`
  - `/root/agentes -> /data/data/com.termux/files/home/agentes`
- Verificacion funcional final:
  - `Python 3.13.5`
  - `FFmpeg 7.1.3`
  - `Node v20.19.2`
  - `yt-dlp 2026.03.17`
  - imports `google.auth`, `googleapiclient`, `google_auth_oauthlib`,
    `requests` y `dotenv` correctos
  - `fb_to_ig_vigia.py --help` responde
  - dry-run del watcher movil con `AGENTES_SYNC_SEARCH_LIMIT=20`: `20`
    videos pendientes y primera muestra `2026-02-19 - 20251108 182940`

## Album Diario Facebook (album_diario.py)
- `meta_uploader/photo_uploader/album_diario.py` creado: álbum por fecha (`Fotos YYYY-MM-DD`), sube fotos y publica teaser carrusel inmediato.
- Calidad DNG→JPEG en `100` para máxima calidad antes de la recompresión de Facebook.
- Progreso visible por álbum: foto actual, porcentaje, fotos restantes, tiempo transcurrido y ETA.
- Confirmación remota antes de archivar: Graph API verifica álbum, IDs de fotos y teaser publicado.
- Carpeta local por álbum en `fotos_subidas_album/Fotos YYYY-MM-DD/` con `copy2`; solo se usa tras confirmar Facebook.
- Token operativo corregido: `META_FB_PAGE_TOKEN` debe ser token `PAGE`; si entra `USER`, el script deriva token de página en memoria.
- Teaser en inglés con headline fuerte, pregunta final y carrusel distribuido por segmentos, priorizando fotos más pesadas.

## Vivo V2058 — Widgets Vigía Facebook (4_VIGIA_FACEBOOK)
- **Problema:** `run-as com.termux` no puede acceder a `/sdcard/` en Vivo V2058 (restricción FUSE de Vivo). El staging en `$PR_ROOT/sdcard/` falla porque ese directorio tiene permisos `000`.
- **Solución:** Cambiar staging a `$PR_ROOT/root/antigravity_staging/` (escribible) y usar `AGENTES_STORAGE_ROOT=/root/antigravity_staging` dentro del proot.
- **Scripts corregidos:**
  - `4_VIGIA_FACEBOOK.sh` — copia todos los videos, ejecuta evacuador batch, copia resultados de vuelta.
  - `4_VIGIA_FACEBOOK720.sh` — procesa 1 video por vez con espera de 720s entre cada uno.
- **Prueba funcional exitosa (via ADB pipe):** video 180MB subido a Facebook desde proot con `AGENTES_STORAGE_ROOT=/root/antigravity_staging` — 1 éxito, 0 fallos.
- **Pendiente:** Probar desde el widget drawer de Termux (no se puede disparar desde ADB por FUSE). Los logs quedan en `~/antigravity_vigia.log` y `~/antigravity_vigia_720.log`.

## TikTok Uploader (tiktok_uploader/)
- `tiktok_uploader/` creado como subproyecto para publicar videos en TikTok via Content Posting API.
- App Flask con OAuth login (scopes: user.info.basic, video.upload, video.publish), subida y publicación de videos.
- App "Uploaderbot" registrada en TikTok Developers (client_key: `awhfxd65i4i468x8`).
- Website desplegado en GitHub Pages (`zerausn.github.io/agentes/`) con páginas legales, app icon y favicon.
- Verificación URL prefix completada (meta tag + TXT + redirect URL).
- Productos añadidos en portal: Login Kit, Content Posting API, Share Kit.
- Cuenta sandbox `performaticwritingscali` agregada como Target User.
- PR #3 mergeado a main con cambios de verificación TikTok.
- **App review rechazada 2 veces** (2026-06-18): 3 issues — login entry point, app icon, review description.
- Tunnel localhost.run activo como alternativa a trapdoor.sh (caído con 429/502).
- Rama `tiktok` creada con documentación completa del subproyecto.

## Fix Android Doze Mode — VIGIA_FACEBOOK720 (2026-06-21)
- **Problema diagnosticado:** `time.sleep(720)` en Python dentro de proot-distro
  se congelaba por Android Doze Mode. Ciclos reales: 62-90 min en vez de 12 min.
  Confirmado en logs del Note9.
- **Solución implementada:**
  1. `subir_fb_evacuador_720.py` — refactorizado para subir **1 video y retornar**
     (exit 0=ok, 2=vacío, 1=error). Sin `time.sleep` interno.
  2. `vigia_facebook720_termux.sh` — loop bash con `termux-wake-lock` +
     `wait_until(epoch)` basado en `date +%s` chequeando cada 15s.
     Si Doze pausa el proceso, al despertar ve que ya pasaron 720s y actúa
     inmediatamente.
- **Certificado con test real 720s en Note9:**
  - Tiempo planeado: 720s / Tiempo real: 723s / Diferencia: **3s** ✅
- **Archivos nuevos en repo:**
  - `meta_uploader/subir_fb_evacuador_720.py`
  - `scripts/linux/vigia_facebook720_termux.sh`
  - `scripts/linux/shortcut_4_VIGIA_FACEBOOK720.sh`
  - `docs/VIGIA_FACEBOOK720_DOZE_FIX.md`
- **Pendiente:** Implementar en S24 Ultra y Vivo (conectar vivo para deploy).

## Reparador ADB Vivo V2058 (2026-09-16)
- **Incidente:** 5 caídas consecutivas del Vivo (`V2058`/`34237840310037S`) por apagado — `adbd TCP` se resetea y el vigía TikTok queda con `Connection refused`/`rc=255`, fallando `MediaScanner broadcast` y `content query` (log: `Abortando share intent. No hay content URI`).
- **Fix manual aplicado 5×:** `adb -s 34237840310037S tcpip 5555` + `run-as com.termux adb connect 127.0.0.1:5555` con `TMPDIR=$PREFIX/tmp` (fix `cannot open /tmp/adb.*.log`). Verificado con `ADB_OK` + `Physical size: 1080x2408`. Tras última reparación ciclo #6 OK: `[TIKTOK_OK] completados_shirabyoshi/20260703_212505_teaser_1.mp4 | Pendientes 341`.
- **Script creado:** `scripts/linux/reparar_adb_vivo.sh` (mirror `~/Desktop/vivo/Reparar_ADB_Vivo.sh`) — 3 pasos automatizados + verificación vigía. Documentado en `docs/DECISIONS.md#2026-09-16`.
- **Estado al 2026-09-16:** ADB loopback OK, cola `subidos a tiktok` vacía (0 pendientes, 286 en `completados_shirabyoshi`), vigía requiere relanzar widget `6_SUBIR_TIKTOK_SHIRABYOSHI_180` tras cada apagado.

## Integracion de proveedores IA (2026-09-06)
- Las credenciales locales de DeepSeek, OpenRouter, B.AI y Groq fueron
  comprobadas contra sus endpoints de modelos sin guardar secretos en el repo.
- OpenRouter y Groq confirmaron `Responses API` y streaming SSE; DeepSeek
  confirma la API pero la cuenta responde `402 Insufficient Balance` al
  generar; B.AI gratuito confirma que necesita `chat/completions`.
- `~/.codex/config.toml` conserva OpenAI como predeterminado y ahora contiene
  `deepseek-alt`, `openrouter` y `groq` como proveedores alternativos.
- El catalogo de modelos personalizado de Codex se reconstruyo desde el
  catalogo embebido compatible de la CLI y contiene opciones de DeepSeek,
  OpenRouter y Groq.
- El source de Antigravity Manager incorpora el enrutamiento por proveedor y
  coste, junto con UI y refresco de modelos. El build frontend paso; `cargo
  check` queda bloqueado por Rust `1.85.1` frente a dependencias que requieren
  `1.88+`.
- La CLI de Codex aun muestra una discrepancia de migracion en `state_5.sqlite`
  y advertencias de plugins/MCP. Se documenta como bloqueo local, sin borrar
  estado ni credenciales.
- Detalle completo: `docs/PROVEEDORES_IA_CODEX_2026-09-06.md`.

## Actualización Vigía Meta (2026-09-30)
- **Monitoreo Multi-Página:** El script `fb_to_ig_vigia.py` fue actualizado para soportar la lectura secuencial del feed de múltiples páginas de Facebook en un solo ciclo.
- Se añadieron las cuentas de **Seanchai Writings** y **Ghawazee Writings** a la tupla `FB_PAGES` para un total de 4 páginas monitoreadas: Performatic, Shirabyoshi, Seanchai y Ghawazee.
- **Lógica del candidato global:** El script extrae un bloque (chunk) de posts de cada una de las 4 páginas y elige el candidato que sea cronológicamente el más reciente entre todas, antes de proceder a la validación y *crosspost* hacia Instagram.
- **Entorno Proot (S24):** El script bash asociado `vigia_meta720_termux.sh` se modificó para exportar correctamente los IDs y tokens de las 4 páginas (incluidos `META_FB_PAGE_ID_SEANCHAI` y `META_FB_PAGE_ID_GHAWAZEE`) dentro de la invocación proot del S24.
- Los cambios fueron desarrollados e inyectados directamente al Termux (S24 Ultra) vía ADB y respaldados en este repositorio local para mantener la paridad operativa.

## Fix de Tokens Internos y Rutas de Montaje (2026-09-30)
- **Propagación del Token de Página:** Las subidas asíncronas de Meta (Graph API) a páginas secundarias (Shirabyoshi, Seanchai, Ghawazee) fallaban cuando los videos requerían fallback a "Video Estándar". Se corrigió `meta_uploader.py` para asegurar que el `page_token` inyectado por los scripts individuales viaje hasta los métodos internos (`_start_fb_upload`, `_transfer_fb_upload`, `_finish_fb_upload`), evitando errores de permisos (`#200`).
- **Resolución de Carpeta Fuente en Proot:** Se solucionó el bug donde los scripts intentaban subir archivos desde el directorio de trabajo local (`.`) bajo entornos `proot-distro`. La evaluación `Path("")` se reemplazó por un chequeo estricto del string vacío para el envvar `AGENTES_STORAGE_ROOT`, restaurando exitosamente el comportamiento de fallback hacia `/sdcard/Antigravity`.
- **Scripts Completos:** Se añadió `scripts/linux/shirabyoshi_teasers_termux.sh` para completar los envoltorios individuales del S24. Todo fue inyectado y estabilizado vía ADB.

## Fix Permisos S24 Ultra y Limpieza Vigia (2026-09-30, noche)
- **Permisos +x en git reset:** Al sincronizar el S24 con `git reset --hard`, los scripts nuevos llegaban sin bit de ejecución (Android no preserva +x en el sistema de archivos de Termux). Se corrigió de forma permanente agregando `find … -exec chmod +x` al final de `renovar_repo_termux.sh`, para que toda actualización futura del repo restaure permisos automáticamente.
- **Shortcut 7_SHIRABYOSHI_TEASERS.sh:** Corregido para apuntar a `shirabyoshi_teasers_termux.sh` en lugar del obsoleto `shirabyoshi_teasers_seguro_termux.sh`.
- **Limpieza vigia_meta720_termux.sh:** Eliminados los exports inline de tokens `META_FB_PAGE_*` dentro de la llamada a proot, ya que `fb_to_ig_vigia.py` los lee directamente del `.env` interno de proot. Una sola fuente de verdad para credenciales.

## Fix Master Teasers + Script Performatic (2026-09-30, noche)
- **Problema identificado:** El slot "Performatic Writings" del `10_MASTER_TEASERS_ROTATIVO` apuntaba a `subir_fb_evacuador_teasers.py`, que en realidad siempre subía a **Shirabyoshi Writings**. El log mentía: decía "Turno de: Performatic Writings" pero el código mandaba el video a Shirabyoshi.
- **Error secundario:** El `.env` del Note9 no tenía `META_FB_PAGE_TOKEN_TEASER`, causando que el fallback cayera al token de Performatic, que no tiene permisos sobre Shirabyoshi → HTTP 400.
- **Creado `subir_teasers_performatic.py`:** Script dedicado a Performatic Writings Cali (ID: `803559979506784`). Misma arquitectura que los otros 3 scripts de página (REEL → Video Estándar → backoff 24h). Ya deployado en Note9 y en GitHub.
- **`master_teasers_termux.sh` corregido:** Slot 4 usa `subir_teasers_performatic.py`. Ahora las 4 páginas tienen scripts dedicados y sin ambigüedad.
- **Token Shirabyoshi inyectado en Note9:** `META_FB_PAGE_TOKEN_TEASER` añadido al `.env` en Termux y en el proot Debian del Note9.
- **5 videos recuperados:** Devueltos de `fallidos_facebook` a sus colas correctas.

## Fix Vigía Instagram — Posts Inaccesibles del Reporte Histórico (2026-10-01)

### Síntoma
El Vigía de Instagram (`fb_to_ig_vigia.py`) llevaba 6+ horas sin publicar nada.
El log mostraba:
```
Ninguno de los 5 bloques de ninguna pagina tenia posts nuevos. Consultando reporte historico...
Reporte historico: candidato sin publicar: 803559979506784_122153788701044766 (Performatic Writings Cali)
ERROR - No se pudo resolver el post del reporte via API. Abortando.
```
El ciclo terminaba con exit 0 (sin publicar nada).

### Causa raíz (Investigación en curso)
La función `_resolve_full_post_from_report_entry` llamaba a la API de Facebook con
`fields=attachments{media}` sobre un post ID específico. Facebook devolvía **HTTP 400 – Code 10**.
Se sospecha de un problema con los tokens (scopes faltantes, o tokens cruzados entre páginas), 
ya que la misma consulta sobre el feed reciente sí funciona.

### Solución aplicada (`fb_to_ig_vigia.py`)
Inicialmente se había modificado para marcar el post como procesado y saltarlo, pero **eso era destructivo**: 
si el error era del token, el Vigía descartaría silenciosamente miles de posts válidos del reporte histórico, 
marcando todo como procesado sin subir nada a Instagram.

Se revirtió esa lógica. Ahora, si recibe **HTTP 400/403/404**:
- Se genera un error claro en el log advirtiendo de un posible problema de token.
- **Se aborta el ciclo** para proteger el reporte histórico y NO quemar el listado de pendientes.

El usuario debe revisar y regenerar los tokens, o en su defecto modificar el script para que consulte 
el endpoint `/{page_id}/videos` en vez de buscar posts individuales.

### Archivo modificado
- `meta_uploader/fb_to_ig_vigia.py` — commit `c483513`

## Fix Vigía Meta720 — Dedupe por derivada, selección multipágina y transcode vertical (2026-10-26)

Detalle completo en `docs/VIGIA_META720_DEDUPE_MULTIPAGE_FIX.md`.

- **Dedupe:** `extract_content_keys()` pasó de emitir `stem:<stem>` a identidades
  por derivada: `content:<stem>` (video completo), `content:<stem>_teaser_<n>`
  (teaser numerado) y `content:<stem>_teaser` (teaser sin número). Las claves
  `stem:` viejas del registro quedan inertes; los prefijos de página (`#PW`,
  `#SW`, `#GW`, `#SC`) se normalizan en `text:` conservando `#full`/`#teaser`.
- **Selección multipágina:** el Vigía ya no se queda con el primer candidato de
  la primera página; compara `created_time` entre las 4 páginas y elige el más
  reciente, tanto en bloques frescos como en el rescate Deep Cursor.
- **Logs y exit codes:** los bloques resumen duplicados/sin media por motivo;
  `--once` distingue `0` publicado, `2` sin candidatos, `3` candidato con fallo
  de publicación y `1` error de ejecución. El launcher muestra los 4 casos.
- **Transcode vertical:** `ensure_ig_compatibility()` escala a `1920x1080`
  horizontal o `1080x1920` vertical. Un `720x1280` ya no se reduce a `608x1080`,
  que Meta rechazaba con `ProcessingFailedError` tras recibir el 100%.
- **Verificación:** 15 tests OK, `py_compile` y `bash -n` OK. En el S24, el
  ciclo #26 publicó Performatic `teaser_18` (Reel `18104992640284376`) y el
  ciclo #27 publicó Seanchai `teaser_19` (Reel `18117973030825331`), ambos
  `720x1280`, sin `ProcessingFailedError` y con exit 0.
- **Commits:** `303dc93` (fix), `5206ea6` y `c51dcee` (verificación).

## Pipeline de descarga 4K en PC — preflight y documentación (2026-12-05)

Detalle completo en `docs/YOUTUBE_DESCARGA_CRUDOS_4K.md`.

- **Pre-chequeo:** `split_unavailable()` omite videos en `processing`/
  `uploaded` y rechazados/eliminados antes de intentar descargar.
- **Corte de reintentos:** los errores definitivos de YouTube ya no repiten
  los 4 selectores por video.
- **Guarda de bloqueo:** 3 `sin_formatos` consecutivos activan una espera con
  reintentos; el video afectado queda pendiente y no se toca el registro.
- **Preflight:** antes del lote se prueba un video con `--simulate`; si YouTube
  devuelve cero formatos, espera 1, 2, 5, 10, 20 y 30 minutos.
- **Scripts versionados:** `scripts/linux/youtube_4k/` contiene copia de
  `01_DESCARGAR_CRUDOS_4K.sh` y `02_TRANSCODIFICAR_CRUDOS_MP4.sh`.
- **Verificación:** `PVtsQ8Ehbdo` descargado (721.1 MB en 3m 28s); camino de
  fallo probado con esperas de 2 y 3 s; `bash -n` y `py_compile` OK.
- **Pendientes:** 9 videos de 2026-10 atascados en `processing`,
  `LviELBBPMJ4` en proceso, alinear bgutil a 2.0.2 y reanudar 2026-11.
