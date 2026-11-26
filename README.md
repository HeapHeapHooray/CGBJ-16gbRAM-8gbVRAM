# cool_fox (Low-Spec Fork)

A fork of **CGBJ** ([codec-d/cool_fox](https://github.com/codec-d/cool_fox)), built on [VIctory](https://github.com/Marvisak/VIctory) and [VIctory-7900XTX](https://github.com/avatarmanz/VIctory-7900XTX), aimed at running the title at **~5 FPS on 8 GB VRAM and 16 GB RAM** (with first-class Linux / Proton / RADV support alongside Windows).

**This repository contains no game files, code or assets.** You need your own copy of the game. It is not affiliated with or endorsed by the game's developer or publisher.

## Target Hardware & Requirements

- **Target:** ~5 FPS playable/testable baseline on **8 GB VRAM + 16 GB RAM** using the **Xbox Series S** profile (`7.6 GiB` title memory) and low-RAM residency budgets.
- **CPU:** x86-64 with AVX2.
- **GPU:** Direct3D 12 GPU with Shader Model 6.6 and mesh shaders (or Vulkan equivalent via `vkd3d-proton` on Linux, tested on AMD RDNA 3 / RADV).
- **OS:** Linux (with GE-Proton / `vkd3d-proton`) or Windows 10/11 x64.
- **Game files:** Your own complete Xbox dump (`game_scarlett_master.exe` and data files).

## What This Fork Adds

On top of CGBJ's `pareto-residency` Windows fork (two-plane compose, fallback heaps, residency guard, Wave32 lowering, async/thin submission, and 32 GB RAM residency budgets):

- **Low-RAM mode (`VICTORY_LOW_RAM=1`)**: Auto-enabled on hosts with `<= 12 GiB` RAM (and enabled by default in the Linux launcher). Lowers pool, staging, snapshot, send-pool, and DirectStorage budgets, drops oversized one-off snapshot buffers immediately, wires `xmem` placeholder ranges into `watch::PLACEHOLDERS`, and tracks physical RAM alongside commit so swap does not mask memory pressure.
- **AMD RDNA 3 / Linux (`vkd3d-proton` + RADV) stability**:
  - Fixes SQC (data) GPUVM page faults at `0x0+offset` by backing null CBVs, null raw buffer SRVs/UAVs, the fallback view heap, and unset root views with live 64 KiB zero-filled GPU buffers.
  - Adds a `VIEW_BUFFER` guard in `SLOT_STRIDES` / `SLOT_TABLE_STRIDES` and reserves live zero-backed buffer SRV/CBV and UAV fallback slots when raw twins do not fit inside `vkd3d-proton`'s 1,000,000-descriptor heap cap.
  - Enables `VKD3D_CONFIG=descriptor_heap,descriptor_heap_robustness`.
  - Adds pre-compile pipeline skipping (`VICTORY_SKIP_PIPELINES`) and a hung-worker watchdog in both `release` and `diag` builds.
- **In-window performance HUD (`VICTORY_FPS=1`)**: Compact release-build FPS / RAM / VRAM / GTT overlay toggled anytime with **F3** (`VICTORY_FPS=0` to start hidden, `VICTORY_PANEL=1` for the full 9-line panel), plus `VICTORY_LOG_FILE` file logging.
- **Linux & TTY launchers**:
  - [`scripts/play-linux.sh`](scripts/play-linux.sh): GE-Proton + `vkd3d-proton` launcher tuned for 8 GB VRAM and tight system RAM.
  - [`scripts/play-tty.sh`](scripts/play-tty.sh): Minimal Linux TTY launcher (using `cage` or bare Xorg via `xinit`, ~35 MB RAM / ~40 MB VRAM overhead) to free desktop compositor RAM/VRAM before launching.

## Building from Source

### Linux (cross-compiling `victory.exe` for Proton)

Install the pinned Rust toolchain (`rust-toolchain.toml`), `cargo-xwin`, and LLVM/lld, then build:

```bash
cargo xwin build --locked --release --target x86_64-pc-windows-msvc -p victory
```

For diagnostics/capture support, substitute `--profile diag --features diagnostics`.

### Windows (native MSVC)

Install the pinned Rust toolchain and the MSVC C++ build tools with a Windows SDK, then build:

```powershell
cargo build --release --locked -p victory
```

## Running on Linux (GE-Proton / `vkd3d-proton`)

Use [`scripts/play-linux.sh`](scripts/play-linux.sh) and pass the path to your dump's `game_scarlett_master.exe` on the first run (the path is saved under `~/cool-fox-runtime/game-path.txt` for subsequent runs):

```bash
# Pre-translate shaders and warm pipelines ahead of time (optional, recommended)
./scripts/play-linux.sh /path/to/game_scarlett_master.exe --shaders
./scripts/play-linux.sh --warm

# Launch modes (default is --safe, Series S profile, VICTORY_LOW_RAM=1)
./scripts/play-linux.sh /path/to/game_scarlett_master.exe --safe        # Synchronous safe baseline (1080p)
./scripts/play-linux.sh --fast                                          # 1080p with thin/async/relay speedups
./scripts/play-linux.sh --ultra-fast                                    # 720p, 1 GB VRAM card buffers, 12-thread fan-out
```

Key options: `--rt` (ray-traced indirect lighting, slower / higher VRAM), `--series-s` (default) / `--series-x`, `--build diag`, `--victory [args..]`. Set `PROTON_DIR=/path/to/GE-Proton` if auto-detection does not find Proton.

### Minimal TTY Mode (Freeing Desktop RAM/VRAM)

On 16 GB RAM / 8 GB VRAM Linux desktops, a full desktop environment can consume several GB of RAM and VRAM. Log out of your desktop session, switch to a text console (`Ctrl+Alt+F3`), log in, and run:

```bash
./scripts/play-tty.sh --ultra-fast
```

This launches the game in a bare Xorg (or `cage`) session with ~35 MB RAM and ~40 MB VRAM overhead, closing the temporary session automatically when the game exits.

## Running on Windows

Point [`Play-VIctory.cmd`](Play-VIctory.cmd) at your dump directory:

```powershell
$env:VICTORY_GAME_DIR = 'D:\Games\MyDump'
.\Play-VIctory.cmd pareto-residency
```

The launcher selects the Series S profile with pareto-residency settings and stores its shader cache under `%LOCALAPPDATA%\VIctory\cache-pareto` (override with `VICTORY_CACHE_DIR`). On 16 GB RAM machines, you can also set `$env:VICTORY_LOW_RAM = '1'` to tighten host memory budgets.

For the upstream `VIctory-7900XTX` diagnostic workflow (`scripts\play.ps1`, `victory shaders`, `victory warm --used`), see [docs/README-fxceless.md](docs/README-fxceless.md), [docs/findings.md](docs/findings.md), and [docs/replay.md](docs/replay.md). Every `VICTORY_...` switch is documented in code where it is read.

## Upstream Architecture Highlights

Inherited from CGBJ, `VIctory-7900XTX`, and upstream forks (see [docs/findings.md](docs/findings.md)):

- **Thin command lists & multi-threaded translation** (`VICTORY_THIN`): list calls are recorded cheaply on title threads and translated across worker threads.
- **Async submission & parallel preparation** (`VICTORY_ASYNC_SUBMIT`, `VICTORY_JOIN_PARTS`): refreshes, AVX2 comparisons, descriptor records, and readbacks are spread across threads.
- **Changed-dword GPU readback** (`VICTORY_RELAY`, `VICTORY_LAND`) and **on-GPU buffer fills** (`VICTORY_CARD_STEPS`).
- **Dedicated copy-queue texture uploads** with residency guards and deferred uploads under memory pressure.
- **Two-plane composition & Series S support**, texture readback, and per-pass frame record/replay ([docs/replay.md](docs/replay.md)).

## Credits

This repository builds on the work of many contributors; full git history is preserved:

- **CGBJ / [codec-d/cool_fox](https://github.com/codec-d/cool_fox)**: the `pareto-residency` fork this repository is forked from (Series S two-plane fixes, residency guards, fallback heaps, Wave32 lowering, 32 GB RAM residency budgets, and portable launcher).
- **[avatarmanz/VIctory-7900XTX](https://github.com/avatarmanz/VIctory-7900XTX)**: AMD RDNA 3 performance work, thin/async submission, relay/land readback, and frame replay.
- **[VIctory](https://github.com/Marvisak/VIctory)** by Marvisak and contributors: the loader, runtime services, Direct3D 12 back end, and shader recompiler.
- **[fxceless/victory-fork](https://github.com/fxceless/victory-fork)** and its PR contributors.
- **[DexNom/VIctory](https://github.com/DexNom/VIctory)**: ray tracing fixes, cube gradients, sparse textures.
- **[Belobug/VIctory-Belobug-AMD](https://github.com/Belobug/VIctory-Belobug-AMD)**: ambient light, pipeline workers, and work by romainhedouin.
- **[FQY55kai/ZJOU-VICTORY](https://github.com/FQY55kai/ZJOU-VICTORY)**.
- **[myokex/victory-amd](https://github.com/myokex/victory-amd)**: page-view guards (with Spexivus, joroyt, and tightfall) and Joshua Odom's reads into title memory.
- **Geckomacabre** and **cxy0072019-sketch**: texture read-back.
- **[XCL](https://github.com/ivall/xcl)** (GPL-2.0-only): referenced upstream for behavior; no XCL code is included.

## License

GPL-3.0-or-later, as VIctory. See [LICENSE](LICENSE); the one file not covered is noted in [docs/asset-policy.md](docs/asset-policy.md).
