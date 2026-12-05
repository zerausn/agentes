#!/usr/bin/env bash
# ============================================================
#  01_DESCARGAR_CRUDOS_4K.sh
#
#  PASO 1 de 2 — SOLO DESCARGA (no transcodifica).
#
#  - Baja los crudos públicos de YouTube en la mejor calidad
#    disponible hasta 4K (2160p).
#  - Guarda el archivo CRUDO (mkv/webm/mp4) en el disco Videos.
#  - NO convierte a MP4: eso lo hace 02_TRANSCODIFICAR_CRUDOS_MP4.sh.
#  - Todo el trabajo pesado vive en /mnt/Videos:
#       crudos_descarga/  → archivos crudos + sidecar .json
#       logs/             → logs
#       cache/            → caché de yt-dlp
#       tmp/              → temporales del sistema
#
#  En /home SOLO se lee el código/venv y se actualiza el registro
#  compartido (un JSON de ~350 KB). Nunca se escriben videos,
#  temporales ni caché en /home.
#  - El script original Bajar_Youtube_4K_PC_VIDEOS.sh NO se toca.
#
#  Uso:
#     ./01_DESCARGAR_CRUDOS_4K.sh
#     ./01_DESCARGAR_CRUDOS_4K.sh --mes 2026-06
#     ./01_DESCARGAR_CRUDOS_4K.sh --todos --si
#     ./01_DESCARGAR_CRUDOS_4K.sh --todo-local
#     ./01_DESCARGAR_CRUDOS_4K.sh --dry-run
#
#  Opciones:
#     --mes YYYY-MM     descargar solo ese lote
#     --todos           todos los lotes pendientes del registro
#     --todo-local      todo lo que no esté ya en ESTE disco
#     --limite N        máximo de videos en esta pasada
#     --altura N        altura máxima (default 2160)
#     --sin-refrescar   no escanear el canal con la API de YouTube
#     --sin-sync        no leer/escribir el registro en GitHub Gist
#     --si              no pedir confirmación
#     --dry-run         solo mostrar qué se descargaría
#
#  Si YouTube devuelve cero formatos (bloqueo temporal), el script hace
#  un preflight con --simulate y espera 1, 2, 5, 10, 20 y 30 minutos
#  antes de reintentar. Se puede ajustar con:
#     AGENTES_ESPERA_ESCALONES="60,120,300"  (segundos)
# ============================================================

set -euo pipefail

VIDEOS_MOUNT="/mnt/Videos"
VIDEOS_ROOT="$VIDEOS_MOUNT/antigravity"
DEST_DIR="$VIDEOS_ROOT/crudos"
RAW_DIR="$VIDEOS_ROOT/crudos_descarga"
LOG_DIR="$VIDEOS_ROOT/logs"
CACHE_DIR="$VIDEOS_ROOT/cache"
TMP_DIR="$VIDEOS_ROOT/tmp"
LOCK_DIR="$VIDEOS_ROOT/.locks/01_descargar.lock"
LOG_FILE="$LOG_DIR/01_descargar.log"

AGENTES_DIR="/home/zerausn/Documents/Antigravity/agentes"
YOUTUBE_DIR="$AGENTES_DIR/youtube_uploader"
VENV_DIR="$AGENTES_DIR/.venv"
REGISTRY="$YOUTUBE_DIR/yt_lotes_registro_sin_limite.json"
BGUTIL_MAIN="$HOME/bgutil-ytdlp-pot-provider/server/build/main.js"

BGUTIL_PID=""
PY_TMP=""

cleanup() {
    if [ -n "${BGUTIL_PID:-}" ] && kill -0 "$BGUTIL_PID" 2>/dev/null; then
        kill "$BGUTIL_PID" 2>/dev/null || true
        wait "$BGUTIL_PID" 2>/dev/null || true
    fi
    [ -n "${PY_TMP:-}" ] && rm -f "$PY_TMP" 2>/dev/null || true
    rm -rf "$LOCK_DIR" 2>/dev/null || true
}
trap cleanup EXIT INT TERM

echo "============================================================"
echo "  01 — DESCARGAR CRUDOS 4K (solo descarga, sin transcribir)"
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

# Todo lo temporal también al disco Videos (nada en /tmp ni en $HOME)
export TMPDIR="$TMP_DIR"
export XDG_CACHE_HOME="$CACHE_DIR"
export PYTHONDONTWRITEBYTECODE=1
# Sin buffer: si no, al escribir a un pipe (tee) el progreso no aparece
# en pantalla ni en el log hasta llenar 8 KB.
export PYTHONUNBUFFERED=1

check_videos_path "TMPDIR" "$TMPDIR"
check_videos_path "XDG_CACHE_HOME" "$XDG_CACHE_HOME"

exec > >(tee -a "$LOG_FILE") 2>&1

# ── 2) Lock de instancia única ───────────────────────────────
if ! mkdir "$LOCK_DIR" 2>/dev/null; then
    old_pid="$(cat "$LOCK_DIR/pid" 2>/dev/null || true)"
    if [ -n "$old_pid" ] && kill -0 "$old_pid" 2>/dev/null; then
        echo "[ERROR] Ya hay una descarga activa (PID $old_pid)."
        echo "        Espera a que termine antes de lanzar otra."
        [ -t 0 ] && read -r -p "Enter para cerrar..." || true
        exit 1
    fi
    echo "[WARN] Lock anterior sin proceso activo; limpiando."
    rm -rf "$LOCK_DIR"
    mkdir "$LOCK_DIR"
fi
printf "%s\n" "$$" > "$LOCK_DIR/pid"

# ── 3) Aviso si el script original sigue trabajando ─────────
OLD_LOCK="$HOME/.run/5_BAJAR_YOUTUBE_SIN_LIMITE_PC.lock"
if [ -d "$OLD_LOCK" ]; then
    old_pid="$(cat "$OLD_LOCK/pid" 2>/dev/null || true)"
    if [ -n "$old_pid" ] && kill -0 "$old_pid" 2>/dev/null; then
        echo "[AVISO] El script original sigue activo (PID $old_pid)."
        echo "        Se puede descargar igual, pero la CPU puede estar ocupada."
        echo ""
    fi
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
for dep in python3 ffmpeg ffprobe node; do
    if ! command -v "$dep" &>/dev/null; then
        echo "[ERROR] Dependencia no encontrada: $dep"
        MISSING=1
    fi
