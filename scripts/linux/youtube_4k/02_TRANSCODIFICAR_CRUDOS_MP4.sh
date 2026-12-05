#!/usr/bin/env bash
# ============================================================
#  02_TRANSCODIFICAR_CRUDOS_MP4.sh
#
#  PASO 2 de 2 — SOLO TRANSCODIFICACIÓN (no usa internet).
#
#  - Toma los crudos que dejó 01_DESCARGAR_CRUDOS_4K.sh en:
#       /mnt/Videos/antigravity/crudos_descarga/
#  - Los convierte a MP4 H.264/AAC en:
#       /mnt/Videos/antigravity/crudos/
#  - Si el crudo ya es H.264 8-bit, hace remux (sin re-encodar).
#  - Actualiza el registro compartido y lo sincroniza con GitHub
#    Gist solo si hay red; si no, deja un marcador para el paso 1.
#  - Borra el crudo después de transcribir (salvo --conservar).
#
#  En /home SOLO se lee el código/venv y se actualiza el registro
#  compartido (un JSON de ~350 KB). Nunca se escriben videos,
#  temporales ni caché en /home.
#  - El script original Bajar_Youtube_4K_PC_VIDEOS.sh NO se toca.
#
#  Uso:
#     ./02_TRANSCODIFICAR_CRUDOS_MP4.sh
#     ./02_TRANSCODIFICAR_CRUDOS_MP4.sh --mes 2026-06
#     ./02_TRANSCODIFICAR_CRUDOS_MP4.sh --limite 5 --dry-run
#     ./02_TRANSCODIFICAR_CRUDOS_MP4.sh --conservar
#
#  Opciones:
#     --mes YYYY-MM       procesar solo ese lote
#     --limite N          máximo de videos en esta pasada
#     --conservar         no borrar el crudo después de transcribir
#     --incluir-sin-sidecar  procesar crudos sin .json (usar registro)
#     --preset NOMBRE     preset de libx264 (default medium)
#     --crf N             CRF de libx264 (default 18)
#     --audio-bitrate B   bitrate AAC (default 192k)
#     --nice N            prioridad del ffmpeg (default 10)
#     --sin-sync          no intentar sincronizar el Gist ahora
#     --forzar            ignorar el aviso de otra transcodificación
#     --dry-run           solo mostrar qué se transcribiría
# ============================================================

set -euo pipefail

VIDEOS_MOUNT="/mnt/Videos"
VIDEOS_ROOT="$VIDEOS_MOUNT/antigravity"
DEST_DIR="$VIDEOS_ROOT/crudos"
RAW_DIR="$VIDEOS_ROOT/crudos_descarga"
LOG_DIR="$VIDEOS_ROOT/logs"
CACHE_DIR="$VIDEOS_ROOT/cache"
TMP_DIR="$VIDEOS_ROOT/tmp"
LOCK_DIR="$VIDEOS_ROOT/.locks/02_transcodificar.lock"
LOG_FILE="$LOG_DIR/02_transcodificar.log"

AGENTES_DIR="/home/zerausn/Documents/Antigravity/agentes"
YOUTUBE_DIR="$AGENTES_DIR/youtube_uploader"
VENV_DIR="$AGENTES_DIR/.venv"
REGISTRY="$YOUTUBE_DIR/yt_lotes_registro_sin_limite.json"

PY_TMP=""

cleanup() {
    [ -n "${PY_TMP:-}" ] && rm -f "$PY_TMP" 2>/dev/null || true
    rm -rf "$LOCK_DIR" 2>/dev/null || true
}
trap cleanup EXIT INT TERM

echo "============================================================"
echo "  02 — TRANSCODIFICAR CRUDOS A MP4 (sin wifi)"
echo "============================================================"

