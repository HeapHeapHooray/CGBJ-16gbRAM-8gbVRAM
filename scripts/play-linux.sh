#!/usr/bin/env bash
set -euo pipefail

# Linux + GE-Proton / vkd3d-proton launcher for cool_fox (pareto-residency)
# Tuned for 8 GB RAM + 8 GB VRAM (Xbox Series S profile + VICTORY_LOW_RAM=1).

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd -- "$SCRIPT_DIR/.." && pwd)"
RUNTIME_DIR="${VICTORY_LINUX_RUNTIME:-$HOME/cool-fox-runtime}"
SAVED_PATH_FILE="$RUNTIME_DIR/game-path.txt"
FALLBACK_SAVED_PATHS=(
  "$HOME/victory-7900xtx-runtime/game-path.txt"
  "$HOME/dexnom-runtime/game-path.txt"
)
DEXNOM_D3DCOMPILER="$HOME/dexnom-runtime/prefix/pfx/drive_c/windows/system32/d3dcompiler_47.dll"

# Auto-detect GE-Proton or Proton unless PROTON_DIR is explicitly set
if [[ -z "${PROTON_DIR:-}" ]]; then
  for candidate in \
    "$HOME/.local/share/Steam/compatibilitytools.d/GE-Proton11-14-x86_64" \
    "$HOME/.local/share/Steam/compatibilitytools.d"/GE-Proton* \
    "$HOME/.local/share/Steam/steamapps/common/Proton - Experimental" \
    "$HOME/.local/share/Steam/steamapps/common"/Proton*; do
    if [[ -x "$candidate/proton" ]]; then
      PROTON_DIR="$candidate"
      break
    fi
  done
fi

if [[ -z "${PROTON_DIR:-}" || ! -x "$PROTON_DIR/proton" ]]; then
  echo "Error: Proton not found. Set PROTON_DIR=/path/to/GE-Proton." >&2
  exit 1
fi

usage() {
  cat <<EOF
Usage:
  $0 [/path/to/game_scarlett_master.exe] [options]

Options:
  --ultra-fast       Maximum FPS mode (720p, WIDE_MERGE, 1 GB VRAM card buffers, 12-thread fan-out)
  --fast             Enable pareto-residency speedups (1080p, VICTORY_THIN, RELAY=1, etc.)
  --safe             Force synchronous safe mode (default on Linux/Proton)
  --rt               Enable ray-traced indirect lighting (slower, more VRAM)
  --series-x         Use Xbox Series X profile (13.5 GB title memory; default is series-s)
  --series-s         Use Xbox Series S profile (7.6 GB title memory; default for 8 GB RAM)
  --build <profile>  release (default) or diag
  --shaders          Pre-translate all shader archives ahead of time
  --warm             Pre-warm D3D12 pipelines (--used)
  --victory [args..] Pass arguments directly to victory.exe
  -h, --help         Show this help
EOF
}

to_wine_path() {
  local p
  p="$(realpath -m "$1")"
  printf 'Z:%s' "${p//\//\\}"
}

MODE="play"
FAST=0
ULTRA_FAST=0
RT=0
DUMP=0
CONSOLE="${VICTORY_CONSOLE:-series-s}"
BUILD_PROFILE="release"
GAME_LINUX_PATH=""
EXTRA_ARGS=()

while [[ $# -gt 0 ]]; do
  case "$1" in
    -h|--help)
      usage
      exit 0
      ;;
    --ultra-fast)
      FAST=1
      ULTRA_FAST=1
      shift
      ;;
    --fast)
      FAST=1
      ULTRA_FAST=0
      shift
      ;;
    --safe)
      FAST=0
      ULTRA_FAST=0
      shift
      ;;
    --dump)
      DUMP=1
      BUILD_PROFILE="diag"
      shift
      ;;
    --rt)
      RT=1
      shift
      ;;
    --series-s)
      CONSOLE="series-s"
      shift
      ;;
    --series-x)
      CONSOLE="series-x"
      shift
      ;;
    --build)
      BUILD_PROFILE="${2:-release}"
      shift 2
      ;;
    --shaders)
      MODE="shaders"
      shift
      ;;
    --warm)
      MODE="warm"
      shift
      ;;
    --victory)
      MODE="victory"
      shift
      EXTRA_ARGS=("$@")
      break
      ;;
    *)
      if [[ -z "$GAME_LINUX_PATH" && "$1" != -* ]]; then
        GAME_LINUX_PATH="$1"
      else
        EXTRA_ARGS+=("$1")
      fi
      shift
      ;;
  esac
