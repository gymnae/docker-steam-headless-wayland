#!/bin/bash
# Creates the GE-Proton-dlssg compatibility tool: a copy of GE-Proton with dlssg-open's nvcuda.dll
# and nvapi64.dll, started through dlssg-launch (see that file).
#   make-proton-variant.sh <GE-Proton dir> <dir with nvcuda.dll, nvapi64.dll> <dlssg-launch>
#
# Must run in the same RUN step that unpacks GE-Proton: the copy is made of hard links, which cost
# no space only within one image layer. Linked into a later layer, every file would be stored twice.
# Wine finds its own files through the real path of its binaries, so symlinks would not work here.
#
# The tool gets a fixed name, so the choice made per game in Steam survives GE-Proton updates.
# Never fails the image build: without the DLLs, or if GE-Proton moved them, no tool is created.

SRC=${1%/}
DLLS=$2
LAUNCHER=$3
NAME=GE-Proton-dlssg
DST="$(dirname "$SRC")/$NAME"

log() { echo "[GE-Proton-dlssg] $*"; }

if [ ! -f "$DLLS/nvcuda.dll" ] || [ ! -f "$DLLS/nvapi64.dll" ]; then
    log "dlssg-open was not built, skipping"
    exit 0
fi

# Where Proton loads them from: the builtin nvcuda.dll (Proton sets nvcuda=b when NVAPI is on)
# and the nvapi64.dll it copies into the prefix on every launch
NVCUDA=files/lib/wine/x86_64-windows/nvcuda.dll
NVAPI=files/lib/wine/nvapi/x86_64-windows/nvapi64.dll
for f in "$NVCUDA" "$NVAPI" toolmanifest.vdf compatibilitytool.vdf; do
    if [ ! -f "$SRC/$f" ]; then
        log "$SRC/$f not found (did GE-Proton change its layout?), skipping"
        exit 0
    fi
done
if ! grep -q '"/proton %verb%"' "$SRC/toolmanifest.vdf"; then
    log "unexpected toolmanifest.vdf, skipping"
    exit 0
fi

rm -rf "$DST"
cp -al "$SRC" "$DST" || { log "copy failed, skipping"; rm -rf "$DST"; exit 0; }

# Replace files instead of writing into them: they are hard links shared with GE-Proton
replace() { rm -f "$DST/$1" && cp "$2" "$DST/$1"; }
replace "$NVCUDA" "$DLLS/nvcuda.dll"
replace "$NVAPI" "$DLLS/nvapi64.dll"
install -m 0755 "$LAUNCHER" "$DST/dlssg-launch"
cp "$DLLS/BUILD_INFO" "$DST/dlssg-build-info" 2>/dev/null

GE_VERSION=$(cat "$SRC/version" 2>/dev/null | awk '{print $2}')
sed 's|"/proton %verb%"|"/dlssg-launch %verb%"|' "$SRC/toolmanifest.vdf" > "$DST/toolmanifest.vdf.new"
sed -e "s|\"$(basename "$SRC")\" // Internal name|\"$NAME\" // Internal name|" \
    -e "s|\"display_name\" \".*\"|\"display_name\" \"${GE_VERSION:-GE-Proton} + DLSS-G (RTX 20/30)\"|" \
    "$SRC/compatibilitytool.vdf" > "$DST/compatibilitytool.vdf.new"
rm -f "$DST/toolmanifest.vdf" "$DST/compatibilitytool.vdf"
mv "$DST/toolmanifest.vdf.new" "$DST/toolmanifest.vdf"
mv "$DST/compatibilitytool.vdf.new" "$DST/compatibilitytool.vdf"

if ! grep -q "\"$NAME\"" "$DST/compatibilitytool.vdf"; then
    log "could not rename the tool, removing it"
    rm -rf "$DST"
    exit 0
fi
log "created $DST from $(basename "$SRC")"
cat "$DST/dlssg-build-info" 2>/dev/null