# ── 1) El disco de videos debe estar montado y escribible ───
if ! mountpoint -q "$VIDEOS_MOUNT"; then
    echo "[ERROR] $VIDEOS_MOUNT no está montado."
    echo "        Conecta o monta el disco de Videos y vuelve a intentar."
    [ -t 0 ] && read -r -p "Enter para cerrar..." || true
    exit 1
fi
if [ ! -w "$VIDEOS_MOUNT" ]; then
    echo "[ERROR] $VIDEOS_MOUNT no es escribible por el usuario $USER."
    [ -t 0 ] && read -r -p "Enter para cerrar..." || true
    exit 1
fi

mkdir -p "$DEST_DIR" "$RAW_DIR" "$LOG_DIR" "$CACHE_DIR" "$TMP_DIR" "$(dirname "$LOCK_DIR")"

# ── Guardia: ningún dato pesado puede quedar fuera de /mnt/Videos ──
check_videos_path() {
    local label="$1" path="$2" real
    real="$(readlink -f "$path" 2>/dev/null || true)"
    case "$real" in
        "$(readlink -f "$VIDEOS_MOUNT")"/*) ;;
        *)
            echo "[ERROR] $label no está dentro de $VIDEOS_MOUNT:"
            echo "        $path"
            exit 1
            ;;
    esac
}
check_videos_path "Crudos" "$RAW_DIR"
check_videos_path "MP4 finales" "$DEST_DIR"
check_videos_path "Logs" "$LOG_DIR"
check_videos_path "Caché" "$CACHE_DIR"
check_videos_path "Temporales" "$TMP_DIR"
check_videos_path "Lock" "$LOCK_DIR"

export TMPDIR="$TMP_DIR"
export XDG_CACHE_HOME="$CACHE_DIR"
export PYTHONDONTWRITEBYTECODE=1
# Sin buffer: el progreso debe verse en pantalla y en el log al instante.
export PYTHONUNBUFFERED=1

check_videos_path "TMPDIR" "$TMPDIR"
check_videos_path "XDG_CACHE_HOME" "$XDG_CACHE_HOME"

exec > >(tee -a "$LOG_FILE") 2>&1

# ── 2) Lock de instancia única ───────────────────────────────
if ! mkdir "$LOCK_DIR" 2>/dev/null; then
    old_pid="$(cat "$LOCK_DIR/pid" 2>/dev/null || true)"
    if [ -n "$old_pid" ] && kill -0 "$old_pid" 2>/dev/null; then
        echo "[ERROR] Ya hay una transcodificación activa (PID $old_pid)."
        echo "        Espera a que termine antes de lanzar otra."
        [ -t 0 ] && read -r -p "Enter para cerrar..." || true
        exit 1
    fi
    echo "[WARN] Lock anterior sin proceso activo; limpiando."
    rm -rf "$LOCK_DIR"
    mkdir "$LOCK_DIR"
fi
printf "%s\n" "$$" > "$LOCK_DIR/pid"

# ── 3) No competir con el script original ───────────────────
FORZAR=0
for arg in "$@"; do
    case "$arg" in
        --forzar) FORZAR=1 ;;
    esac
done

if pgrep -f "ffmpeg .*yt_temp_dl" >/dev/null 2>&1 || \
   pgrep -f "yt_downloader_lotes_sin_limite.py" >/dev/null 2>&1; then
    echo "[AVISO] El script original sigue transcribiendo o descargando."
    echo "        Dos ffmpeg 4K a la vez van a saturar la CPU."
    if [ "$FORZAR" -eq 0 ]; then
        if [ -t 0 ]; then
            read -r -p "¿Continuar igual? [s/N]: " resp
            case "$resp" in
                s|S|si|sí|y|Y) ;;
                *) echo "Cancelado. Espera a que termine el script original."; exit 1 ;;
            esac
        else
            echo "        Usa --forzar para continuar sin preguntar."
            exit 1
        fi
    fi
    echo ""
fi

# ── 4) Dependencias y entorno ───────────────────────────────
if [ -f "$VENV_DIR/bin/activate" ]; then
    # shellcheck disable=SC1090
    source "$VENV_DIR/bin/activate"
    echo "[ENV] Usando venv: $VENV_DIR"
else
    echo "[WARN] No se encontró el venv en $VENV_DIR"
    echo "       Se usará el Python del sistema."
fi

MISSING=0
for dep in python3 ffmpeg ffprobe; do
    if ! command -v "$dep" &>/dev/null; then
        echo "[ERROR] Dependencia no encontrada: $dep"
        MISSING=1
    fi
done
if [ ! -f "$REGISTRY" ]; then
    echo "[ERROR] No existe el registro:"
    echo "        $REGISTRY"
    MISSING=1
fi
if [ "$MISSING" -eq 1 ]; then
    echo ""
    echo "Instala lo que falta y vuelve a intentar."
    [ -t 0 ] && read -r -p "Enter para cerrar..." || true
    exit 1
fi

echo "[OK] Crudos       : $RAW_DIR"
echo "[OK] MP4 finales  : $DEST_DIR"
echo "[OK] Log          : $LOG_FILE"
echo "[OK] Progreso     : $LOG_DIR/progreso_02.log"
echo ""

# ── 5) Variables para el Python embebido ────────────────────
export AGENTES_VIDEOS_ROOT="$VIDEOS_ROOT"
export AGENTES_CRUDOS_DIR="$DEST_DIR"
export AGENTES_RAW_DIR="$RAW_DIR"
export AGENTES_REGISTRY="$REGISTRY"
export AGENTES_YOUTUBE_DIR="$YOUTUBE_DIR"
export AGENTES_DEVICE_NAME="${AGENTES_DEVICE_NAME:-PC_PARROT}"

# ── 6) Lógica de transcodificación (Python embebido) ────────
PY_TMP="$TMP_DIR/02_transcodificar_$$.py"
cat > "$PY_TMP" <<'PY'
import argparse
import json
import os
import re
import shutil
import socket
import subprocess
import sys
import time
from datetime import datetime
from pathlib import Path

ROOT = Path(os.environ["AGENTES_VIDEOS_ROOT"])
DEST = Path(os.environ["AGENTES_CRUDOS_DIR"])
RAW = Path(os.environ["AGENTES_RAW_DIR"])
REG = Path(os.environ["AGENTES_REGISTRY"])
YTDIR = Path(os.environ["AGENTES_YOUTUBE_DIR"])
DEVICE = os.environ.get("AGENTES_DEVICE_NAME", "PC_PARROT")
SYNC_MARKER = ROOT / ".sync_pendiente"
PROG_LOG = ROOT / "logs" / "progreso_02.log"
RAW_EXTS = {".mkv", ".mp4", ".webm", ".mov"}


def human_gb(n):
    return f"{n / (1024 ** 3):.1f} GB"


def fmt_duracion(seg):
    seg = int(max(seg, 0))
    h, rem = divmod(seg, 3600)
    m, s = divmod(rem, 60)
    if h:
        return f"{h}h {m:02d}m {s:02d}s"
    if m:
        return f"{m}m {s:02d}s"
    return f"{s}s"


def online(timeout=3):
    try:
        with socket.create_connection(("api.github.com", 443), timeout=timeout):
            return True
    except OSError:
        return False


def sanitize(title):
    return re.sub(r'[\\/*?"<>|]', "", str(title or "")).strip()[:80] or "video_sin_titulo"


def probe(path):
    try:
        out = subprocess.check_output(
            ["ffprobe", "-v", "error",
             "-show_entries", "format=duration:stream=codec_type,codec_name,pix_fmt",
             "-of", "json", str(path)],
            stderr=subprocess.DEVNULL, timeout=15,
        )
        data = json.loads(out.decode("utf-8"))
        streams = data.get("streams", [])
        video = next((s for s in streams if s.get("codec_type") == "video"), {})
        audio = next((s for s in streams if s.get("codec_type") == "audio"), {})
        duration = float(data.get("format", {}).get("duration", 0) or 0)
        return {
            "duration": duration,
            "vcodec": (video.get("codec_name") or "").lower(),
            "pix_fmt": (video.get("pix_fmt") or "").lower(),
            "acodec": (audio.get("codec_name") or "").lower(),
        }
    except Exception:
        return None


def valid_media(path, min_size=1024 * 1024):
    try:
        if not path.is_file() or path.stat().st_size < min_size:
            return False
        info = probe(path)
        return bool(info and info["duration"] > 0)
    except Exception:
        return False


def load_registry():
    try:
        data = json.loads(REG.read_text(encoding="utf-8"))
        return data if isinstance(data, dict) else {}
    except Exception as exc:
        print(f"[ERROR] No se pudo leer el registro: {exc}")
        sys.exit(1)


def save_registry():
    tmp = REG.with_suffix(".json.tmp")
    tmp.write_text(json.dumps(registry, indent=2, ensure_ascii=False), encoding="utf-8")
    tmp.replace(REG)


def write_json_atomic(path, data):
    tmp = path.with_suffix(path.suffix + ".tmp")
    tmp.write_text(json.dumps(data, indent=2, ensure_ascii=False), encoding="utf-8")
    tmp.replace(path)


def is_final_candidate(p):
    if p.suffix.lower() not in RAW_EXTS:
        return False
    name = p.name
    if ".temp." in name or ".part" in name or name.endswith(".ytdl"):
        return False
    if re.search(r"\.f\d+([-.].*)?\.(mkv|mp4|webm|mov)$", name):
        return False
    return True


def extract_vid(p):
    if not p.name.startswith("dl_"):
        return None
    return p.stem[3:]


def quarantine_final(p):
    try:
        qdir = DEST / ".cuarentena"
        qdir.mkdir(exist_ok=True)
        dest = qdir / f"{p.name}.corrupto.{int(time.time())}"
        p.rename(dest)
        print(f"  [AVISO] MP4 corrupto movido a: {dest.relative_to(DEST)}")
    except Exception as exc:
        print(f"  [AVISO] No se pudo mover el MP4 corrupto {p.name}: {exc}")


def choose_final(vid, title):
    base = sanitize(title)
    plain = DEST / f"{base}.mp4"
    owner = CLAIMS.get(plain.name)
    if owner and owner != vid:
        return DEST / f"{base} [{vid}].mp4"
    return plain


def update_registry(job, final):
    entry = registry.setdefault(job["month"], {}).setdefault(job["vid"], {})
    entry["status"] = "descargado"
    entry["downloaded_at"] = datetime.now().strftime("%Y-%m-%d %H:%M")
    entry["downloaded_by"] = DEVICE
    entry["file"] = str(final)
    entry["transcoded_at"] = datetime.now().strftime("%Y-%m-%d %H:%M:%S")
    entry["raw_file"] = job["raw"].name
    entry.pop("last_error", None)
    entry.pop("failed_at", None)
    save_registry()
    CLAIMS[final.name] = job["vid"]
    VID_FILE[job["vid"]] = final


def mark_sidecar(job, status, final=None, error=None):
    if not job.get("sc"):
        return
    meta = job["meta"]
    meta["status"] = status
    if final is not None:
        meta["mp4"] = str(final)
        meta["transcoded_at"] = datetime.now().strftime("%Y-%m-%d %H:%M:%S")
    if error:
        meta["intentos_transcode"] = int(meta.get("intentos_transcode", 0)) + 1
        meta["ultimo_error"] = error[:500]
        meta["ultimo_intento"] = datetime.now().strftime("%Y-%m-%d %H:%M:%S")
    write_json_atomic(job["sc"], meta)


def cleanup_raw(job, final):
    """Borra el crudo y su sidecar, o los conserva si --conservar."""
    if opts.conservar:
        mark_sidecar(job, "transcodificado", final)
        return 0
    size = job["raw"].stat().st_size
    job["raw"].unlink(missing_ok=True)
    if job.get("sc"):
        job["sc"].unlink(missing_ok=True)
    (RAW / f"ffprog_{job['vid']}.txt").unlink(missing_ok=True)
    return size


def run_ffmpeg(cmd, prog, duration, etiqueta=""):
    proc = subprocess.Popen(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    last = 0.0
    last_log = 0.0
    inicio = time.time()
    while proc.poll() is None:
        now = time.time()
        if now - last >= 2:
            try:
                text = prog.read_text(errors="ignore")
                times = re.findall(r"out_time_us=(\d+)", text)
                speeds = re.findall(r"speed=\s*([\d.]+)x", text)
                if times and duration > 0:
                    current = int(times[-1]) / 1_000_000
                    pct = min(current / duration * 100, 100)
                    speed = float(speeds[-1]) if speeds else 0
                    if speed > 0:
                        remaining = max(duration - current, 0)
                        eta = f"{int(remaining / speed // 60)}m{int(remaining / speed % 60)}s"
                    else:
                        eta = "--"
                    print(f"\r  📊 {pct:5.1f}% | ETA {eta} | {speed:.2f}x   ", end="", flush=True)
                    if now - last_log >= 15.0:
                        stamp = datetime.now().strftime("%Y-%m-%d %H:%M:%S")
                        try:
                            with open(PROG_LOG, "a", encoding="utf-8") as fh:
                                fh.write(f"{stamp} 📊 {pct:5.1f}% — ETA {eta} — "
                                         f"{speed:.2f}x — {etiqueta}\n")
                        except Exception:
                            pass
                        last_log = now
            except Exception:
                pass
            last = now
        time.sleep(1)
    rc = proc.wait()
    seg = time.time() - inicio
    try:
        with open(PROG_LOG, "a", encoding="utf-8") as fh:
            estado = "OK" if rc == 0 else f"ERROR {rc}"
            fh.write(f"{datetime.now():%Y-%m-%d %H:%M:%S} {estado} — "
                     f"{fmt_duracion(seg)} — {etiqueta}\n")
    except Exception:
        pass
    print()
    return rc


def transcode_job(job):
    raw = job["raw"]
    info = probe(raw)
    if not info or info["duration"] <= 0:
        return "fail", "ffprobe no pudo leer el crudo", 0

    final = choose_final(job["vid"], job["title"])

    # Si ya existe un MP4 válido para este video, adoptarlo y limpiar.
    previous = VID_FILE.get(job["vid"])
    if previous and previous.exists() and valid_media(previous):
        final = previous
        update_registry(job, final)
        freed = cleanup_raw(job, final)
        return "adopt", final, freed

    if final.exists():
        if valid_media(final):
            update_registry(job, final)
            freed = cleanup_raw(job, final)
            return "adopt", final, freed
        if CLAIMS.get(final.name) in (None, job["vid"]):
            quarantine_final(final)
        else:
            final = DEST / f"{sanitize(job['title'])} [{job['vid']}].mp4"

    free = shutil.disk_usage(DEST).free
    needed = int(raw.stat().st_size * 1.10) + 1024 ** 3
    if free < needed:
        return "space", f"libre {human_gb(free)} < necesario ~{human_gb(needed)}", 0

    tmp = DEST / f".{final.stem}.tmp.mp4"
    tmp.unlink(missing_ok=True)
    prog = RAW / f"ffprog_{job['vid']}.txt"
    prog.unlink(missing_ok=True)

    cmd = ["ffmpeg", "-y", "-i", str(raw)]

    if info["vcodec"] in ("h264", "avc") and info["pix_fmt"] in ("yuv420p", "yuvj420p"):
        print("  ⚡ H.264 8-bit detectado: remux sin re-encodar.")
        cmd += ["-c:v", "copy"]
    else:
        print(f"  ⚙️  {info['vcodec'] or '?'} {info['pix_fmt'] or ''} → H.264 8-bit "
              f"(preset {opts.preset}, CRF {opts.crf}).")
        cmd += ["-c:v", "libx264", "-preset", opts.preset,
                "-crf", str(opts.crf), "-pix_fmt", "yuv420p"]

    if info["acodec"] == "aac":
        cmd += ["-c:a", "copy"]
    else:
        cmd += ["-c:a", "aac", "-b:a", opts.audio_bitrate]

    cmd += ["-movflags", "+faststart", "-progress", str(prog), str(tmp)]

    if shutil.which("nice"):
        cmd = ["nice", "-n", str(opts.nice), *cmd]

    rc = run_ffmpeg(cmd, prog, info["duration"],
                    f"[{job['month']}] {job['title']} ({job['vid']})")
    if rc != 0 or not tmp.exists():
        tmp.unlink(missing_ok=True)
        return "fail", f"ffmpeg terminó con código {rc}", 0

    out = probe(tmp)
    if not out or out["duration"] <= 0:
        tmp.unlink(missing_ok=True)
        return "fail", "el MP4 generado no es válido", 0

    if info["duration"] > 0 and abs(out["duration"] - info["duration"]) / info["duration"] > 0.02:
        tmp.unlink(missing_ok=True)
        return "fail", f"duración distinta ({out['duration']:.1f}s vs {info['duration']:.1f}s)", 0

    os.replace(tmp, final)
    update_registry(job, final)
    freed = cleanup_raw(job, final)
    return "ok", final, freed


def scan_jobs():
    jobs = []
    seen = set()

    for sc in sorted(RAW.glob("dl_*.json")):
        try:
            meta = json.loads(sc.read_text(encoding="utf-8"))
        except Exception as exc:
            print(f"[AVISO] Sidecar ilegible: {sc.name} ({exc})")
            continue
        if meta.get("status") != "crudo_listo":
            continue

        vid = meta.get("vid") or sc.stem[3:]
        file_name = str(meta.get("file", ""))
        raw = Path(file_name)
        if not raw.is_absolute():
            raw = RAW / file_name

        if not raw.is_file():
            print(f"[AVISO] Sidecar sin archivo: {sc.name}")
            continue
        if not valid_media(raw):
            print(f"[AVISO] Crudo inválido o incompleto: {raw.name}")
            continue

        reg_month, reg_info = VID_INDEX.get(vid, ("", {}))
        month = meta.get("month") or reg_month or "desconocido"
        title = meta.get("title") or reg_info.get("title") or vid
        jobs.append({
            "sc": sc, "meta": meta, "raw": raw,
            "vid": vid, "month": month, "title": title,
        })
        seen.add(raw.name)

    if opts.incluir_sin_sidecar:
        for raw in sorted(RAW.glob("dl_*")):
            if not is_final_candidate(raw) or raw.name in seen:
                continue
            if list(RAW.glob(f"{raw.name}.part*")) or list(RAW.glob(f"{raw.stem}*.part*")):
                continue
            if not valid_media(raw):
                continue
            vid = extract_vid(raw)
            if not vid:
                continue
            reg_month, reg_info = VID_INDEX.get(vid, ("", {}))
            jobs.append({
                "sc": None, "meta": {}, "raw": raw,
                "vid": vid,
                "month": reg_month or "desconocido",
                "title": reg_info.get("title") or vid,
            })

    if opts.mes:
        jobs = [j for j in jobs if j["month"] == opts.mes]

    jobs.sort(key=lambda j: (
        j["month"],
        j.get("meta", {}).get("downloaded_at", ""),
        j["raw"].name,
    ))
    return jobs


parser = argparse.ArgumentParser(
    description="Transcribe los crudos descargados a MP4 H.264/AAC, sin internet.",
    formatter_class=argparse.RawDescriptionHelpFormatter,
)
parser.add_argument("--mes", metavar="YYYY-MM", help="Procesar solo ese lote.")
parser.add_argument("--limite", type=int, help="Máximo de videos en esta pasada.")
parser.add_argument("--conservar", action="store_true", help="No borrar el crudo después de transcribir.")
parser.add_argument("--incluir-sin-sidecar", action="store_true", help="Procesar crudos sin .json.")
parser.add_argument("--preset", default=os.environ.get("AGENTES_FFMPEG_PRESET", "medium"))
parser.add_argument("--crf", type=int, default=int(os.environ.get("AGENTES_FFMPEG_CRF", "18")))
parser.add_argument("--audio-bitrate", default=os.environ.get("AGENTES_FFMPEG_AUDIO_BITRATE", "192k"))
parser.add_argument("--nice", type=int, default=10)
parser.add_argument("--sin-sync", action="store_true", help="No intentar sincronizar el Gist ahora.")
parser.add_argument("--forzar", action="store_true", help=argparse.SUPPRESS)
parser.add_argument("--dry-run", action="store_true", help="Solo mostrar qué se transcribiría.")
opts = parser.parse_args()

if opts.crf < 0 or opts.crf > 51:
    print("[ERROR] --crf debe estar entre 0 y 51.")
    sys.exit(2)

registry = load_registry()
if not registry:
    print("[ERROR] El registro está vacío.")
    print("        Ejecuta primero 01_DESCARGAR_CRUDOS_4K.sh.")
    sys.exit(1)

# Índices del registro
VID_INDEX = {}
VID_FILE = {}
CLAIMS = {}
for month, vids in registry.items():
    for vid, info in vids.items():
        VID_INDEX[vid] = (month, info)
        file_path = info.get("file")
        if file_path:
            p = Path(file_path)
            if p.parent == DEST:
                VID_FILE[vid] = p
                CLAIMS[p.name] = vid

# Cargar módulo del repo solo para el sync del Gist.
# El logger raíz se apunta a Videos ANTES del import para que el
# logging.basicConfig() del módulo no cree un log en /home.
import logging
_logdir = ROOT / "logs"
_logdir.mkdir(parents=True, exist_ok=True)
_fh = logging.FileHandler(_logdir / "registro_compartido.log", encoding="utf-8")
_fh.setFormatter(logging.Formatter("%(asctime)s - %(levelname)s - %(message)s"))
logging.basicConfig(level=logging.INFO, handlers=[_fh, logging.StreamHandler()])

core = None
sys.path.insert(0, str(YTDIR))
try:
    import yt_downloader_lotes_sin_limite as core  # noqa: E402
except Exception as exc:
    print(f"[AVISO] No se pudo cargar el módulo de sync: {exc}")

if core is not None:
    for _handler in list(logging.getLogger().handlers):
        if isinstance(_handler, logging.FileHandler):
            try:
                _path = Path(_handler.baseFilename).resolve()
            except Exception:
                _path = None
            if _path is None or ROOT not in _path.parents:
                try:
                    _handler.close()
                except Exception:
                    pass
                logging.getLogger().removeHandler(_handler)

print()
print("=" * 60)
print("  02 — TRANSCODIFICAR CRUDOS A MP4 (sin wifi)")
print("=" * 60)

jobs = scan_jobs()
if opts.limite and opts.limite > 0:
    jobs = jobs[:opts.limite]

if not jobs:
    print()
    print("[OK] No hay crudos pendientes de transcribir.")
    print(f"     Carpeta de crudos: {RAW}")
    print("     Ejecuta primero 01_DESCARGAR_CRUDOS_4K.sh si falta descargar.")
    sys.exit(0)

print()
print(f"Crudos pendientes: {len(jobs)}")
print(f"Espacio libre    : {human_gb(shutil.disk_usage(DEST).free)}")
print()
for i, job in enumerate(jobs[:15], 1):
    size = human_gb(job["raw"].stat().st_size)
    print(f"  {i:3d}. [{job['month']}] {job['title']}  ({size})")
if len(jobs) > 15:
    print(f"  ... y {len(jobs) - 15} más")

if opts.dry_run:
    print("\n[DRY-RUN] No se transcribió nada.")
    sys.exit(0)

ok = adopted = failed = 0
stopped_by_space = False
freed_total = 0
changed = False
start = time.time()

for i, job in enumerate(jobs, 1):
    print()
    print(f"[{i}/{len(jobs)}] [{job['month']}] {job['title']}")
    print(f"  Crudo: {job['raw'].name} ({human_gb(job['raw'].stat().st_size)})")
    status, result, freed = transcode_job(job)
    if status == "ok":
        ok += 1
        changed = True
        freed_total += freed
        print(f"  ✅ MP4 listo: {result.name}")
    elif status == "adopt":
        adopted += 1
        changed = True
        freed_total += freed
        print(f"  ✅ Ya existía el MP4: {result.name}")
    elif status == "space":
        stopped_by_space = True
        print(f"  ⛔ Sin espacio: {result}")
        break
    else:
        failed += 1
        print(f"  ❌ Falló: {result}")
        mark_sidecar(job, "crudo_listo", error=result)

    print(f"  💾 Libre: {human_gb(shutil.disk_usage(DEST).free)}")

elapsed = time.time() - start

print()
print("=" * 60)
print("  RESUMEN TRANSCODIFICACIÓN")
print("=" * 60)
print(f"  Transcodificados   : {ok}")
print(f"  Ya existían        : {adopted}")
print(f"  Fallidos           : {failed}")
print(f"  Detenido por espacio: {'sí' if stopped_by_space else 'no'}")
print(f"  Tiempo             : {int(elapsed // 60)}m {int(elapsed % 60)}s")
print(f"  Espacio liberado   : {human_gb(freed_total)}")
print(f"  Espacio libre      : {human_gb(shutil.disk_usage(DEST).free)}")
print(f"  Crudos restantes   : {len(list(RAW.glob('dl_*.json')))} sidecar(s)")

# ── Sincronizar registro si hubo cambios ────────────────────
if changed:
    SYNC_MARKER.write_text(datetime.now().strftime("%Y-%m-%d %H:%M:%S"), encoding="utf-8")
    if opts.sin_sync:
        print("\n[SYNC] Registro local actualizado. Sincronización pendiente (--sin-sync).")
    elif core is None:
        print("\n[SYNC] Registro local actualizado. Queda marcador .sync_pendiente.")
    elif not online():
        print("\n[SYNC] Sin conexión: registro local actualizado.")
        print("       Se sincronizará cuando ejecutes el paso 1 con wifi.")
    else:
        try:
            core.sync_pull()
            core.sync_push(f"sync: {DEVICE} transcribió {ok + adopted} crudos")
            SYNC_MARKER.unlink(missing_ok=True)
            print("\n[SYNC] Registro sincronizado en GitHub Gist.")
        except Exception as exc:
            print(f"\n[SYNC] No se pudo sincronizar: {exc}")
            print("       Queda marcador .sync_pendiente para el paso 1.")

print("=" * 60)
sys.exit(1 if failed else 0)
PY

echo "[OK] Lanzando transcodificación..."
echo ""
rc=0
if python3 "$PY_TMP" "$@"; then
    rc=0
else
    rc=$?
    echo ""
    echo "[AVISO] El paso 2 terminó con código $rc."
fi

NO_PAUSE=0
for arg in "$@"; do
    case "$arg" in
        --dry-run) NO_PAUSE=1 ;;
    esac
done

echo ""
if [ "$NO_PAUSE" -eq 0 ] && [ -t 0 ]; then
    read -r -p "Presiona Enter para cerrar..." || true
fi
exit "$rc"