done

VICTORY_EXE="$REPO_DIR/target/x86_64-pc-windows-msvc/$BUILD_PROFILE/victory.exe"
if [[ ! -f "$VICTORY_EXE" ]]; then
  echo "Error: $VICTORY_EXE not found. Build it first:" >&2
  echo "  cd $REPO_DIR && PATH=\"\$HOME/.cache/cargo-xwin:/opt/rocm/lib/llvm/bin:\$PATH\" cargo xwin build --locked --$BUILD_PROFILE --target x86_64-pc-windows-msvc -p victory" >&2
  exit 1
fi

mkdir -p "$RUNTIME_DIR/prefix" "$RUNTIME_DIR/cache" "$RUNTIME_DIR/data" "$RUNTIME_DIR/vkd3d-cache" "$RUNTIME_DIR/logs"

# Seed settings.xml if missing
SETTINGS_DST="$RUNTIME_DIR/data/7952987A/storage/settings/settings.xml"
SETTINGS_SRC="$HOME/dexnom-runtime/state/7952987A/storage/settings/settings.xml"
if [[ ! -f "$SETTINGS_DST" && -f "$SETTINGS_SRC" ]]; then
  mkdir -p "$(dirname "$SETTINGS_DST")"
  cp -f "$SETTINGS_SRC" "$SETTINGS_DST"
fi

# Proton + vkd3d-proton environment
export STEAM_COMPAT_DATA_PATH="$RUNTIME_DIR/prefix"
export STEAM_COMPAT_CLIENT_INSTALL_PATH="${STEAM_COMPAT_CLIENT_INSTALL_PATH:-$HOME/.local/share/Steam}"
export VKD3D_CONFIG="${VKD3D_CONFIG:-descriptor_heap,descriptor_heap_robustness,skip_null_sparse_tiles}"
export VKD3D_SHADER_CACHE_PATH="$RUNTIME_DIR/vkd3d-cache"
export WINEDLLOVERRIDES="${WINEDLLOVERRIDES:-d3dcompiler_47=n,b}"
export MESA_VK_WSI_PRESENT_MODE="${MESA_VK_WSI_PRESENT_MODE:-fifo}"
export MALLOC_ARENA_MAX="${MALLOC_ARENA_MAX:-2}"

# Ensure native d3dcompiler_47.dll is in the prefix (required for compose.rs & cs_5_1 host shaders).
# If the prefix hasn't been initialized yet, bootstrap it once so system32 exists before launching.
PREFIX_D3DCOMPILER="$RUNTIME_DIR/prefix/pfx/drive_c/windows/system32/d3dcompiler_47.dll"
if [[ -f "$DEXNOM_D3DCOMPILER" ]]; then
  if [[ ! -d "$(dirname "$PREFIX_D3DCOMPILER")" ]]; then
    "$PROTON_DIR/proton" run cmd /c exit >/dev/null 2>&1 || true
  fi
  if [[ -d "$(dirname "$PREFIX_D3DCOMPILER")" ]]; then
    CUR_SIZE=$(stat -c%s "$PREFIX_D3DCOMPILER" 2>/dev/null || echo 0)
    if [[ "$CUR_SIZE" -lt 1000000 ]]; then
      cp -f "$DEXNOM_D3DCOMPILER" "$PREFIX_D3DCOMPILER"
    fi
  fi
fi

export VICTORY_CACHE_DIR="$(to_wine_path "$RUNTIME_DIR/cache")"
export VICTORY_DATA_DIR="$(to_wine_path "$RUNTIME_DIR/data")"
export VICTORY_LOG_FILE="${VICTORY_LOG_FILE:-$(to_wine_path "$RUNTIME_DIR/logs/latest.log")}"

ulimit -n 524288 2>/dev/null || ulimit -n "$(ulimit -Hn)" 2>/dev/null || true

if [[ "$MODE" == "victory" ]]; then
  exec "$PROTON_DIR/proton" run "$VICTORY_EXE" "${EXTRA_ARGS[@]}"
fi

