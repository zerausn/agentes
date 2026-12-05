# Pipeline de descarga y transcodificación de crudos 4K (PC Linux)

**Última actualización:** 2026-12-05  
**Estado:** operativo; YouTube puede bloquear la respuesta durante minutos u horas.  
**Scripts canónicos:** `/home/zerausn/Desktop/Youtube/`  
**Copia versionada:** `scripts/linux/youtube_4k/`

---

## 1. Qué resuelve

El pipeline baja los videos públicos del canal en la mejor calidad disponible
(hasta 2160p), los deja como **crudos** en el disco de videos y después los
transcodifica a **MP4 H.264/AAC** para el resto del sistema de agentes.

La descarga y la transcodificación están separadas a propósito:

- El **paso 1** solo usa internet y deja archivos crudos verificables.
- El **paso 2** no usa internet y puede correr después, incluso sin wifi.
- Un fallo de YouTube nunca debe borrar entradas del registro ni forzar la
  pérdida de lo ya descargado.

## 2. Arquitectura en dos pasos

| Paso | Script | Entrada | Salida | Internet |
|---|---|---|---|---|
| 1 | `01_DESCARGAR_CRUDOS_4K.sh` | Registro de lotes + canal de YouTube | `dl_<vid>.mkv` + `dl_<vid>.json` | Sí |
| 2 | `02_TRANSCODIFICAR_CRUDOS_MP4.sh` | Crudos con sidecar `crudo_listo` | `<título>.mp4` H.264/AAC | No |

El paso 1 **no** marca el registro como `descargado`: eso lo hace el paso 2
cuando el MP4 final existe y es válido. Por eso el menú puede mostrar
`0 descargados` y varios crudos en `AQUÍ` al mismo tiempo. No es una pérdida de
estado.

## 3. Rutas

| Uso | Ruta |
|---|---|
| Disco de trabajo | `/mnt/Videos/antigravity/` |
| Crudos + sidecars | `/mnt/Videos/antigravity/crudos_descarga/` |
| MP4 finales | `/mnt/Videos/antigravity/crudos/` |
| Logs | `/mnt/Videos/antigravity/logs/` |
| Caché de yt-dlp | `/mnt/Videos/antigravity/cache/` |
| Temporales | `/mnt/Videos/antigravity/tmp/` |
| Registro compartido | `agentes/youtube_uploader/yt_lotes_registro_sin_limite.json` |
| Cookies anónimas | `agentes/youtube_uploader/credentials/cookies.txt` |
| Servidor bgutil | `/home/zerausn/bgutil-ytdlp-pot-provider/server/build/main.js` |

Regla: **ningún video, temporal o caché se escribe en `/home`**. En `/home`
solo viven el código, el venv y el JSON del registro (~360 KB).

## 4. Requisitos

- Python dentro del venv `agentes/.venv`.
- `yt-dlp` **2026.11.23** o superior (probado con esa versión).
- Node.js **v22.22.2** o superior; yt-dlp lo usa como runtime de JavaScript.
- `ffmpeg` y `ffprobe` (probado con ffmpeg 7.1.5).
- `bgutil-ytdlp-pot-provider` (plugin de yt-dlp). Si el servidor HTTP no está
  corriendo, el script intenta arrancarlo; el proveedor `script-node` también
  puede generar el token.
- Espacio libre mínimo: **15 GB** (configurable con `AGENTES_MIN_FREE_GB`).

## 5. Uso

```bash
# Menú interactivo con todos los meses
/home/zerausn/Desktop/Youtube/01_DESCARGAR_CRUDOS_4K.sh

# Un lote concreto
/home/zerausn/Desktop/Youtube/01_DESCARGAR_CRUDOS_4K.sh --mes 2026-11

# Todos los lotes pendientes, sin preguntar
/home/zerausn/Desktop/Youtube/01_DESCARGAR_CRUDOS_4K.sh --todos --si

# Todo lo que falte en este disco
/home/zerausn/Desktop/Youtube/01_DESCARGAR_CRUDOS_4K.sh --todo-local

# Simular sin descargar
/home/zerausn/Desktop/Youtube/01_DESCARGAR_CRUDOS_4K.sh --dry-run
```

Opciones principales:

