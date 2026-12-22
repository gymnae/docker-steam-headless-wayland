#!/bin/bash
# Downloads the dlssg_for_sm86 mod for the GE-Proton-dlssg compatibility tool (see dlssg-launch).
#   DLSSG_SM86=1                  enable (default: off)
#   DLSSG_SM86_VERSION=latest     or a release tag, e.g. 0.4.3-bugfix2
# The download runs in the background and never stops the container from starting.

[ "${DLSSG_SM86:-0}" = "1" ] || exit 0

DATA=/home/steam/.local/share/dlssg-sm86
INI=/home/steam/.config/dlssg_sm86.ini
REPO=sdli1995/dlssg_for_sm86
VERSION=${DLSSG_SM86_VERSION:-latest}

log() { echo "--- [DLSS-G] $*"; }

if [ ! -d /usr/share/steam/compatibilitytools.d/GE-Proton-dlssg ]; then
    log "WARNING: this image has no GE-Proton-dlssg (its build failed); the mod cannot be used"
fi

mkdir -p "$DATA" /home/steam/.config
# Leftovers of a download interrupted by a container stop
find "$DATA" -mindepth 1 -maxdepth 1 -name '.download.*' -exec rm -rf {} +

# GPU architecture for dlssg-launch: compute capability 8.6 on RTX 30, 7.5 on RTX 20
CC=$(nvidia-smi --query-gpu=compute_cap --format=csv,noheader 2>/dev/null | head -n1 | tr -d ' ')
if [[ "$CC" =~ ^[0-9]+\.[0-9]$ ]]; then
    printf 'DLSSG_CC=%s\nDLSSG_SM=%s\n' "$CC" "${CC/./}" > "$DATA/gpu.env"
    log "GPU compute capability $CC"
else
    log "WARNING: could not read the GPU's compute capability, assuming RTX 30 (8.6)"
    rm -f "$DATA/gpu.env"
fi
chown -R steam:steam "$DATA"

download() {
    local api release tag url digest dir tmp
    if [ "$VERSION" = latest ]; then
        api="https://api.github.com/repos/$REPO/releases/latest"
    else
        api="https://api.github.com/repos/$REPO/releases/tags/$VERSION"
    fi
    if ! release=$(curl -fsSL -m 30 "$api"); then
        log "WARNING: could not look up release '$VERSION'; keeping what is installed"
        return 1
    fi
    # tag, zip URL and the sha256 digest GitHub records for the asset
    read -r tag url digest < <(python3 -I -c '
import json, sys
r = json.load(sys.stdin)
zips = [a for a in r.get("assets", []) if a["name"].endswith(".zip")]
if zips:
    print(r["tag_name"], zips[0]["browser_download_url"], (zips[0].get("digest") or "-").removeprefix("sha256:"))
' <<< "$release")
    if [ -z "$url" ] || [[ "$tag" == */* ]] || [[ "$tag" == .* ]]; then
        log "WARNING: release '$VERSION' has no usable zip"
        return 1
    fi

    dir="$DATA/$tag"
    if [ ! -f "$dir/.complete" ]; then
        log "downloading dlssg_for_sm86 $tag"
        tmp=$(mktemp -d "$DATA/.download.XXXXXX")
        if ! curl -fsSL -m 900 -o "$tmp/release.zip" "$url"; then
            log "WARNING: download failed"
            rm -rf "$tmp"
            return 1
        fi
        if [ "$digest" != "-" ] && [ "$(sha256sum "$tmp/release.zip" | cut -d' ' -f1)" != "$digest" ]; then
            log "WARNING: checksum mismatch, discarding the download"
            rm -rf "$tmp"
            return 1
        fi
        mkdir -p "$tmp/extract"
        if ! bsdtar -xf "$tmp/release.zip" -C "$tmp/extract" || [ ! -f "$tmp/extract/dlssg_sm86.ini" ]; then
            log "WARNING: unexpected release contents"
            rm -rf "$tmp"
            return 1
        fi
        rm -rf "$dir"
        mv "$tmp/extract" "$dir"
        rm -rf "$tmp"
        touch "$dir/.complete"
    fi
    ln -sfn "$tag" "$DATA/current"

    # Shared settings for all games. The release defaults to 4X; 2X suits RTX 30 cards better.
    if [ ! -f "$INI" ]; then
        sed 's/^MaxGeneratedFrames=.*/MaxGeneratedFrames=1/' "$dir/dlssg_sm86.ini" > "$INI"
        chown steam:steam "$INI"
        log "created $INI (2X frame generation)"
    fi
    # Keep the current and the previous version only. -type d skips the 'current' symlink.
    find "$DATA" -mindepth 1 -maxdepth 1 -type d ! -name "$tag" ! -name '.*' -printf '%T@ %p\n' \
        | sort -rn | tail -n +2 | cut -d' ' -f2- | xargs -r -d '\n' rm -rf
    chown -R steam:steam "$DATA"
    log "dlssg_for_sm86 $tag ready for games using GE-Proton-dlssg"
}

download &
exit 0
