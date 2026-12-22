#!/bin/bash
# Builds NVIDIA Smooth Motion for RTX 30 from this image's NVIDIA driver, with the patcher from
# Arny8/SmoothMotion_sm86_linux (cloned into /opt/smooth-motion-sm86 at image build).
#   SMOOTH_MOTION_SM86=1   enable (default: off)
# The patched NVIDIA library is written to the steam user's home, never into the image. It is
# rebuilt at every start, so a newer driver from an image update gets patched too.
# A game uses it with the launch options `smooth-motion %command%`. Never stops the container.

SRC=/opt/smooth-motion-sm86
DEST=/home/steam/.local/share/nvpresent-sm86
LAYERS=/home/steam/.local/share/vulkan/implicit_layer.d

log() { echo "--- [Smooth Motion] $*"; }

remove() {
    rm -f "$LAYERS/nvpresent_sm86.json" "$LAYERS/nvpresent_sm86_toggle.json" /home/steam/.local/bin/smtoggle
    rm -rf "$DEST"
}

if [ "${SMOOTH_MOTION_SM86:-0}" != "1" ]; then
    if [ -e "$LAYERS/nvpresent_sm86.json" ]; then
        remove
        log "SMOOTH_MOTION_SM86 is off: removed the patched layer"
    fi
    exit 0
fi

# The patch relabels RTX 40 kernels for RTX 30 (compute capability 8.6). RTX 40/50 have Smooth
# Motion from NVIDIA, which `smooth-motion` turns on without a patched layer.
CC=$(nvidia-smi --query-gpu=compute_cap --format=csv,noheader 2>/dev/null | head -n1 | tr -d ' ')
case "$CC" in
    8.6) ;;
    8.9|9.*|1[0-9].*)
        remove
        log "GPU compute capability $CC has Smooth Motion from NVIDIA, no patch needed"
        exit 0 ;;
    [0-9].[0-9])
        remove
        log "WARNING: GPU compute capability $CC is not supported, only RTX 30 (8.6) is"
        exit 0 ;;
    *) log "WARNING: could not read the GPU's compute capability, assuming RTX 30 (8.6)" ;;
esac

if [ ! -f "$SRC/install.sh" ]; then
    log "WARNING: this image has no Smooth Motion patcher (its download failed at build time)"
    exit 0
fi
LIB=$(ls /usr/lib/libnvidia-present.so.*.* 2>/dev/null | sort -V | tail -n1)
if [ -z "$LIB" ]; then
    log "WARNING: the NVIDIA driver in this image has no libnvidia-present.so"
    exit 0
fi

if out=$(runuser -u steam -- env HOME=/home/steam bash "$SRC/install.sh" "$LIB" 2>&1); then
    log "patched driver ${LIB##*.so.} ($(cat "$SRC/COMMIT" 2>/dev/null || echo 'unknown version')):" \
        "use the launch options 'smooth-motion %command%'"
else
    remove
    log "WARNING: patching driver ${LIB##*.so.} failed, Smooth Motion is unavailable:"
    printf '%s\n' "$out" | sed 's/^/    /'
fi
exit 0