done
if ! python3 -c "import yt_dlp" 2>/dev/null; then
    echo "[ERROR] El módulo Python 'yt_dlp' no está disponible."
    MISSING=1
fi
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

# ── 5) Servidor bgutil para el PO Token de yt-dlp ───────────
if command -v node &>/dev/null && [ -f "$BGUTIL_MAIN" ]; then
    echo "[OK] Arrancando bgutil HTTP server para PO Token..."
    node "$BGUTIL_MAIN" >/dev/null 2>&1 &
    BGUTIL_PID=$!
    sleep 2
fi

echo "[OK] Disco Videos : $VIDEOS_MOUNT"
echo "[OK] Crudos       : $RAW_DIR"
echo "[OK] MP4 finales  : $DEST_DIR"
echo "[OK] Log          : $LOG_FILE"
echo "[OK] Progreso     : $LOG_DIR/progreso_01.log"
echo ""

# ── 6) Variables para el Python embebido ────────────────────
export AGENTES_VIDEOS_ROOT="$VIDEOS_ROOT"
export AGENTES_CRUDOS_DIR="$DEST_DIR"
export AGENTES_RAW_DIR="$RAW_DIR"
export AGENTES_REGISTRY="$REGISTRY"
export AGENTES_YOUTUBE_DIR="$YOUTUBE_DIR"
export AGENTES_DEVICE_NAME="${AGENTES_DEVICE_NAME:-PC_PARROT}"
export AGENTES_MIN_FREE_GB="${AGENTES_MIN_FREE_GB:-15}"

# ── 7) Lógica de descarga (Python embebido) ─────────────────
PY_TMP="$TMP_DIR/01_descargar_$$.py"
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
MIN_FREE_GB = float(os.environ.get("AGENTES_MIN_FREE_GB", "15"))
SYNC_MARKER = ROOT / ".sync_pendiente"
PROG_LOG = ROOT / "logs" / "progreso_01.log"
RAW_EXTS = {".mkv", ".mp4", ".webm", ".mov"}


def human_gb(n):
    return f"{n / (1024 ** 3):.1f} GB"


def fmt_bytes(n):
    try:
        n = float(n)
    except (TypeError, ValueError):
        return "--"
    if n <= 0:
        return "0 B"
    for unit in ("B", "KB", "MB", "GB", "TB"):
        if n < 1024 or unit == "TB":
            return f"{n:.1f} {unit}" if unit != "B" else f"{int(n)} B"
        n /= 1024.0
    return f"{n:.1f} TB"


def fmt_vel(bps):
    if not bps or bps <= 0:
        return "--"
    return f"{fmt_bytes(bps)}/s"


def fmt_duracion(seg):
    seg = int(max(seg, 0))
    h, rem = divmod(seg, 3600)
    m, s = divmod(rem, 60)
    if h:
        return f"{h}h {m:02d}m {s:02d}s"
    if m:
        return f"{m}m {s:02d}s"
    return f"{s}s"


def fmt_eta(seg):
    if seg is None or seg < 0:
        return "--"
    return fmt_duracion(seg)


def online(timeout=3):
    try:
        with socket.create_connection(("api.github.com", 443), timeout=timeout):
            return True
    except OSError:
        return False


def sanitize(title):
    # Misma regla que yt_downloader_lotes_sin_limite.py para que los
    # nombres coincidan con el registro y con el script original.
    return re.sub(r'[\\/*?"<>|]', "", str(title or "")).strip()[:80] or "video_sin_titulo"


def valid_media(path, min_size=1024 * 1024, timeout=8):
    try:
        if not path.is_file() or path.stat().st_size < min_size:
            return False
        out = subprocess.check_output(
            ["ffprobe", "-v", "error", "-show_entries", "format=duration",
             "-of", "default=noprint_wrappers=1:nokey=1", str(path)],
            stderr=subprocess.DEVNULL, timeout=timeout,
        ).decode().strip()
        return float(out) > 0
    except Exception:
        return False


def free_bytes():
    return shutil.disk_usage(RAW).free


def load_registry():
    try:
        data = json.loads(REG.read_text(encoding="utf-8"))
        return data if isinstance(data, dict) else {}
    except Exception as exc:
        print(f"[ERROR] No se pudo leer el registro: {exc}")
        sys.exit(1)


def is_final_candidate(p):
    if p.suffix.lower() not in RAW_EXTS:
        return False
    name = p.name
    if ".temp." in name or ".part" in name or name.endswith(".ytdl"):
        return False
    if re.search(r"\.f\d+([-.].*)?\.(mkv|mp4|webm|mov)$", name):
        return False
    return True


def quarantine(p, tag):
    try:
        qdir = RAW / ".cuarentena"
        qdir.mkdir(exist_ok=True)
        dest = qdir / f"{p.name}.{tag}.{int(time.time())}"
        p.rename(dest)
        print(f"  [AVISO] Movido a cuarentena: {p.name} → {dest.relative_to(RAW)}")
    except Exception as exc:
        print(f"  [AVISO] No se pudo mover {p.name}: {exc}")


def write_json_atomic(path, data):
    tmp = path.with_suffix(path.suffix + ".tmp")
    tmp.write_text(json.dumps(data, indent=2, ensure_ascii=False), encoding="utf-8")
    tmp.replace(path)


def sidecar_path(vid):
    return RAW / f"dl_{vid}.json"


def raw_ready(vid):
    sc = sidecar_path(vid)
    if not sc.exists():
        return None
    try:
        meta = json.loads(sc.read_text(encoding="utf-8"))
    except Exception:
        return None
    if meta.get("status") != "crudo_listo":
        return None
    p = RAW / str(meta.get("file", ""))
    return p if valid_media(p) else None


def find_raw(vid):
    for p in sorted(RAW.glob(f"dl_{vid}.*")):
        if is_final_candidate(p) and valid_media(p):
            return p
    return None


def find_orphan_raw(vid):
    # Si hay .part, la descarga está incompleta: no adoptar.
    if list(RAW.glob(f"dl_{vid}*.part*")):
        return None
    return find_raw(vid)