if [[ "$MODE" == "warm" ]]; then
  exec "$PROTON_DIR/proton" run "$VICTORY_EXE" warm --used "${EXTRA_ARGS[@]}"
fi

if [[ -z "$GAME_LINUX_PATH" && -f "$SAVED_PATH_FILE" ]]; then
  GAME_LINUX_PATH="$(cat "$SAVED_PATH_FILE")"
fi
if [[ -z "$GAME_LINUX_PATH" ]]; then
  for fallback in "${FALLBACK_SAVED_PATHS[@]}"; do
    if [[ -f "$fallback" ]]; then
      GAME_LINUX_PATH="$(cat "$fallback")"
      break
    fi
  done
fi

if [[ -z "$GAME_LINUX_PATH" ]]; then
  echo "Error: No game executable path provided or saved yet." >&2
  usage >&2
  exit 1
fi

if [[ ! -f "$GAME_LINUX_PATH" ]]; then
  echo "Error: Game executable not found: $GAME_LINUX_PATH" >&2
  exit 1
fi

GAME_LINUX_PATH="$(realpath "$GAME_LINUX_PATH")"
printf '%s\n' "$GAME_LINUX_PATH" > "$SAVED_PATH_FILE"
GAME_DIR_LINUX="$(dirname "$GAME_LINUX_PATH")"
GAME_WINE_PATH="$(to_wine_path "$GAME_LINUX_PATH")"
export VICTORY_GAME_DIR="$(to_wine_path "$GAME_DIR_LINUX")"