| Opción | Efecto |
|---|---|
| `--mes YYYY-MM` | Descarga solo ese lote. |
| `--todos` | Todos los lotes pendientes del registro. |
| `--todo-local` | Todo lo que no esté ya en este disco. |
| `--limite N` | Máximo de videos en esta pasada. |
| `--altura N` | Altura máxima (default 2160). |
| `--sin-refrescar` | No escanear el canal con la API. |
| `--sin-sync` | No leer/escribir el registro en el Gist. |
| `--si` | No pedir confirmación. |
| `--dry-run` | Solo mostrar qué se descargaría. |

Después de descargar:

```bash
/home/zerausn/Desktop/Youtube/02_TRANSCODIFICAR_CRUDOS_MP4.sh
```

## 6. Flujo interno del paso 1

1. **Guardias de disco y lock.** Exige `/mnt/Videos` montado y escribible,
   bloquea una segunda instancia y avisa si el script original sigue activo.
2. **Registro y Gist.** Carga el registro local, hace `sync_pull()` si hay red
   y deja un marcador `.sync_pendiente` si no pudo sincronizar.
3. **Escaneo del canal.** `fetch_all_public_videos()` devuelve un
   `ChannelScan`. Si una página falla, el escaneo queda marcado como
   incompleto y **no se poda nada**.
4. **Pre-chequeo de procesamiento.** `split_unavailable()` consulta
   `videos().list(part="status,processingDetails")` en lotes de 50 y omite:
   - `processing` / `uploaded` → todavía no descargables.
   - `failed` / `rejected` / `deleted` → no disponibles.
5. **Preflight de formatos.** Prueba un video con `--simulate` sin descargar.
   Si YouTube devuelve cero formatos, espera y reintenta (ver sección 8).
6. **Descarga por video.** Prueba hasta 4 selectores, del más específico al
   más general. Los errores definitivos (`processing`, `video unavailable`,
   `private`, `members-only`) cortan los selectores restantes.
7. **Sidecar.** Solo cuando el archivo existe y es válido escribe
   `dl_<vid>.json` con `status: "crudo_listo"`.
8. **Guarda de bloqueo.** Si aparecen 3 `sin_formatos` consecutivos, espera
   y reintenta en vez de seguir fallando el lote en falso.

### Selectores

```text
1. bestvideo[height<=2160]+bestaudio[ext=m4a]/bestvideo[height<=2160]+bestaudio/bestvideo+bestaudio/best
2. bestvideo[height<=2160]+bestaudio/best
3. bestvideo+bestaudio/best
4. best
```

`ytdlp_base()` añade `--js-runtimes node`, `--retries 10`,
`--fragment-retries 10`, `--socket-timeout 30`, `--concurrent-fragments 4`,
`--merge-output-format mkv`, cookies y `--remote-components ejs:github`.

## 7. Estados

| Estado | Dónde vive | Significado |
|---|---|---|
| `pendiente` | Registro | Todavía no hay MP4 final. |
| `fallido` | Registro | Falló una pasada anterior; se puede reintentar. |
| `crudo_listo` | Sidecar `dl_<vid>.json` | El crudo está completo y verificado. |
| `descargado` | Registro | El paso 2 ya generó el MP4 final. |
| `sin_formatos` | Resultado en memoria | YouTube devolvió cero formatos; es temporal. |

Un crudo listo **no** cambia el estado del registro. El menú lo cuenta en la
columna `AQUÍ`, no en `DESC`.

## 8. Preflight y espera automática

Antes del primer video, `probe_formats()` consulta un video con `--simulate`.
Si detecta `Requested format is not available` o `No video formats found`,
`wait_for_youtube()` espera y vuelve a probar:

```text
1 min → 2 min → 5 min → 10 min → 20 min → 30 min
```

Si se recupera, empieza el lote. Si no, aborta **sin descargar nada y sin tocar
el registro**. Si el bloqueo aparece a mitad del lote, tras 3 fallos seguidos
espera igual; si se recupera, continúa con el siguiente video y deja el fallido
como pendiente para la próxima pasada.

Variables útiles:

```bash
# Acortar la espera para pruebas (segundos)
AGENTES_ESPERA_ESCALONES="2,3" ./01_DESCARGAR_CRUDOS_4K.sh --mes 2026-12 --limite 1 --si

# Forzar un cliente que devuelve cero formatos para probar el camino de fallo
AGENTES_PROBE_CLIENT=web ./01_DESCARGAR_CRUDOS_4K.sh --mes 2026-12 --limite 1 --si
```