def final_candidates(month, vid, title):
    base = sanitize(title)
    cands = [DEST / f"{base}.mp4", DEST / f"{base} [{vid}].mp4"]
    info = registry.get(month, {}).get(vid, {})
    reg_file = info.get("file")
    if reg_file:
        p = Path(reg_file)
        if p.parent == DEST:
            cands.append(p)
    seen = set()
    for p in cands:
        key = str(p)
        if key not in seen:
            seen.add(key)
            yield p


_final_cache = {}


def local_final(month, vid, title):
    key = (month, vid)
    if key in _final_cache:
        return _final_cache[key]
    for p in final_candidates(month, vid, title):
        if valid_media(p):
            _final_cache[key] = p
            return p
    _final_cache[key] = None
    return None


def selectors(max_height):
    h = max_height
    return [
        f"bestvideo[height<={h}]+bestaudio[ext=m4a]/bestvideo[height<={h}]+bestaudio/bestvideo+bestaudio/best",
        f"bestvideo[height<={h}]+bestaudio/best",
        "bestvideo+bestaudio/best",
        "best",
    ]


def ytdlp_base(vid):
    cmd = [
        sys.executable, "-m", "yt_dlp",
        "--js-runtimes", "node",
        "--newline", "--quiet", "--no-warnings", "--progress",
        "--progress-delta", "1",
        "--continue",
        "--retries", "10",
        "--fragment-retries", "10",
        "--socket-timeout", "30",
        "--concurrent-fragments", "4",
        "--merge-output-format", "mkv",
        # Línea de progreso legible por máquina. Se parsea en run_ytdlp()
        # para mostrar bytes descargados, total, velocidad y ETA reales.
        "--progress-template",
        ("download:@@PROG@@%(progress.status)s\t%(info.format_id)s\t"
         "%(info.vcodec)s\t%(info.acodec)s\t%(progress.downloaded_bytes)s\t"
         "%(progress.total_bytes)s\t%(progress.total_bytes_estimate)s\t"
         "%(progress.speed)s\t%(progress.eta)s"),
        "-o", str(RAW / f"dl_{vid}.%(ext)s"),
    ]

    firefox = Path("/root/captura_firefox_profile")
    try:
        if (firefox / "cookies.sqlite").is_file():
            cmd += ["--cookies-from-browser", f"firefox:{firefox}"]
        elif (YTDIR / "credentials" / "cookies.txt").is_file():
            cmd += ["--cookies", str(YTDIR / "credentials" / "cookies.txt")]
        else:
            cmd += ["--cookies-from-browser", "chrome"]
    except PermissionError:
        cmd += ["--cookies-from-browser", "chrome"]

    cmd += ["--remote-components", "ejs:github"]

    if shutil.which("nice"):
        cmd = ["nice", "-n", "10", *cmd]
    return cmd


def _num(value):
    if value in (None, "", "NA", "None", "N/A"):
        return None
    try:
        return float(value)
    except (TypeError, ValueError):
        return None


class ProgresoVideo:
    """Muestra el avance en pantalla y lo escribe en progreso_01.log."""

    BARRA = 18

    def __init__(self, idx, total_items, month, title, vid):
        self.idx = idx
        self.total_items = total_items
        self.month = month
        self.title = title
        self.vid = vid
        self.t0 = time.time()
        self.last_term = 0.0
        self.last_log = 0.0
        self.fases = {}      # fase -> bytes descargados (máximo visto)
        self.totales = {}    # fase -> tamaño total estimado
        self.vel_max = 0.0
        self.terminado = False

    # ── utilidades internas ─────────────────────────────────
    def _log(self, msg):
        stamp = datetime.now().strftime("%Y-%m-%d %H:%M:%S")
        linea = (f"{stamp} [{self.idx}/{self.total_items}] {msg} — "
                 f"{self.month} · {self.title} ({self.vid})")
        try:
            with open(PROG_LOG, "a", encoding="utf-8") as fh:
                fh.write(linea + "\n")
        except Exception:
            pass  # el log de progreso nunca debe romper la descarga

    @staticmethod
    def _fase(vcodec, acodec):
        tiene_v = vcodec not in (None, "", "NA", "none", "None")
        tiene_a = acodec not in (None, "", "NA", "none", "None")
        if tiene_v and not tiene_a:
            return "video"
        if tiene_a and not tiene_v:
            return "audio"
        return "archivo"

    def _barra(self, pct):
        llenos = int(pct / 100 * self.BARRA)
        return "█" * llenos + "░" * (self.BARRA - llenos)

    def _acumulado(self):
        return sum(self.fases.values())

    # ── eventos ─────────────────────────────────────────────
    def inicio(self):
        self.t0 = time.time()
        self._log("▶️  INICIO")
        hora = datetime.now().strftime("%H:%M:%S")
        print(f"  ▶️  Inicio {hora} — consultando formatos...", flush=True)

    def handle(self, *fields):
        fields = list(fields) + [""] * (9 - len(fields))
        status, _fmt, vcodec, acodec, s_down, s_total, s_est, s_speed, s_eta = fields[:9]

        fase = self._fase(vcodec, acodec)
        down = _num(s_down)
        total = _num(s_total) or _num(s_est) or 0
        speed = _num(s_speed) or 0
        eta = _num(s_eta)

        if down is not None and down > self.fases.get(fase, 0):
            self.fases[fase] = down
        if total and total > self.totales.get(fase, 0):
            self.totales[fase] = total
        if speed > self.vel_max:
            self.vel_max = speed

        pct = (down / total * 100) if (down and total) else None
        now = time.time()

        if status == "finished":
            tam = self.fases.get(fase, 0)
            self._log(f"✅ {fase} completo — {fmt_bytes(tam)}")
            print(f"\r  ✅ {fase} completo: {fmt_bytes(tam)}" + " " * 30, flush=True)
            self.last_term = 0.0
            return

        if pct is not None:
            if now - self.last_term >= 1.0:
                linea = (f"  ⬇️  {fase} {pct:5.1f}% {self._barra(pct)} "
                         f"{fmt_bytes(down)} de {fmt_bytes(total)} · "
                         f"{fmt_vel(speed)} · ETA {fmt_eta(eta)}")
                print(f"\r{linea:<108}", end="", flush=True)
                self.last_term = now
            if now - self.last_log >= 10.0:
                self._log(f"⬇️  {fase} {pct:5.1f}% — "
                          f"{fmt_bytes(down)} de {fmt_bytes(total)} — "
                          f"{fmt_vel(speed)} — ETA {fmt_eta(eta)} — "
                          f"acumulado {fmt_bytes(self._acumulado())}")
                self.last_log = now
        elif down:
            if now - self.last_term >= 1.0:
                linea = f"  ⬇️  {fase} {fmt_bytes(down)} · {fmt_vel(speed)}"
                print(f"\r{linea:<108}", end="", flush=True)
                self.last_term = now

    def fin(self, status, archivo=None, tam=None, error=None):
        if self.terminado:
            return
        self.terminado = True
        seg = time.time() - self.t0
        descargado = self._acumulado()

        if status == "ok":
            tam = tam or descargado
            vel = tam / seg if seg > 1 else 0
            print(f"\r  ✅ CRUDO LISTO: {archivo} — {fmt_bytes(tam)} "
                  f"en {fmt_duracion(seg)} ({fmt_vel(vel)})" + " " * 10, flush=True)
            self._log(f"✅ CRUDO LISTO — {archivo} — {fmt_bytes(tam)} — "
                      f"{fmt_duracion(seg)} — promedio {fmt_vel(vel)}")
        elif status == "fail":
            print(f"\r  ❌ FALLÓ tras {fmt_duracion(seg)}: {error}" + " " * 10, flush=True)
            self._log(f"❌ FALLÓ — {error} — descargado {fmt_bytes(descargado)}")
        else:
            print(f"\r  ⏹️  {status}: {error or ''}" + " " * 10, flush=True)
            self._log(f"⏹️  {status} — {error or ''} — descargado {fmt_bytes(descargado)}")


