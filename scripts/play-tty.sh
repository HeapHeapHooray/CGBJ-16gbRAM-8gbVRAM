#!/usr/bin/env bash
set -euo pipefail

# Ultra-minimal gaming session launcher (~35 MB RAM, ~40 MB VRAM)
# Runs GTA VI (cool_fox) directly on a Linux TTY without KDE Plasma, freeing
# ~4-5 GB of RAM and ~3 GB of VRAM so the game fits in physical RAM with 0 swap.
#
# Usage from a Linux TTY (after logging out of KDE Plasma, press Ctrl+Alt+F3):
#   /home/heap/cool_fox/scripts/play-tty.sh --ultra-fast
#   /home/heap/cool_fox/scripts/play-tty.sh --fast
#   /home/heap/cool_fox/scripts/play-tty.sh --shell   # minimal X11 + konsole

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
PLAY_SCRIPT="$SCRIPT_DIR/play-linux.sh"

usage() {
  cat <<EOF
Usage:
  $0 [--ultra-fast | --fast | --safe | ...play-linux.sh options]
  $0 --shell

Runs cool_fox in a bare temporary Xorg (or cage/openbox if installed) session
from a Linux TTY with ~35 MB RAM and ~40 MB VRAM overhead (no KDE Plasma).

Steps to use:
  1. Log out of KDE Plasma (so kwin_wayland & plasmashell exit and free RAM/VRAM).
     Optional: from the TTY you can also stop the login screen for another ~200 MB:
       sudo systemctl stop plasmalogin
  2. Switch to a text console: press Ctrl+Alt+F3 and log in as your user.
  3. Run:
       $0 --ultra-fast
  4. When you exit the game, the temporary X session closes automatically.
     (If you stopped plasmalogin, restart it with: sudo systemctl start plasmalogin)
EOF
}

SHELL_ONLY=0
PASS_ARGS=()
for arg in "$@"; do
  case "$arg" in
    -h|--help)
      usage
      exit 0
      ;;
    --shell)
      SHELL_ONLY=1
      ;;
    *)
      PASS_ARGS+=("$arg")
      ;;
  esac
done

if [[ ${#PASS_ARGS[@]} -eq 0 && "$SHELL_ONLY" -eq 0 ]]; then
  PASS_ARGS=("--ultra-fast")
fi

# Guard against running inside an already-active KDE/Wayland session
if [[ -n "${WAYLAND_DISPLAY:-}" || -n "${DISPLAY:-}" ]]; then
  echo "You are currently inside a graphical session (DISPLAY=${DISPLAY:-none}, WAYLAND_DISPLAY=${WAYLAND_DISPLAY:-none})." >&2
  echo "To actually free KDE Plasma's ~4-5 GB RAM and ~3 GB VRAM:" >&2
  echo "  1. Log out of KDE Plasma." >&2
  echo "  2. Press Ctrl+Alt+F3 to open a TTY and log in." >&2
  echo "  3. Run: $0 ${PASS_ARGS[*]:---ultra-fast}" >&2
  exit 1
fi

VT="${XDG_VTNR:-}"
if [[ -z "$VT" ]]; then
  TTY_DEV="$(tty 2>/dev/null || true)"
  if [[ "$TTY_DEV" =~ ^/dev/tty([0-9]+)$ ]]; then
    VT="${BASH_REMATCH[1]}"
  else
    echo "Error: Run this script directly from a Linux console TTY (Ctrl+Alt+F3)." >&2
    exit 1
  fi
fi

# Show available RAM/VRAM before launching
echo "=== Free memory before minimal session ==="
free -h
if [[ -r /sys/class/drm/card0/device/mem_info_vram_used ]]; then
  VRAM_USED=$(cat /sys/class/drm/card*/device/mem_info_vram_used 2>/dev/null | head -n1 || echo 0)
  GTT_USED=$(cat /sys/class/drm/card*/device/mem_info_gtt_used 2>/dev/null | head -n1 || echo 0)
  echo "GPU baseline: VRAM=$((VRAM_USED >> 20)) MiB, GTT=$((GTT_USED >> 20)) MiB"
fi

# Prefer cage (Wayland single-app kiosk) if installed, else bare Xorg via xinit
if command -v cage >/dev/null 2>&1 && [[ "$SHELL_ONLY" -eq 0 ]]; then
  echo "Launching in minimal Wayland kiosk (cage)..."
  exec cage -s -- "$PLAY_SCRIPT" "${PASS_ARGS[@]}"
fi

# Pick a free X11 display number (:0 if KDE is logged out, else :1, :2, ...)
DISP_NUM=0
while [[ -e "/tmp/.X${DISP_NUM}-lock" || -S "/tmp/.X11-unix/X${DISP_NUM}" ]]; do
  DISP_NUM=$((DISP_NUM + 1))
done
DISP=":${DISP_NUM}"

# Build a temporary xinit client script
XINIT_CLIENT="$(mktemp "${XDG_RUNTIME_DIR:-/tmp}/cool-fox-xinit.XXXXXX.sh")"
trap 'rm -f "$XINIT_CLIENT"' EXIT

cat > "$XINIT_CLIENT" <<EOF
#!/usr/bin/env bash
set -euo pipefail
# Disable screen blanking / DPMS and set solid black backdrop
xset s off -dpms s noblank 2>/dev/null || true
xsetroot -solid black 2>/dev/null || true

# Start a lightweight WM if installed (openbox ~12 MB, fluxbox ~10 MB)
WM_PID=""
if command -v openbox >/dev/null 2>&1; then
  openbox >/dev/null 2>&1 &
  WM_PID=\$!
elif command -v fluxbox >/dev/null 2>&1; then
  fluxbox >/dev/null 2>&1 &
  WM_PID=\$!
fi

cleanup() {
  if [[ -n "\$WM_PID" ]]; then
    kill "\$WM_PID" 2>/dev/null || true
  fi
}
trap cleanup EXIT
EOF

if [[ "$SHELL_ONLY" -eq 1 ]]; then
  cat >> "$XINIT_CLIENT" <<'EOF'
if command -v xterm >/dev/null 2>&1; then
  exec xterm -maximized
else
  exec konsole
fi
EOF
else
  # Quote arguments safely into the xinit client script
  printf 'exec %q' "$PLAY_SCRIPT" >> "$XINIT_CLIENT"
  for a in "${PASS_ARGS[@]}"; do
    printf ' %q' "$a" >> "$XINIT_CLIENT"
  done
  printf '\n' >> "$XINIT_CLIENT"
fi

chmod +x "$XINIT_CLIENT"

echo "Starting minimal Xorg on display $DISP (vt${VT})..."
xinit "$XINIT_CLIENT" -- /usr/bin/Xorg "$DISP" "vt${VT}" -keeptty -nolisten tcp -noreset
