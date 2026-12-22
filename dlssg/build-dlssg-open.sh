#!/bin/bash
# Builds dlssg-open's nvcuda.dll and its patched dxvk-nvapi (nvapi64.dll) into $1 (default /out).
# Runs in the Dockerfile's build stage. It never fails the image build: when a part cannot be built,
# the output stays empty and the image is built without the GE-Proton-dlssg compatibility tool.
#
# dxvk-nvapi: the patch is merged onto current master first, so fixes upstream are picked up.
# If that does not apply or build, it falls back to the commit the patch was written against.

OUT=${1:-/out}
WORK=/tmp/dlssg-build
DLSSG_OPEN_REPO=https://github.com/dniminenn/dlssg-open.git
NVAPI_REPO=https://github.com/jp7677/dxvk-nvapi.git
MINGW_CC=x86_64-w64-mingw32-gcc

log() { echo "[dlssg-open build] $*"; }

mkdir -p "$OUT" "$WORK"
cd "$WORK" || exit 0

if ! git clone -q --depth 1 "$DLSSG_OPEN_REPO" dlssg-open; then
    log "could not clone dlssg-open, skipping"
    exit 0
fi
DLSSG_OPEN_COMMIT=$(git -C dlssg-open rev-parse --short HEAD)
PATCH="$WORK/dlssg-open/patches/dxvk-nvapi-ampere-dlssg.patch"
BASE_COMMIT=$(cat dlssg-open/patches/dxvk-nvapi-base-commit)

# The Makefile's 'CC ?=' loses to make's builtin 'cc', so pass CC explicitly
if ! make -C dlssg-open/nvcuda-lite CC="$MINGW_CC"; then
    log "nvcuda-lite failed to build, skipping"
    exit 0
fi

# A full clone: a three-way merge needs the blobs a partial clone would lack
if ! git clone -q "$NVAPI_REPO" dxvk-nvapi; then
    log "could not clone dxvk-nvapi, skipping"
    exit 0
fi

# A three-way merge can conflict where upstream and the patch both added #include lines at the same
# spot. Keep both sides there. Any conflict that holds other code is left alone and fails the merge.
resolve_include_conflicts() {
    local files
    files=$(git diff --name-only --diff-filter=U)
    [ -n "$files" ] || return 1
    python3 -I - $files <<'PY' || return 1
import re, sys
for path in sys.argv[1:]:
    text = open(path).read()
    hunk = re.compile(r"^<<<<<<< [^\n]*\n(.*?)^=======\n(.*?)^>>>>>>> [^\n]*\n", re.S | re.M)
    def merge(m):
        lines = m.group(1).splitlines(True) + m.group(2).splitlines(True)
        if not all(l.strip() == "" or l.lstrip().startswith("#include") for l in lines):
            raise SystemExit(f"{path}: conflict holds more than #include lines")
        out = []
        for l in lines:
            if l not in out:
                out.append(l)
        return "".join(out)
    text = hunk.sub(merge, text)
    if "<<<<<<<" in text or ">>>>>>>" in text:
        raise SystemExit(f"{path}: unresolved conflict")
    open(path, "w").write(text)
    print(f"resolved #include conflict in {path}")
PY
    git add $files
}

# build_nvapi <ref> <git apply options>: checks out <ref>, applies the patch and builds nvapi64.dll.
# Every step checks its result itself: 'set -e' is ignored in a function called as an 'if' condition.
build_nvapi() {
    cd "$WORK/dxvk-nvapi" || return 1
    git reset -q --hard && git clean -qfdx || return 1
    git checkout -q "$1" || return 1
    git submodule -q update --init --recursive || return 1
    if ! git apply $2 "$PATCH"; then
        [ "$2" = --3way ] && resolve_include_conflicts || return 1
    fi
    # Make sure the patch really is in the source: its environment variable must be read somewhere
    grep -rq DXVK_NVAPI_CUBIN_RETARGET_SM src || { log "patch missing from the source after applying"; return 1; }
    # The cross file was renamed from build-win64.txt to build-mingw-win64.txt
    local cross=build-mingw-win64.txt
    [ -f "$cross" ] || cross=build-win64.txt
    meson setup --cross-file "$cross" --buildtype release -Denable_tests=false build.w64 > /dev/null || return 1
    ninja -C build.w64 || return 1
    # -Dstrip only applies on 'meson install', so strip here (15 MB -> about 2 MB)
    x86_64-w64-mingw32-strip -o "$WORK/nvapi64.dll" build.w64/src/nvapi64.dll || return 1
}

NVAPI_REF=""
if build_nvapi origin/master --3way; then
    NVAPI_REF="master $(git -C "$WORK/dxvk-nvapi" rev-parse --short HEAD) (patch merged)"
else
    log "patch did not apply or build on dxvk-nvapi master, falling back to ${BASE_COMMIT:0:8}"
    if build_nvapi "$BASE_COMMIT" ""; then
        NVAPI_REF="${BASE_COMMIT:0:8} (dlssg-open's base commit)"
    fi
fi

if [ -z "$NVAPI_REF" ]; then
    log "dxvk-nvapi failed to build, skipping"
    exit 0
fi

cd "$WORK" && cp dlssg-open/nvcuda-lite/nvcuda.dll "$WORK/nvapi64.dll" "$OUT/" || exit 0
cat > "$OUT/BUILD_INFO" <<EOF
dlssg-open: $DLSSG_OPEN_COMMIT
dxvk-nvapi: $NVAPI_REF
built: $(date -u +%Y-%m-%dT%H:%MZ)
EOF
log "built:"
cat "$OUT/BUILD_INFO"