def run_ytdlp(cmd, prog=None):
    proc = subprocess.Popen(
        cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
        text=True, bufsize=1,
    )
    errors = []
    assert proc.stdout is not None
    try:
        for raw_line in proc.stdout:
            line = raw_line.rstrip("\r\n")
            if not line:
                continue
            if line.startswith("@@PROG@@"):
                if prog is not None:
                    prog.handle(*line[len("@@PROG@@"):].split("\t"))
                continue
            low = line.lower()
            if "error" in low:
                print(f"\n  ❌ {line}", flush=True)
                errors.append(line)
            elif "warning" in low:
                print(f"\n  ⚠️  {line}", flush=True)
            elif line.startswith("[") and any(
                tag in line for tag in
                ("Merger", "VideoRemuxer", "ExtractAudio", "Fixup", "Metadata")
            ):
                print(f"\n  🔧 {line}", flush=True)
    except KeyboardInterrupt:
        # El usuario canceló: frenar yt-dlp y dejar los .part para reanudar.
        proc.terminate()
        try:
            proc.wait(timeout=10)
        except subprocess.TimeoutExpired:
            proc.kill()
        raise
    rc = proc.wait()
    print()
    return rc, errors[-5:]


def write_sidecar(vid, title, month, info, raw, selector):
    meta = {
        "vid": vid,
        "title": title,
        "month": month,
        "publishedAt": info.get("publishedAt"),
        "file": raw.name,
        "size": raw.stat().st_size,
        "downloaded_at": datetime.now().strftime("%Y-%m-%d %H:%M:%S"),
        "device": DEVICE,
        "status": "crudo_listo",
        "selector": selector,
    }
    write_json_atomic(sidecar_path(vid), meta)


def check_space():
    free = free_bytes()
    if free < MIN_FREE_GB * 1024 ** 3:
        print(f"  ⛔ Espacio libre {human_gb(free)} < mínimo {MIN_FREE_GB:.1f} GB.")
        return False
    return True


def probe_formats(vid):
    """Pregunta a YouTube por los formatos sin descargar nada.

    Devuelve (estado, detalle):
      ok           → YouTube respondió y hay formatos
      sin_formatos → bloqueo temporal (cero formatos)
      otro         → cualquier otro error (procesando, privado, red...)
    """
    url = f"https://www.youtube.com/watch?v={vid}"
    cmd = [*ytdlp_base(vid), "--simulate", "--skip-download", "--no-progress",
           "-f", "bestvideo+bestaudio/best", url]
    cliente = os.environ.get("AGENTES_PROBE_CLIENT", "").strip()
    if cliente:
        cmd += ["--extractor-args", f"youtube:player_client={cliente}"]
    try:
        p = subprocess.run(
            cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
            text=True, timeout=120,
        )
    except subprocess.TimeoutExpired:
        return "otro", "tiempo de espera agotado"
    salida = (p.stdout or "").lower()
    if ("requested format is not available" in salida
            or "no video formats found" in salida):
        return "sin_formatos", "YouTube no devolvió formatos"
    if p.returncode == 0:
        return "ok", ""
    errores = [l.strip() for l in (p.stdout or "").splitlines()
               if "error" in l.lower()]
    return "otro", (errores[-1] if errores else f"yt-dlp código {p.returncode}")


def wait_for_youtube(vid, motivo="YouTube no devolvió formatos"):
    """Espera con intervalos crecientes y reintenta la consulta de formatos."""
    crudo = os.environ.get("AGENTES_ESPERA_ESCALONES", "60,120,300,600,1200,1800")
    try:
        esperas = [int(x.strip()) for x in crudo.split(",") if x.strip()]
    except ValueError:
        esperas = [60, 120, 300, 600, 1200, 1800]
    if not esperas:
        esperas = [60]

    print(f"  ⏳ {motivo}. Espera automática antes de reintentar:")
    for n, seg in enumerate(esperas, 1):
        print(f"     {n}/{len(esperas)}: esperando {fmt_duracion(seg)}...", flush=True)
        time.sleep(seg)
        estado, detalle = probe_formats(vid)
        if estado == "ok":
            print("     ✅ YouTube volvió a responder.", flush=True)
            return True
        if estado == "sin_formatos":
            print("     ⏳ Sigue sin devolver formatos.", flush=True)
            continue
        print(f"     ⚠️  La prueba devolvió otro error: {detalle}", flush=True)
        return False
    print("     ⛔ Se agotaron las esperas.", flush=True)
    return False


