# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this is

A single Docker image (CachyOS base) that runs Steam Big Picture in a Hyprland session on a real GPU output (display or EDID dummy plug; virtual outputs don't work) and streams it with Sunshine. Its main target is a privileged LXC on Proxmox with the GPU devices passed in directly, without the NVIDIA container toolkit. The code is all shell, plus one Lua Hyprland config and one Python script.

## Commands

There is no test suite or linter config. Syntax checks:

```bash
bash -n entrypoint.sh && for f in scripts/*.sh; do bash -n "$f" || echo "FAILED: $f"; done
python3 -m py_compile scripts/idle_watch.py
```

`bash -n` doesn't check the scripts that `init_sunshine.sh` generates from quoted heredocs (`switch_display.sh`, `stop_stream.sh`).

Build and run (needs a GPU and a display/dongle, so real behaviour can only be checked on the streaming host):

```bash
cp docker-compose.yml.repo docker-compose.yml   # gitignored; adapt devices and volumes
docker compose up -d --build
docker compose logs -f                          # supervisor, init scripts, Steam loop/guard, watchdog
docker compose exec steam-headless-wayland cat /tmp/sunshine_switch.log   # mode switches, low-power, game closing
docker compose exec steam-headless-wayland runuser -u steam -- env XDG_RUNTIME_DIR=/run/user/1000 hyprctl -i 0 monitors
docker compose exec steam-headless-wayland touch /tmp/trigger_restart      # restart the session, not the container
```

Scripts are copied into the image at `/usr/local/bin/scripts/`, so edits need a rebuild (or `docker cp` for a quick try).

Pushing to `hyprland` (the main branch) builds and publishes `gymnae/steam-headless:latest` to Docker Hub. So does a weekly schedule, which picks up new upstream packages (sunshine-git, Hyprland, Proton-GE are all unpinned): breakage can come from upstream without a change here.

## Architecture

**Boot (`entrypoint.sh`, root).** Runs the `init_*` scripts once, in order: system (dbus, udevd, limits), audio (PipeWire and the `sunshine-stereo` null sink), proton, dlssg, smooth_motion (both opt-in, see below), lutris, sunshine, filebrowser. It then starts `watchdog.sh` in the background and enters the supervisor loop. Init runs under `set -e`, so a failing init script aborts the container.

**Supervisor loop.** Each iteration tears down the old session, re-triggers udev and re-applies device permissions, starts seatd, launches `steam-session.sh` as `steam`, waits for the Wayland socket, then starts Sunshine as root (KMS capture) and filebrowser. The loop restarts when the session process dies or `/tmp/trigger_restart` appears. PipeWire, dbus and the watchdog live outside this loop and survive session restarts.

**Session (`steam-session.sh`).** Reads `~/.config/display_config`, pins Hyprland to the NVIDIA card if there is one, and passes the mode to `hyprland.lua` through `SHW_*` variables. The Lua file is copied over the user's copy at every session start. Hyprland starts two scripts:
- `steam_loop.sh` runs Steam in a loop and clears leftovers whenever it exits.
- `steam_guard.sh` kills Steam when it has no window left (closing the window only hides it, as there is no tray), so the loop restarts it.

Both outlive Hyprland, so the supervisor kills them on teardown and each kills older copies of itself on start.

**Stream lifecycle.** `init_sunshine.sh` defines one Sunshine app:
- `prep-cmd do` = `switch_display.sh`: wakes the display, writes the client's resolution/refresh/HDR to `display_config`, and switches the mode live with `hyprctl eval "hl.monitor(...)"`. It falls back to `/tmp/trigger_restart` only for HDR toggles, a dead Hyprland or a failed live switch, because a session restart also kills Sunshine and drops the connecting client.
- `cmd` = `idle_watch.py`: exits after `STREAM_IDLE_MINUTES` without input, which ends the stream.
- `undo` = `stop_stream.sh` → `stream_power.sh low`: closes games and drops to a tiny mode, while Steam and Lutris keep running to download. Of Lutris' processes only `lutris-wrapper` trees with `GAME_NAME` in their environment are closed; Lutris runs installers under the same wrapper, without that variable.

`/tmp/stream_active` exists between `wake` and `low`, so the delayed `stream_power.sh boot` doesn't drop the display under a live stream.

**DLSS-G on RTX 20/30 (`dlssg/`).** The Dockerfile's `dlssg-build` stage runs `build-dlssg-open.sh`: it builds dlssg-open's `nvcuda.dll` and its dxvk-nvapi patch, merged onto dxvk-nvapi master with a fallback to the patch's base commit. The GE-Proton step runs `make-proton-variant.sh`, which makes `GE-Proton-dlssg`: a hard-linked copy with the two DLLs swapped, whose `toolmanifest.vdf` starts `dlssg-launch` before `proton`. The copy has to be made in the same `RUN` as the GE-Proton download, or every hard-linked file is stored twice. `dlssg-launch` runs inside Steam's runtime container: it links the mod that `init_dlssg.sh` downloaded into the game folder and sets the environment. Every step skips itself on failure instead of failing the image build or the container.

**Smooth Motion on RTX 30 (`smooth-motion/`, `init_smooth_motion.sh`).** The image clones Arny8/SmoothMotion_sm86_linux into `/opt/smooth-motion-sm86`; with `SMOOTH_MOTION_SM86=1`, every container start runs its `install.sh` as `steam` against the image's `libnvidia-present.so`, which writes the patched library and Vulkan layer manifests into the steam user's home. Patched NVIDIA binaries must never go into the image. The per-game wrapper `/usr/local/bin/smooth-motion` sets the layer's environment.

**Lutris (`init_lutris.sh`).** With `GAMES_DIR` set, writes `$GAMES_DIR/lutris` as Lutris' default folder (only if none is set) and links `~/.local/share/flatpak` to `$GAMES_DIR/flatpak`, because Lutris only installs Flatpaks to the default user location. Without it the link points to `~/Games/flatpak`: a real folder there would block a later `GAMES_DIR`.

**Client microphone (`CLIENT_MIC=1`).** Independent of Sunshine: `init_audio.sh` loads PipeWire's `rtp-source` as the default input `client-mic`, and `client/moonlight-mic` (runs on the client, not in the image) sends the client's mic to it while Moonlight runs. Format, rate and channels must match on both sides. It has to stay an `Audio/Source`: the watchdog would move a playback stream to the Sunshine sink.

**Watchdog (every 5 s).** Fixes permissions on hotplugged input devices, mirrors hidraw nodes into the container's `/dev`, and keeps the default sink and all audio streams on a Sunshine sink.

## Constraints that are easy to break

- `sunshine.conf` and `apps.json` are rewritten on every container start, and the supervisor replaces `csrf_allowed_origins` on every session start. Settings changed in the Sunshine Web UI don't persist; change them in `init_sunshine.sh`.
- HDR monitor settings are duplicated in `hyprland.lua` and `stream_power.sh` (`restore_mode`); NVIDIA card selection is duplicated in `steam-session.sh` and `check_drm_master.sh`. Keep them in sync.
- Don't turn the display off (DPMS) to save power: Sunshine probes it on connect, before `prep-cmd` can wake it.
- Keep `exit-timeout: 0` in `apps.json`; a graceful wait runs the undo command twice and breaks later launches.
- Don't `chmod` device nodes unconditionally in the watchdog: Proton watches `/dev`, and games then re-enumerate all controllers each time.
- `pkill -f`/`pgrep -f` match full command lines. The Steam loop and guard must stay separate script files, as an inline `bash -c` would match its own pattern.
- Keep `DisableSandboxNetwork` in the image's `pacman.conf`. Without it pacman skips its hooks in a Docker build, the GTK caches are missing and Lutris crashes at startup; the Dockerfile checks for two of them.
- `su - steam` resets the environment, so pass `XDG_RUNTIME_DIR` and others explicitly.
- Another DRM master on the card (e.g. kmscon in the LXC or on the host) causes a black screen or a Hyprland abort in `initFB`; `check_drm_master.sh` logs a warning for this.
- `WIDTH`, `HEIGHT`, `REFRESH`, `KEYBOARD_LAYOUT`, `PUID` and `PGID` in `docker-compose.yml.repo` currently have no effect: the mode comes from `display_config` (default 1920x1080@60) and the keyboard layouts are hardcoded in `hyprland.lua`.
- The README still says a resolution change restarts Hyprland; since the live switch, normally only HDR toggles do.
