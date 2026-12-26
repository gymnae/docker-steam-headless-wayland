#!/bin/bash
# Prepares Lutris: installs GOG and other Lutris games, and Flatpak apps, on a mounted volume.
#   GAMES_DIR=/path   folder inside the container (default: unset, games go to /home/steam/Games)
# Lutris games go to $GAMES_DIR/lutris, Flatpak apps and runtimes to $GAMES_DIR/flatpak.
# Settings, logins and Flatpak saves (~/.var/app) stay in the steam user's home. Never stops the container.

STEAM_HOME=/home/steam
FLATPAK_LINK="$STEAM_HOME/.local/share/flatpak"
FLATHUB_URL=https://dl.flathub.org/repo/flathub.flatpakrepo

log() { echo "--- [Lutris] $*"; }
as_steam() { runuser -u steam -- env HOME="$STEAM_HOME" XDG_RUNTIME_DIR=/run/user/1000 "$@"; }

# Lutris can only install Flatpaks to the default user location, so that location becomes a link.
# Also without GAMES_DIR: a real folder there would block the link once GAMES_DIR is set.
link_flatpak() {
    local target="$1/flatpak" old
    old=$(readlink "$FLATPAK_LINK")
    if [ -n "$old" ] && [ "$old" != "$target" ] && [ -n "$(ls -A "$old/app" 2>/dev/null)" ]; then
        log "WARNING: Flatpak apps installed in $old are not used any more;" \
            "to keep them, move that folder to $target while the container is stopped"
    fi
    if [ -e "$FLATPAK_LINK" ] && [ ! -L "$FLATPAK_LINK" ]; then
        # rmdir only removes an empty folder; anything in it is left alone
        if ! rmdir "$FLATPAK_LINK" 2>/dev/null; then
            log "WARNING: $FLATPAK_LINK already holds Flatpaks, so they stay there." \
                "To use $target, move that folder there and restart the container"
            return
        fi
    fi
    if as_steam mkdir -p "$target" "${FLATPAK_LINK%/*}" && as_steam ln -sfn "$target" "$FLATPAK_LINK"; then
        log "Flatpak apps are stored in $target"
    else
        log "WARNING: could not store Flatpak apps in $target"
    fi
}

# Sets Lutris' default installation folder, unless one is already set
set_game_path() {
    as_steam mkdir -p "$GAMES_DIR/lutris" || { log "WARNING: could not create $GAMES_DIR/lutris"; return; }
    as_steam python3 - "$GAMES_DIR/lutris" <<'PY' || log "WARNING: could not set Lutris' installation folder"
import os
import sys

import yaml

path = sys.argv[1]
# Same choice as lutris/settings.py: ~/.config/lutris only if it already exists
config_dir = os.path.expanduser("~/.config/lutris")
if not os.path.isdir(config_dir):
    config_dir = os.path.expanduser("~/.local/share/lutris")
config_file = os.path.join(config_dir, "system.yml")

config = {}
if os.path.exists(config_file):
    with open(config_file, encoding="utf-8") as f:
        config = yaml.safe_load(f) or {}
system = config.get("system") or {}
if system.get("game_path"):
    print(f"--- [Lutris] Installation folder: {system['game_path']} (set in Lutris)")
    sys.exit()

system["game_path"] = path
config["system"] = system
os.makedirs(config_dir, exist_ok=True)
with open(config_file + ".tmp", "w", encoding="utf-8") as f:
    yaml.safe_dump(config, f, default_flow_style=False)
os.replace(config_file + ".tmp", config_file)
print(f"--- [Lutris] Installation folder: {path}")
PY
}

GAMES_DIR="${GAMES_DIR%/}"
if [ -z "$GAMES_DIR" ]; then
    log "GAMES_DIR is not set, games are installed in $STEAM_HOME/Games"
    link_flatpak "$STEAM_HOME/Games"
elif [ ! -d "$GAMES_DIR" ]; then
    # Not created here: without the mount, games would land inside the container and be lost with it
    log "WARNING: GAMES_DIR=$GAMES_DIR does not exist in the container, is the volume mounted?"
elif ! as_steam test -w "$GAMES_DIR"; then
    log "WARNING: the steam user (uid $(id -u steam)) cannot write to GAMES_DIR=$GAMES_DIR"
else
    case "$(stat -f -c %T "$GAMES_DIR")" in
        fuseblk|ntfs*|msdos|exfat|smb*|cifs)
            log "WARNING: $GAMES_DIR is not on a Linux filesystem; Flatpak and Wine games are unreliable there" ;;
    esac
    set_game_path
    link_flatpak "$GAMES_DIR"
fi

# Lutris' Flathub source needs this remote. In the background, so a slow network doesn't delay the boot.
# Skipped while the Flatpak folder is unavailable, as flatpak would create a real one in its place.
if command -v flatpak > /dev/null && [ -d "$FLATPAK_LINK" ]; then
    (
        as_steam timeout 60 flatpak remote-add --user --if-not-exists flathub "$FLATHUB_URL" > /dev/null 2>&1 \
            || log "WARNING: could not add Flathub (offline?), retrying at the next container start"
    ) &
fi
exit 0