def download_one(month, vid, info, prog):
    title = info.get("title", vid)

    final = local_final(month, vid, title)
    if final:
        print(f"  ✅ Ya está el MP4 final: {final.name}", flush=True)
        return "skip", {"motivo": "mp4", "path": final}

    raw = raw_ready(vid)
    if raw:
        print(f"  ✅ Ya está el crudo: {raw.name} ({fmt_bytes(raw.stat().st_size)})", flush=True)
        return "skip", {"motivo": "crudo", "path": raw}

    # Sidecar roto / crudo inválido → cuarentena (no se borra nada)
    sc = sidecar_path(vid)
    if sc.exists():
        try:
            meta = json.loads(sc.read_text(encoding="utf-8"))
            p = RAW / str(meta.get("file", ""))
            if p.exists() and not valid_media(p):
                quarantine(p, "invalido")
        except Exception:
            pass
        sc.unlink(missing_ok=True)

    for p in sorted(RAW.glob(f"dl_{vid}.*")):
        if is_final_candidate(p) and p.exists() and not valid_media(p):
            quarantine(p, "incompleto")

    orphan = find_orphan_raw(vid)
    if orphan:
        print(f"  [ADOPCIÓN] Crudo completo sin sidecar: {orphan.name}", flush=True)
        write_sidecar(vid, title, month, info, orphan, "adoptado")
        return "skip", {"motivo": "adoptado", "path": orphan}

    if not check_space():
        return "space", {"motivo": "espacio"}

    # Reanudar un .part previo es válido: yt-dlp continúa donde quedó.
    parciales = list(RAW.glob(f"dl_{vid}*.part*"))
    if parciales:
        bytes_previos = sum(p.stat().st_size for p in parciales if p.is_file())
        print(f"  ♻️  Reanudando descarga previa: {fmt_bytes(bytes_previos)} ya en disco.", flush=True)

    prog.inicio()

    url = f"https://www.youtube.com/watch?v={vid}"
    last_errors = []
    rc = 0
    t_inicio = time.time()
    for n, selector in enumerate(selectors(opts.altura), 1):
        print(f"  [yt-dlp {n}/4] {selector[:76]}", flush=True)
        cmd = [*ytdlp_base(vid), "-f", selector, url]
        rc, errors = run_ytdlp(cmd, prog)
        if errors:
            last_errors = errors
        raw = find_raw(vid)
        if raw:
            write_sidecar(vid, title, month, info, raw, selector)
            tam = raw.stat().st_size
            prog.fin("ok", raw.name, tam)
            return "ok", {"path": raw, "size": tam, "elapsed": time.time() - t_inicio}

        # Errores definitivos: los otros selectores fallarían igual.
        joined = " ".join(errors).lower()
        if ("processing this video" in joined or "estamos procesando" in joined):
            print("  ⏭️  YouTube todavía procesa este video; "
                  "se omiten los demás selectores.", flush=True)
            break
        if any(tag in joined for tag in (
            "private video", "video unavailable", "members-only",
            "removed by the uploader", "this video is not available",
        )):
            print("  ⏭️  El video no está disponible; "
                  "se omiten los demás selectores.", flush=True)
            break
        if rc == 0:
            print("  [AVISO] yt-dlp terminó sin error pero no dejó un archivo válido.", flush=True)
        else:
            print(f"  [AVISO] yt-dlp falló (código {rc}).", flush=True)

    motivo = last_errors[-1] if last_errors else f"yt-dlp código {rc}"
    print(f"  ❌ No se pudo descargar: {title}", flush=True)
    if last_errors:
        print(f"     Último error: {last_errors[-1]}", flush=True)

    joined_all = " ".join(last_errors).lower()
    if "requested format is not available" in joined_all:
        print("  ⏳ YouTube no devolvió formatos (bloqueo temporal).", flush=True)
        prog.fin("fail", error="sin formatos (temporal)")
        return "sin_formatos", {"error": "YouTube no devolvió formatos (temporal)"}

    prog.fin("fail", error=motivo)
    return "fail", {"error": motivo}


def build_months(only_pending):
    months = []
    for month in sorted(registry):
        vids = []
        for vid, info in registry[month].items():
            if only_pending and info.get("status") not in ("pendiente", "fallido"):
                continue
            if local_final(month, vid, info.get("title", vid)):
                continue
            if raw_ready(vid):
                continue
            vids.append((vid, info))
        if vids:
            months.append((month, vids))
    return months


def count_local_state():
    titles = {sanitize(info.get("title", vid)) for vids in registry.values() for vid, info in vids.items()}
    mp4 = 0
    if DEST.exists():
        for p in DEST.glob("*.mp4"):
            if p.stem in titles or re.sub(r" \[[^\]]+\]$", "", p.stem) in titles:
                mp4 += 1
    raw = 0
    for sc in RAW.glob("dl_*.json"):
        try:
            meta = json.loads(sc.read_text(encoding="utf-8"))
            if meta.get("status") == "crudo_listo":
                raw += 1
        except Exception:
            pass
    return mp4, raw


def month_rows():
    """Resumen por mes: total, pendientes, fallidos, descargados y en disco."""
    rows = []
    for month in sorted(registry):
        vids = registry[month]
        total = len(vids)
        done = sum(1 for i in vids.values() if i.get("status") == "descargado")
        failed = sum(1 for i in vids.values() if i.get("status") == "fallido")
        pend = total - done - failed
        aqui = sum(
            1 for vid, info in vids.items()
            if local_final(month, vid, info.get("title", vid)) or raw_ready(vid)
        )
        rows.append((month, total, pend, failed, done, aqui))
    return rows


