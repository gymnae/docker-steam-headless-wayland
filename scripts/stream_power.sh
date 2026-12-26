#!/bin/bash
# Power state of the session while nobody is streaming.
#   low  - close running games and drop the display to a tiny mode. Hyprland, Steam and Lutris
#          keep running, so they still download games and updates, but the GPU idles.
#   wake - restore the session's mode before a stream starts.
#   boot - go low after startup unless a stream started in the meantime.
#
# The display is never turned off (DPMS): with the CRTC off, KMS capture finds no monitor,
# and Sunshine probes the display on connect before the app's prep-cmd can wake it.

LOG=/tmp/sunshine_switch.log
CONFIG_FILE="/home/steam/.config/display_config"
LOW_MODE="${STREAM_LOW_POWER_MODE:-640x480@30}"
# Set from wake until low, so boot doesn't drop the display under a stream that is starting
ACTIVE_FILE=/tmp/stream_active
HYPRCTL="runuser -u steam -- env XDG_RUNTIME_DIR=/run/user/1000 hyprctl -i 0"

descendants() {
    local child
    for child in $(pgrep -P "$1"); do
        echo "$child"
        descendants "$child"
    done
}

# Lutris may be downloading or installing, so of its processes only the games are listed. It runs
# games and installers alike under lutris-wrapper, but sets GAME_NAME for games only.
lutris_games() {
    local pid
    for pid in "$@"; do
        tr '\0' ' ' < "/proc/$pid/cmdline" 2>/dev/null | grep -q '/lutris-wrapper ' || continue
        # As steam: root needs CAP_SYS_PTRACE to read another user's environment
        runuser -u steam -- grep -qz '^GAME_NAME=' "/proc/$pid/environ" 2>/dev/null || continue
        echo "$pid"
        descendants "$pid"
    done
}

is_lutris() {
    tr '\0' ' ' < "/proc/$1/cmdline" 2>/dev/null | grep -qE '^[^ ]*python[0-9.]* [^ ]*/lutris( |$)'
}

close_games() {
    local pids="" reaper tree pid lutris
    # Steam starts every game under 'reaper SteamLaunch AppId=...'
    for reaper in $(pgrep -f "reaper SteamLaunch"); do
        tree=$(descendants "$reaper")
        lutris=false
        for pid in $tree; do
            is_lutris "$pid" && lutris=true && break
        done
        if $lutris; then
            pids="$pids $(lutris_games $tree)"
        else
            pids="$pids $reaper $tree"
        fi
    done
    [ -z "${pids//[[:space:]]/}" ] && return

    echo "    -> Closing running games" >> $LOG
    kill -TERM $pids 2>/dev/null
    for _ in $(seq 20); do
        kill -0 $pids 2>/dev/null || return
        sleep 0.5
    done
    kill -KILL $pids 2>/dev/null
}

# Hyprland picks the nearest mode when the dummy plug's EDID doesn't offer this one
set_mode() {
    pgrep -x Hyprland > /dev/null || return 0
    $HYPRCTL eval "hl.monitor({ output = \"\", mode = \"$1\", position = \"auto\", scale = \"1\"$2 })" >> $LOG 2>&1
}

restore_mode() {
    local WIDTH=1920 HEIGHT=1080 REFRESH=60 HDR_ENABLED=false extra=""
    [ -f "$CONFIG_FILE" ] && source "$CONFIG_FILE"
    # Same HDR settings as hyprland.lua
    [ "$HDR_ENABLED" = "true" ] && extra=", bitdepth = 10, cm = \"hdr\", sdrbrightness = 1.2, sdrsaturation = 0.98"
    set_mode "${WIDTH}x${HEIGHT}@${REFRESH}" "$extra"
}

case "$1" in
    low)
        rm -f "$ACTIVE_FILE"
        echo "[$(date)] Entering low-power mode (Steam keeps running)" >> $LOG
        close_games
        set_mode "$LOW_MODE"
        ;;
    wake)
        touch "$ACTIVE_FILE"
        was_low=false
        $HYPRCTL monitors 2>/dev/null | grep -q "^[[:space:]]*${LOW_MODE%@*}@" && was_low=true
        restore_mode
        # Big Picture sometimes stays black after the mode change back; Steam relaunches its
        # browser on its own, which redraws the UI at the restored size
        if $was_low && pgrep -f steamwebhelper > /dev/null; then
            echo "    -> Restarting Steam's browser to redraw Big Picture" >> $LOG
            pkill -f steamwebhelper
        fi
        # Give the CRTC a frame before Sunshine starts capturing
        sleep 1
        ;;
    boot)
        # Sunshine probes the display at startup, so leave it on until that is done.
        sleep 60
        [ -e "$ACTIVE_FILE" ] || "$0" low
        ;;
    *)
        echo "Usage: $0 low|wake|boot" >&2
        exit 1
        ;;
esac