## 9. Manejo de errores

### `Requested format is not available`

Significa que yt-dlp recibió **cero formatos**, no que el selector esté mal.
Causas documentadas:

1. **Falta de runtime de JavaScript.** Se corrige con `--js-runtimes node`,
   que el script ya pasa.
   - https://github.com/yt-dlp/yt-dlp/issues/18025
   - https://github.com/yt-dlp/yt-dlp/issues/17934
2. **Bloqueo temporal de YouTube (429 / soft block).** Devuelve cero formatos
   y se recupera solo. No hay duración oficial; los casos van de menos de un
   minuto a varias horas o días si se insiste.
   - https://github.com/yt-dlp/yt-dlp/wiki/FAQ#http-error-429-too-many-requests-or-402-payment-required
   - https://github.com/yt-dlp/yt-dlp/issues/7143
   - https://github.com/yt-dlp/yt-dlp/issues/13831
3. **Cliente de YouTube.** El 5-dic, con el mismo video:
   - `tv_samsung` → 2160p, funciona.
   - `web` y `web_safari` → cero formatos.
   - `mweb` → solo 360p.

   El script usa los clientes por defecto de yt-dlp, que ya incluyen
   `tv_samsung`, `visionos` y `web`. No se fuerza un cliente fijo.
4. **PO Token / bgutil.** El plugin instalado es 1.3.2 y el servidor 1.3.1;
   yt-dlp avisa que las versiones no coinciden. No fue la causa del bloqueo,
   pero conviene alinear ambos a 2.0.2 en una ventana de mantenimiento.

### `Estamos procesando el video` / `processing`

El video existe, pero YouTube todavía no lo procesó. No se puede arreglar
desde el descargador: hay que esperar o volver a subirlo desde el dispositivo
de origen. El pre-chequeo lo omite con aviso y no lo marca como fallido.

### `HTTP 429` o `Sign in to confirm you're not a bot`

Es un bloqueo por IP. El script espera y reintenta con el preflight. Si se
repite durante horas, conviene bajar la frecuencia, usar otra red o revisar
cookies/PO Token. No se debe insistir en bucle rápido.

### Aviso de versiones de bgutil

```text
plugin 1.3.2 / script 1.3.1
```

No impide descargar, pero yt-dlp no dará soporte si aparece un problema. La
última versión estable es **2.0.2** (plugin + servidor). La alineación queda
como tarea pendiente y debe probarse después.

## 10. Registro y Gist

- El registro tiene 17 meses y, al 5-dic-2026, **1433 entradas**:
  852 con MP4 final, 512 pendientes y 69 fallidas.
- `sync_registry_with_channel(..., prune=False)` solo **agrega** videos nuevos
  por defecto. La poda requiere `prune=True` y un `ChannelScan.complete`.
- Un escaneo incompleto (timeout, 404, token de página vencido) **nunca** borra
  entradas. La ausencia de un video en un escaneo parcial no prueba que ya no
  exista.
- Los videos ya descargados se conservan siempre.
- El Gist es la copia compartida. Si no hay red, el paso 1 deja
  `.sync_pendiente` y sincroniza en la siguiente ejecución con wifi.
- El estado `descargado` solo lo escribe el paso 2. Los crudos listos se
  cuentan por sidecar (`AQUÍ` en el menú).

## 11. Paso 2: transcodificación

`02_TRANSCODIFICAR_CRUDOS_MP4.sh`:

- Lee los sidecars `crudo_listo` y verifica que el crudo exista y sea legible.
- Si el crudo ya es **H.264 8-bit**, hace remux (`-c:v copy`) sin re-encodar.
- Si no, re-encodea con `libx264`, `-pix_fmt yuv420p`, preset `medium` y
  CRF 18 por defecto.
- Copia el audio si ya es AAC; si no, lo convierte a AAC 192k.
- Añade `-movflags +faststart`, valida duración y solo entonces reemplaza el
  MP4 final.
- Actualiza el registro a `descargado`, marca el sidecar y borra el crudo
  (salvo `--conservar`).
- Si no hay red, deja `.sync_pendiente` para que el paso 1 sincronice luego.

Opciones: `--mes`, `--limite`, `--conservar`, `--incluir-sin-sidecar`,
`--preset`, `--crf`, `--audio-bitrate`, `--nice`, `--sin-sync`, `--dry-run`.