def print_state():
    total = sum(len(v) for v in registry.values())
    done = sum(1 for v in registry.values() for i in v.values() if i.get("status") == "descargado")
    failed = sum(1 for v in registry.values() for i in v.values() if i.get("status") == "fallido")
    pending = total - done - failed
    mp4, raw = count_local_state()
    print()
    print("ESTADO DEL REGISTRO:")
    print(f"  Total videos públicos : {total}")
    print(f"  Descargados (global)  : {done}")
    print(f"  Pendientes            : {pending}")
    print(f"  Fallidos              : {failed}")
    print(f"  MP4 en este disco     : {mp4}")
    print(f"  Crudos listos (paso 1): {raw}")
    print(f"  Espacio libre         : {human_gb(free_bytes())}")

    print()
    print("RESUMEN POR MES (registro global):")
    print("  MES       TOTAL   PEND   FALL   DESC   AQUÍ")
    print("  " + "─" * 47)
    for month, mtotal, mpend, mfail, mdone, aqui in month_rows():
        marca = "  ✅ completo" if mpend == 0 and mfail == 0 else ""
        print(f"  {month}  {mtotal:5d}  {mpend:5d}  {mfail:5d}  {mdone:5d}   "
              f"{aqui:3d}/{mtotal:<3d}{marca}")
    print("  AQUÍ = MP4 finales o crudos ya presentes en este disco.")


def preview(items):
    print()
    print(f"Se procesarán {len(items)} video(s):")
    for i, (month, vid, info) in enumerate(items[:12], 1):
        print(f"  {i:3d}. [{month}] {info.get('title', vid)}")
    if len(items) > 12:
        print(f"  ... y {len(items) - 12} más")
    print(f"\nEspacio libre: {human_gb(free_bytes())}")
    print(f"Mínimo de seguridad: {MIN_FREE_GB:.1f} GB (el script se detiene solo si baja de ahí).")


def youtube_processing_state(ids):
    """Consulta el estado real de los videos en la API de YouTube.

    Devuelve {vid: {"processing": ..., "upload": ...}}. Un diccionario vacío
    significa que no se pudo consultar y se sigue con la descarga normal.
    """
    if not (core and online()):
        return {}
    try:
        yt = core.get_youtube_service()
        if not yt:
            return {}
        estados = {}
        ids = list(dict.fromkeys(ids))
        for i in range(0, len(ids), 50):
            resp = yt.videos().list(
                part="status,processingDetails",
                id=",".join(ids[i:i + 50]),
            ).execute()
            for it in resp.get("items", []):
                pd = it.get("processingDetails") or {}
                st = it.get("status") or {}
                estados[it["id"]] = {
                    "processing": pd.get("processingStatus") or "",
                    "upload": st.get("uploadStatus") or "",
                }
        return estados
    except Exception as exc:
        print(f"[AVISO] No se pudo consultar el estado en YouTube: {exc}")
        return {}


def split_unavailable(selected):
    """Separa los videos que YouTube todavía no procesa o ya rechazó."""
    ids = [vid for _, vids in selected for vid, _ in vids]
    estados = youtube_processing_state(ids)
    if not estados:
        return selected, [], []

    en_proceso, no_disponible = [], []
    nuevos = []
    for month, vids in selected:
        quedan = []
        for vid, info in vids:
            est = estados.get(vid)
            if not est:
                quedan.append((vid, info))
                continue
            if est["processing"] == "processing" or est["upload"] == "uploaded":
                en_proceso.append((month, vid, info))
            elif est["upload"] in ("failed", "rejected", "deleted"):
                no_disponible.append((month, vid, info, est["upload"]))
            else:
                quedan.append((vid, info))
        if quedan:
            nuevos.append((month, quedan))
    return nuevos, en_proceso, no_disponible


parser = argparse.ArgumentParser(
    description="Descarga crudos de YouTube hasta 4K sin transcodificar.",
    formatter_class=argparse.RawDescriptionHelpFormatter,
)
parser.add_argument("--mes", metavar="YYYY-MM", help="Descargar solo ese mes.")
parser.add_argument("--todos", action="store_true", help="Todos los lotes pendientes.")
parser.add_argument("--todo-local", action="store_true", help="Todo lo que no esté ya en este disco.")
parser.add_argument("--limite", type=int, help="Máximo de videos en esta pasada.")
parser.add_argument("--altura", type=int, default=2160, help="Altura máxima (default 2160).")
parser.add_argument("--sin-refrescar", dest="refrescar", action="store_false", help="No escanear el canal.")
parser.add_argument("--sin-sync", dest="sync", action="store_false", help="No usar GitHub Gist.")
parser.add_argument("--si", action="store_true", help="No pedir confirmación.")
parser.add_argument("--dry-run", action="store_true", help="Solo mostrar qué se descargaría.")
parser.set_defaults(refrescar=True, sync=True)
opts = parser.parse_args()

if opts.altura < 144 or opts.altura > 4320:
    print("[ERROR] --altura debe estar entre 144 y 4320.")
    sys.exit(2)

# ── Cargar el módulo del repo (registro, Gist y escaneo de canal) ──
# Antes de importarlo, el logger raíz se apunta al disco Videos.
# Así el logging.basicConfig() del módulo no crea un log en /home.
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
    print(f"[AVISO] No se pudo cargar el módulo del repo: {exc}")
    print("        Se usará el registro local sin escaneo de canal.")

if core is not None:
    # Red de seguridad: quitar cualquier FileHandler que no esté en Videos.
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

if opts.sync and core:
    if online():
        try:
            core.sync_pull()
        except Exception as exc:
            print(f"[AVISO] Pull del Gist falló: {exc}")
    else:
        print("[SYNC] Sin conexión a GitHub; se usa el registro local.")

    if SYNC_MARKER.exists() and online():
        try:
            core.sync_push(f"sync: {DEVICE} — cambios offline pendientes")
            SYNC_MARKER.unlink(missing_ok=True)
            print("[SYNC] Cambios offline subidos al Gist.")
        except Exception as exc:
            print(f"[AVISO] No se pudo subir el registro offline: {exc}")