if [[ "$MODE" == "shaders" ]]; then
  SHADER_ARCHIVES=()
  while IFS= read -r -d '' f; do
    SHADER_ARCHIVES+=("$(to_wine_path "$f")")
  done < <(find "$GAME_DIR_LINUX" -maxdepth 2 -iname '*shader*.rpf' -print0)
  if [[ ${#SHADER_ARCHIVES[@]} -eq 0 ]]; then
    echo "Error: No shader archives found in $GAME_DIR_LINUX" >&2
    exit 1
  fi
  exec "$PROTON_DIR/proton" run "$VICTORY_EXE" shaders "${SHADER_ARCHIVES[@]}" "${EXTRA_ARGS[@]}"
fi

# === 8 GB RAM + 8 GB VRAM Linux/Proton memory budget ===
export VICTORY_LOW_RAM="${VICTORY_LOW_RAM:-1}"
if [[ "$ULTRA_FAST" -eq 1 ]]; then
  export VICTORY_DISPLAY_MODE="${VICTORY_DISPLAY_MODE:-1280x720}"
  export VICTORY_WINDOW_KB="${VICTORY_WINDOW_KB:-128}"
  export VICTORY_TEXTURE_BUDGET_MB="${VICTORY_TEXTURE_BUDGET_MB:-512}"
  export VICTORY_TEXTURE_STAGE_MB="${VICTORY_TEXTURE_STAGE_MB:-32}"
  export VICTORY_SEND_POOL_MB="${VICTORY_SEND_POOL_MB:-32}"
  export VICTORY_LIST_POOL_MAX="${VICTORY_LIST_POOL_MAX:-6}"
  export VICTORY_LIST_POOL_MB="${VICTORY_LIST_POOL_MB:-12}"
  export VICTORY_SCRATCH_POOL_MB="${VICTORY_SCRATCH_POOL_MB:-12}"
  export VICTORY_SNAPSHOT_POOL_MB="${VICTORY_SNAPSHOT_POOL_MB:-12}"
else
  export VICTORY_DISPLAY_MODE="${VICTORY_DISPLAY_MODE:-1920x1080}"
  export VICTORY_WINDOW_KB="${VICTORY_WINDOW_KB:-128}"
  export VICTORY_TEXTURE_BUDGET_MB="${VICTORY_TEXTURE_BUDGET_MB:-640}"
fi
export VICTORY_KEEP_FREED="${VICTORY_KEEP_FREED:-0}"
export VICTORY_LIST_POOL_MAX="${VICTORY_LIST_POOL_MAX:-8}"
export VICTORY_LIST_POOL_MB="${VICTORY_LIST_POOL_MB:-16}"
export VICTORY_SCRATCH_POOL_MB="${VICTORY_SCRATCH_POOL_MB:-16}"
export VICTORY_SNAPSHOT_POOL="${VICTORY_SNAPSHOT_POOL:-16}"
export VICTORY_SNAPSHOT_POOL_MB="${VICTORY_SNAPSHOT_POOL_MB:-16}"
export VICTORY_KEEP_SNAPSHOTS_MB="${VICTORY_KEEP_SNAPSHOTS_MB:-32}"
export VICTORY_STAGING_POOL_BLOCKS="${VICTORY_STAGING_POOL_BLOCKS:-0}"
export VICTORY_RIPE_BLOCKS="${VICTORY_RIPE_BLOCKS:-2}"
export VICTORY_SHOW_AFTER="${VICTORY_SHOW_AFTER:-1}"
export VICTORY_WINDOW_TAILS="${VICTORY_WINDOW_TAILS:-1}"
export VICTORY_INPLACE="${VICTORY_INPLACE:-0}"
export VICTORY_SEND_POOL_MB="${VICTORY_SEND_POOL_MB:-32}"
export VICTORY_PIPELINE_LOWEST="${VICTORY_PIPELINE_LOWEST:-0}"
export VICTORY_MAP_THREADS="${VICTORY_MAP_THREADS:-1}"
export VICTORY_TEXTURE_POOL="${VICTORY_TEXTURE_POOL:-1}"
export VICTORY_HELD_LEVELS="${VICTORY_HELD_LEVELS:-1}"
export VICTORY_TEXTURE_SWEEP="${VICTORY_TEXTURE_SWEEP:-whole}"
export VICTORY_TEXTURE_STAGE_MB="${VICTORY_TEXTURE_STAGE_MB:-64}"
export VICTORY_TEXTURE_CATCHUP="${VICTORY_TEXTURE_CATCHUP:-0}"
export VICTORY_MEMORY_CARD_MB="${VICTORY_MEMORY_CARD_MB:-128}"
export VICTORY_CARD_ROOM_FOR_TARGETS_MB="${VICTORY_CARD_ROOM_FOR_TARGETS_MB:-1280}"
export VICTORY_TEXTURE_ROOM_PERCENT="${VICTORY_TEXTURE_ROOM_PERCENT:-70}"
export VICTORY_DSTORAGE_STAGING_MB="${VICTORY_DSTORAGE_STAGING_MB:-64}"
export VICTORY_DSTORAGE_IO="${VICTORY_DSTORAGE_IO:-direct}"
export VICTORY_MEMORY_MAP="${VICTORY_MEMORY_MAP:-0}"
export VICTORY_PIPELINE_WAIT_MS="${VICTORY_PIPELINE_WAIT_MS:-500}"
export VICTORY_AMBIENT="${VICTORY_AMBIENT:-0.8}"
export VICTORY_AMBIENT_AIR="${VICTORY_AMBIENT_AIR:-1.5}"
# In-window compact FPS/RAM/VRAM/GTT overlay (toggle anytime with F3; VICTORY_FPS=0 to start hidden, VICTORY_PANEL=1 for full 9-line panel)
export VICTORY_FPS="${VICTORY_FPS:-1}"

# === Common Linux/Proton/RADV safety defaults ===
export VICTORY_TITLE_PRIORITIES="${VICTORY_TITLE_PRIORITIES:-0}"
export VICTORY_CARD_AWAKE="${VICTORY_CARD_AWAKE:-0}"
export VICTORY_WAIT_RESIDENT="${VICTORY_WAIT_RESIDENT:-0}"
export VICTORY_RAW_VIEWS="${VICTORY_RAW_VIEWS:-1}"
export VICTORY_RDNA_FLOAT="${VICTORY_RDNA_FLOAT:-0}"
export VICTORY_SKIP_PIPELINES="${VICTORY_SKIP_PIPELINES:-a1b20bc47e3c9597,e8c962358d862e3f,559d9f0184e15fe3,32ed072b9f845048,17829ac71aab4e8d,afeea48bbb9913ad}"

if [[ "$ULTRA_FAST" -eq 1 ]]; then
  # === Ultra-fast mode: max CPU/GPU throughput + tight RAM budget ===
  # Keeping CARD_BUFFERS_MB high (768-1024 MB) moves shader-written >=256 KiB
  # buffers into free VRAM so the CPU doesn't snapshot 650+ MB/frame in RAM.
  export VICTORY_PIPELINE_WORKERS="${VICTORY_PIPELINE_WORKERS:-6}"
  export VICTORY_CARD_BUFFERS_MB="${VICTORY_CARD_BUFFERS_MB:-1024}"
  export VICTORY_CARD_BUFFERS_MIN_KB="${VICTORY_CARD_BUFFERS_MIN_KB:-256}"
  export VICTORY_TEXTURE_NO_WAIT="${VICTORY_TEXTURE_NO_WAIT:-1}"
  export VICTORY_RELAY="${VICTORY_RELAY:-1}"
  export VICTORY_LATE_WAIT="${VICTORY_LATE_WAIT:-2}"
  export VICTORY_ASYNC_SUBMIT="${VICTORY_ASYNC_SUBMIT:-1}"
  export VICTORY_WIDE_BACK="${VICTORY_WIDE_BACK:-1}"
  export VICTORY_WIDE_MERGE="${VICTORY_WIDE_MERGE:-1}"
  export VICTORY_WIDE_REFRESH="${VICTORY_WIDE_REFRESH:-1}"
  export VICTORY_WIDE_FILLS="${VICTORY_WIDE_FILLS:-1}"
  export VICTORY_GUARD_REST="${VICTORY_GUARD_REST:-5000}"
  export VICTORY_CARD_REHASH_RUNS="${VICTORY_CARD_REHASH_RUNS:-1}"
  export VICTORY_JOIN_COPIES="${VICTORY_JOIN_COPIES:-1}"
  export VICTORY_INDIRECT_WINDOW="${VICTORY_INDIRECT_WINDOW:-1}"
  export VICTORY_RELAY_COPY="${VICTORY_RELAY_COPY:-1}"
  export VICTORY_CARD_STEPS="${VICTORY_CARD_STEPS:-2}"
  export VICTORY_INDIRECT_BATCH="${VICTORY_INDIRECT_BATCH:-2}"
  export VICTORY_THIN="${VICTORY_THIN:-1}"
  export VICTORY_THIN_THREADS="${VICTORY_THIN_THREADS:-12}"
  export VICTORY_JOIN_PARTS="${VICTORY_JOIN_PARTS:-12}"
  export VICTORY_VIEW_THREADS="${VICTORY_VIEW_THREADS:-8}"
  export VICTORY_LAND_THREADS="${VICTORY_LAND_THREADS:-8}"
  export VICTORY_UPLOAD_AHEAD="${VICTORY_UPLOAD_AHEAD:-1}"
  export VICTORY_LEVELS_ON_DEMAND="${VICTORY_LEVELS_ON_DEMAND:-0}"
elif [[ "$FAST" -eq 1 ]]; then
  export VICTORY_PIPELINE_WORKERS="${VICTORY_PIPELINE_WORKERS:-8}"
  export VICTORY_CARD_BUFFERS_MB="${VICTORY_CARD_BUFFERS_MB:-768}"
  export VICTORY_CARD_BUFFERS_MIN_KB="${VICTORY_CARD_BUFFERS_MIN_KB:-256}"
  export VICTORY_TEXTURE_NO_WAIT="${VICTORY_TEXTURE_NO_WAIT:-1}"
  export VICTORY_RELAY="${VICTORY_RELAY:-1}"
  export VICTORY_LATE_WAIT="${VICTORY_LATE_WAIT:-2}"
  export VICTORY_ASYNC_SUBMIT="${VICTORY_ASYNC_SUBMIT:-1}"
  export VICTORY_WIDE_BACK="${VICTORY_WIDE_BACK:-1}"
  export VICTORY_CARD_REHASH_RUNS="${VICTORY_CARD_REHASH_RUNS:-1}"
  export VICTORY_JOIN_COPIES="${VICTORY_JOIN_COPIES:-1}"
  export VICTORY_INDIRECT_WINDOW="${VICTORY_INDIRECT_WINDOW:-1}"
  export VICTORY_RELAY_COPY="${VICTORY_RELAY_COPY:-1}"
  export VICTORY_CARD_STEPS="${VICTORY_CARD_STEPS:-2}"
  export VICTORY_INDIRECT_BATCH="${VICTORY_INDIRECT_BATCH:-2}"
  export VICTORY_THIN="${VICTORY_THIN:-1}"
  export VICTORY_THIN_THREADS="${VICTORY_THIN_THREADS:-8}"
  export VICTORY_JOIN_PARTS="${VICTORY_JOIN_PARTS:-8}"
  export VICTORY_VIEW_THREADS="${VICTORY_VIEW_THREADS:-6}"
  export VICTORY_LAND_THREADS="${VICTORY_LAND_THREADS:-6}"
  export VICTORY_UPLOAD_AHEAD="${VICTORY_UPLOAD_AHEAD:-1}"
  export VICTORY_LEVELS_ON_DEMAND="${VICTORY_LEVELS_ON_DEMAND:-0}"
else
  export VICTORY_PIPELINE_WORKERS="${VICTORY_PIPELINE_WORKERS:-4}"
  export VICTORY_CARD_BUFFERS_MB="${VICTORY_CARD_BUFFERS_MB:-192}"
  export VICTORY_LATE_WAIT="${VICTORY_LATE_WAIT:-0}"
  export VICTORY_RELAY="${VICTORY_RELAY:-0}"
  export VICTORY_ASYNC_SUBMIT="${VICTORY_ASYNC_SUBMIT:-0}"
  export VICTORY_UNDER_WIDE="${VICTORY_UNDER_WIDE:-0}"
  export VICTORY_LAND_ECHO="${VICTORY_LAND_ECHO:-0}"
  export VICTORY_THIN="${VICTORY_THIN:-0}"
  export VICTORY_VIEW_COPY="${VICTORY_VIEW_COPY:-0}"
  export VICTORY_VIEW_THREADS="${VICTORY_VIEW_THREADS:-1}"
  export VICTORY_HEAP_SYNC_ASIDE="${VICTORY_HEAP_SYNC_ASIDE:-0}"
  export VICTORY_HEAP_PASS_ASIDE="${VICTORY_HEAP_PASS_ASIDE:-0}"
  export VICTORY_QUICK_MIRROR="${VICTORY_QUICK_MIRROR:-0}"
  export VICTORY_LIST_VIEWS="${VICTORY_LIST_VIEWS:-0}"
  export VICTORY_SEND_OWN="${VICTORY_SEND_OWN:-0}"
  export VICTORY_COPIES_IN_PLACE="${VICTORY_COPIES_IN_PLACE:-0}"
  export VICTORY_DIRECT_WRITES="${VICTORY_DIRECT_WRITES:-0}"
  export VICTORY_BIND_CACHE="${VICTORY_BIND_CACHE:-0}"
  export VICTORY_DECLARE_ONCE="${VICTORY_DECLARE_ONCE:-0}"
  export VICTORY_SAME_RECORDS="${VICTORY_SAME_RECORDS:-0}"
  export VICTORY_VIEW_BYTES="${VICTORY_VIEW_BYTES:-0}"
  export VICTORY_TEXTURE_NO_WAIT="${VICTORY_TEXTURE_NO_WAIT:-0}"
  export VICTORY_TEXTURE_GUARD="${VICTORY_TEXTURE_GUARD:-0}"
  export VICTORY_GUARD_REST="${VICTORY_GUARD_REST:-0}"
  export VICTORY_LIGHT_REFRESH="${VICTORY_LIGHT_REFRESH:-0}"
fi

if [[ "$RT" -eq 1 ]]; then
  export VICTORY_BVH_BUILDER="${VICTORY_BVH_BUILDER:-1}"
else
  export VICTORY_BVH_FENCES="${VICTORY_BVH_FENCES:-0}"
  export VICTORY_BVH_BOUNDS="${VICTORY_BVH_BOUNDS:-0}"
fi

if [[ "$DUMP" -eq 1 ]]; then
  mkdir -p "$RUNTIME_DIR/logs/captures"
  export VICTORY_CAPTURE="$(to_wine_path "$RUNTIME_DIR/logs/captures")"
  export VICTORY_CAPTURE_FRAMES="${VICTORY_CAPTURE_FRAMES:-128}"
  export VICTORY_LATE_WAIT=0
  export VICTORY_RELAY=0
fi

exec "$PROTON_DIR/proton" run "$VICTORY_EXE" run "$GAME_WINE_PATH" --execute --console "$CONSOLE" "${EXTRA_ARGS[@]}"