## 12. Verificación del 2026-12-05

| Prueba | Resultado |
|---|---|
| Descarga `R_TGbunHOPY` | 26.8 MB en 22 s, AV1 1080p + AAC. |
| Descarga `FVQtJIuRGpc` | 204.9 MB en 30 s, VP9 1920p. |
| Descarga `PVtsQ8Ehbdo` | 721.1 MB en 3m 28s (717.4 MB video + 3.7 MB audio). |
| Preflight con la versión nueva | `✅ YouTube responde correctamente` y descarga real. |
| Camino de fallo | Esperas de 2 s y 3 s, aborta con código 1 y no descarga nada. |
| Pre-chequeo 2026-10 | 9 omitidos por `processing`, 15 pasan a descarga. |
| Pre-chequeo 2026-11 | 1 omitido (`LviELBBPMJ4`), 68 procesables. |
| `bash -n` / `py_compile` | OK. |

## 13. Incidente de las 10:12

- **10:08:36** se abrió Konsole con el script.
- **10:12:12** el primer video (`PVtsQ8Ehbdo`) devolvió cero formatos. Los
  selectores 1 y 2 fallaron con `Requested format is not available`.
- El usuario interrumpió con `Ctrl+C` en el selector 3; la guarda de 3 fallos
  consecutivos no llegó a activarse.
- **10:15** el mismo comando, con las mismas cookies y el mismo yt-dlp,
  funcionó y seleccionó `315+140-5` (2160p).
- **10:26** el script ya con preflight descargó ese mismo video: 721.1 MB.

**Conclusión:** fue un bloqueo temporal e intermitente de YouTube, no un error
de configuración. El proceso lanzado a las 10:08 ya tenía cargado el código
anterior; editar el archivo no cambia un proceso en ejecución. La ventana de
Konsole quedó abierta con `--hold`, pero sin proceso hijo: solo mostraba la
salida vieja.

## 14. Pendientes

1. **9 videos de 2026-10** siguen en `processing` desde octubre. Hay que
   re-subirlos desde el Note9; no se pueden descargar.
2. **`LviELBBPMJ4` (2026-11)** sigue en proceso en YouTube.
3. **Alinear bgutil** plugin y servidor a 2.0.2 y probar una descarga.
4. **Opcional:** añadir `--sleep-requests` y `--sleep-interval` para reducir
   la probabilidad de bloqueo en lotes largos.
5. **Opcional:** evaluar un fallback explícito de `player_client`
   (`tv_samsung` → `web_safari`/`mweb`) si un cliente devuelve cero formatos.
6. **Reanudar 2026-11** (67 pendientes, excluyendo `LviELBBPMJ4`) cuando
   YouTube esté estable.

## 15. Diagnóstico rápido

```bash
# Ver la versión de yt-dlp y Node
source /home/zerausn/Documents/Antigravity/agentes/.venv/bin/activate
python -m yt_dlp --version
node --version

# Ver el log de la última pasada
tail -100 /mnt/Videos/antigravity/logs/01_descargar.log

# Ver progreso por video
tail -20 /mnt/Videos/antigravity/logs/progreso_01.log

# Ver crudos listos
ls -lh /mnt/Videos/antigravity/crudos_descarga/dl_*.mkv

# Ver espacio
df -h /mnt/Videos

# Comprobar formatos sin descargar
python -m yt_dlp --simulate --js-runtimes node \
  --remote-components ejs:github \
  --cookies /home/zerausn/Documents/Antigravity/agentes/youtube_uploader/credentials/cookies.txt \
  -F "https://www.youtube.com/watch?v=PVtsQ8Ehbdo"
```

## 16. Referencias

- yt-dlp: <https://github.com/yt-dlp/yt-dlp>
- PO Token Guide: <https://github.com/yt-dlp/yt-dlp/wiki/PO-Token-Guide>
- EJS: <https://github.com/yt-dlp/ejs>
- bgutil-ytdlp-pot-provider: <https://github.com/Brainicism/bgutil-ytdlp-pot-provider>
- Issues citados: #18025, #18005, #17616, #17934, #17723, #18187, #7143, #13831.

---

**Nota de mantenimiento:** los scripts de `scripts/linux/youtube_4k/` son una
copia versionada de los que se ejecutan desde `/home/zerausn/Desktop/Youtube/`.
Si se edita uno, hay que sincronizar el otro antes de hacer commit.