if opts.refrescar and opts.sync and core and online():
    print("\n[API] Escaneando canal para descubrir videos nuevos...")
    try:
        yt = core.get_youtube_service()
        if yt:
            channel_videos = core.fetch_all_public_videos(yt)
            completo = getattr(channel_videos, "complete", True)
            if channel_videos:
                reg = core.load_registry()
                antes = sum(len(v) for v in reg.values())
                reg = core.sync_registry_with_channel(reg, channel_videos)
                core.save_registry(reg)
                despues = sum(len(v) for v in reg.values())
                if completo:
                    print(f"[API] Registro actualizado: {len(channel_videos)} crudos "
                          f"públicos (total {despues}).")
                else:
                    print(f"[AVISO] Escaneo incompleto: solo se leyeron "
                          f"{len(channel_videos)} videos. El registro se conserva "
                          f"({antes} → {despues}); no se borró nada.")
            if not completo:
                print("[AVISO] La API del canal falló a mitad de camino. "
                      "Se usa el registro completo que ya tienes.")
    except Exception as exc:
        print(f"[AVISO] El escaneo de canal falló: {exc}")
        print("[AVISO] Se usa el registro local sin borrar nada.")

registry = load_registry()
if not registry:
    print("[ERROR] El registro está vacío.")
    print("        Ejecuta una vez el script original para poblarlo.")
    sys.exit(1)

print()
print("=" * 60)
print("  01 — DESCARGAR CRUDOS 4K (solo descarga)")
print("=" * 60)
print_state()

# ── Selección de lotes ──────────────────────────────────────
selected = None

if opts.mes:
    month = opts.mes.strip()
    if month not in registry:
        print(f"\n[ERROR] No existe el lote '{month}' en el registro.")
        print("Lotes disponibles: " + ", ".join(sorted(registry)))
        sys.exit(1)
    vids = [
        (vid, info) for vid, info in registry[month].items()
        if info.get("status") in ("pendiente", "fallido")
        and not local_final(month, vid, info.get("title", vid))
        and not raw_ready(vid)
    ]
    if not vids:
        print(f"\n[OK] El lote {month} no tiene nada pendiente en este disco.")
        sys.exit(0)
    selected = [(month, vids)]

elif opts.todos:
    selected = build_months(only_pending=True)

elif opts.todo_local:
    selected = build_months(only_pending=False)

else:
    while True:
        pending = build_months(only_pending=True)
        print()
        if pending:
            print("LOTES POR DESCARGAR EN ESTE DISCO:")
            for i, (month, vids) in enumerate(pending, 1):
                failed = sum(1 for _, info in vids if info.get("status") == "fallido")
                tag = f"  ({failed} fallidos)" if failed else ""
                print(f"  [{i:2d}]  {month}  →  {len(vids)} videos{tag}")
        else:
            print("No hay lotes pendientes según el registro.")
        print()
        print("  [ A]  Todos los lotes pendientes")
        print("  [ L]  Todo lo que falte en ESTE disco")
        print("  [ 0]  Salir")
        print()
        choice = input("Selecciona un lote (número, A, L o 0): ").strip().lower()
        if choice in ("0", "q", "salir"):
            print("Saliendo.")
            sys.exit(0)
        if choice in ("a", "todos"):
            selected = pending
            break
        if choice in ("l", "local"):
            selected = build_months(only_pending=False)
            break
        if choice.isdigit():
            n = int(choice)
            if 1 <= n <= len(pending):
                selected = [pending[n - 1]]
                break
        if choice in registry:
            vids = [
                (vid, info) for vid, info in registry[choice].items()
                if info.get("status") in ("pendiente", "fallido")
                and not local_final(choice, vid, info.get("title", vid))
                and not raw_ready(vid)
            ]
            if vids:
                selected = [(choice, vids)]
                break
        print("Opción inválida. Intenta de nuevo.")

if not selected:
    print("\n[OK] No hay nada que descargar con esa selección.")
    sys.exit(0)

# ── Descartar lo que YouTube todavía no ha procesado ───────────────────────
selected, en_proceso, no_disponible = split_unavailable(selected)

if en_proceso:
    print()
    print(f"[AVISO] {len(en_proceso)} video(s) siguen EN PROCESO en YouTube "
          f"y no se pueden bajar todavía:")
    for month, vid, info in en_proceso[:10]:
        print(f"  - [{month}] {info.get('title', vid)} ({vid})")
    if len(en_proceso) > 10:
        print(f"  ... y {len(en_proceso) - 10} más")
    print("  YouTube responde: 'Estamos procesando el video'. "
          "No es DNS, ni la red, ni el script.")

if no_disponible:
    print()
    print(f"[AVISO] {len(no_disponible)} video(s) fueron rechazados o eliminados por YouTube:")
    for month, vid, info, est in no_disponible[:10]:
        print(f"  - [{month}] {info.get('title', vid)} ({vid}) → {est}")
    if len(no_disponible) > 10:
        print(f"  ... y {len(no_disponible) - 10} más")

if not selected:
    print("\n[OK] No queda nada descargable con esa selección.")
    sys.exit(0)

items = [(month, vid, info) for month, vids in selected for vid, info in vids]
if opts.limite and opts.limite > 0:
    items = items[:opts.limite]

preview(items)

if opts.dry_run:
    print("\n[DRY-RUN] No se descargó nada.")
    sys.exit(0)

if not opts.si:
    if not sys.stdin.isatty():
        print("\n[ERROR] No hay terminal interactiva. Usa --si para confirmar automáticamente.")
        sys.exit(1)
    answer = input("\n¿Continuar con la descarga? [s/N]: ").strip().lower()
    if answer not in ("s", "si", "sí", "y", "yes"):
        print("Cancelado.")
        sys.exit(0)

ok = skipped = failed = 0
sin_formatos_total = 0
sin_formatos_seguidos = 0
stopped_by_space = False
stopped_by_youtube = False
interrupted = False
start = time.time()
results = []

try:
    # ── Preflight: comprobar que YouTube devuelve formatos ─────────
    print()
    print("[PREFLIGHT] Comprobando que YouTube devuelve formatos...")
    _pre_vid = items[0][1]
    _pre_estado, _pre_detalle = probe_formats(_pre_vid)
    if _pre_estado == "sin_formatos":
        print("  ⏳ YouTube no devolvió formatos. Puede ser un bloqueo temporal.")
        if not wait_for_youtube(_pre_vid):
            print("\n⛔ YouTube sigue sin devolver formatos. No se descargó nada.")
            print("   Espera 10-30 minutos y vuelve a intentar.")
            sys.exit(1)
    elif _pre_estado == "ok":
        print("  ✅ YouTube responde correctamente.")
    else:
        print(f"  ⚠️  La prueba previa devolvió: {_pre_detalle}")
        print("     Se intentará la descarga igualmente.")

    for i, (month, vid, info) in enumerate(items, 1):
        title = info.get("title", vid)
        print()
        print(f"[{i}/{len(items)}] [{month}] {title}")
        print(f"  ID: {vid}")
        print(f"  ⏱️  {datetime.now():%H:%M:%S}", flush=True)

        prog = ProgresoVideo(i, len(items), month, title, vid)
        status, extra = download_one(month, vid, info, prog)
        results.append((status, month, title, extra))

        if status == "ok":
            ok += 1
            sin_formatos_seguidos = 0
        elif status == "skip":
            skipped += 1
            sin_formatos_seguidos = 0
        elif status == "space":
            stopped_by_space = True
            break
        elif status == "sin_formatos":
            failed += 1
            sin_formatos_total += 1
            sin_formatos_seguidos += 1
        else:
            failed += 1
            sin_formatos_seguidos = 0

        if sin_formatos_seguidos >= 3:
            print("\n⛔ YouTube está devolviendo 'sin formatos' de forma temporal.")
            print("   No es DNS, ni la red, ni el script. Se espera y se reintenta")
            print("   automáticamente para no fallar el resto del lote en falso.")
            if wait_for_youtube(vid):
                print("  ✅ YouTube volvió a responder. Continúo con el siguiente video.")
                print("     Este video quedó pendiente; se reintentará en la próxima ejecución.")
                sin_formatos_seguidos = 0
            else:
                print("   No se recuperó tras la espera. Se detiene el lote.")
                stopped_by_youtube = True
                break

        free = free_bytes()
        print(f"  💾 Libre: {human_gb(free)}", flush=True)
        if free < MIN_FREE_GB * 1024 ** 3:
            print(f"\n⛔ Espacio libre por debajo del mínimo ({MIN_FREE_GB:.1f} GB). Se detiene.")
            stopped_by_space = True
            break
        time.sleep(1)
except KeyboardInterrupt:
    interrupted = True
    print("\n\n⏹️  INTERRUMPIDO POR EL USUARIO")
    print("   Los archivos .part quedan en el disco para reanudar después.")
    try:
        with open(PROG_LOG, "a", encoding="utf-8") as fh:
            fh.write(f"{datetime.now():%Y-%m-%d %H:%M:%S} ⏹️ INTERRUMPIDO por el usuario\n")
    except Exception:
        pass

elapsed = time.time() - start

# Descargas parciales que quedan y se pueden reanudar
parciales = sorted(RAW.glob("dl_*.part*"))
if parciales:
    total_parcial = sum(p.stat().st_size for p in parciales if p.is_file())
    print()
    print(f"  ♻️  Descargas parciales en disco: {len(parciales)} archivo(s), "
          f"{fmt_bytes(total_parcial)} (se reanudan al volver a ejecutar).")
    for p in parciales[:10]:
        print(f"     - {p.name} ({fmt_bytes(p.stat().st_size)})")

raw_total = 0
for sc in RAW.glob("dl_*.json"):
    try:
        if json.loads(sc.read_text(encoding="utf-8")).get("status") == "crudo_listo":
            raw_total += 1
    except Exception:
        pass

print()
print("=" * 60)
print("  RESUMEN DESCARGA")
print("=" * 60)
print(f"  Descargados ahora   : {ok}")
print(f"  Ya estaban          : {skipped}")
print(f"  Fallidos            : {failed}")
print(f"  Sin formatos (temporal): {sin_formatos_total}")
print(f"  Interrumpido        : {'sí' if interrupted else 'no'}")
print(f"  Detenido por espacio: {'sí' if stopped_by_space else 'no'}")
print(f"  Detenido por YouTube: {'sí' if stopped_by_youtube else 'no'}")
print(f"  Tiempo              : {int(elapsed // 60)}m {int(elapsed % 60)}s")
print(f"  Crudos listos       : {raw_total}")
print(f"  Espacio libre       : {human_gb(free_bytes())}")
print(f"  Log de progreso     : {PROG_LOG}")

if results:
    print()
    print("  DETALLE POR VIDEO")
    print("  " + "-" * 56)
    for j, (status, month, title, extra) in enumerate(results, 1):
        extra = extra or {}
        icono = {"ok": "✅", "skip": "⏭️ ", "space": "⛔",
                 "fail": "❌", "sin_formatos": "⏳"}.get(status, "·")
        detalle = ""
        if status == "ok":
            detalle = (f"{fmt_bytes(extra.get('size', 0))} · "
                       f"{fmt_duracion(extra.get('elapsed', 0))}")
        elif status == "skip":
            detalle = {
                "mp4": "ya existía el MP4",
                "crudo": "ya existía el crudo",
                "adoptado": "crudo adoptado sin sidecar",
            }.get(extra.get("motivo"), "ya estaba")
        elif status == "fail":
            detalle = extra.get("error", "error")
        elif status == "sin_formatos":
            detalle = extra.get("error", "YouTube no devolvió formatos")
        elif status == "space":
            detalle = "sin espacio suficiente"
        print(f"  {icono} {j:3d}. [{month}] {title[:66]}")
        if detalle:
            print(f"         {detalle}")

print()
print("  Siguiente paso (puede ser SIN wifi):")
print("    02_TRANSCODIFICAR_CRUDOS_MP4.sh")
print("=" * 60)

if interrupted:
    sys.exit(130)
sys.exit(1 if failed else 0)
PY

echo "[OK] Lanzando descarga..."
echo ""
rc=0
if python3 "$PY_TMP" "$@"; then
    rc=0
else
    rc=$?
    echo ""
    echo "[AVISO] El paso 1 terminó con código $rc."
fi

NO_PAUSE=0
for arg in "$@"; do
    case "$arg" in
        --si|--dry-run) NO_PAUSE=1 ;;
    esac
done

echo ""
if [ "$NO_PAUSE" -eq 0 ] && [ -t 0 ]; then
    read -r -p "Presiona Enter para cerrar..." || true
fi
exit "$rc"
