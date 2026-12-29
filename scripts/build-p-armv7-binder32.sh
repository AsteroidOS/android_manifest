#!/bin/bash
set -euo pipefail

usage() {
    cat <<USAGE
Usage: ${0##*/} [hybris-p-armv7-binder32|hybris-p-armv7-binder64]

Builds hybris-p-armv7-binder32 (32-bit binder) by default.
hybris-p-armv7-binder64 is the variant for kernels with 64-bit binder.

Environment:
  WORK_DIR    Android source tree, reused when already synced (default: \$PWD/android-p)
  OUTPUT_DIR  Where the tarball is written (default: \$PWD/output)
  JOBS        Build jobs (default: number of CPUs)
  SYNC_JOBS   repo sync jobs (default: 4)
USAGE
}

[ $# -le 1 ] || { usage >&2; exit 2; }
target=${1:-hybris-p-armv7-binder32}
case $target in
    hybris-p-armv7-binder32) device=binder32 ;;
    hybris-p-armv7-binder64) device=binder64 ;;
    -h|--help) usage; exit 0 ;;
    *) usage >&2; exit 2 ;;
esac

script_dir=$(dirname "$(realpath "$0")")
repo_dir=$(dirname "$script_dir")
manifest=$repo_dir/manifests/hybris-p-generic.xml
patch_dir=$repo_dir/patches/hybris-p-generic

WORK_DIR=${WORK_DIR:-$PWD/android-p}
OUTPUT_DIR=${OUTPUT_DIR:-$PWD/output}
JOBS=${JOBS:-$(nproc)}
SYNC_JOBS=${SYNC_JOBS:-4}

mkdir -p "$WORK_DIR" "$OUTPUT_DIR"
WORK_DIR=$(realpath "$WORK_DIR")
OUTPUT_DIR=$(realpath "$OUTPUT_DIR")

manifest_repo=$WORK_DIR/.hybris-manifest
sync_stamp=$WORK_DIR/.repo/hybris-synced-manifest.xml
cd "$WORK_DIR"

if cmp -s "$manifest" "$sync_stamp"; then
    echo "Reusing synced tree in $WORK_DIR"
else
    git init -q "$manifest_repo"
    cp "$manifest" "$manifest_repo/default.xml"
    git -C "$manifest_repo" add default.xml
    git -C "$manifest_repo" diff --cached --quiet 2>/dev/null \
        || git -C "$manifest_repo" commit -q -m "Update manifest"
    repo init -u "file://$manifest_repo" -b master --depth=1
    repo sync -c --no-tags --fail-fast -j"$SYNC_JOBS"
    cp "$manifest" "$sync_stamp"
fi

patches=()
apply_patches() {
    local project=$1 patch tree index
    local -a series=("$WORK_DIR/hybris-patches/$project"/*.patch)
    shift
    for patch in "$@"; do
        series+=("$patch_dir/$patch")
        patches+=("$patch_dir/$patch")
    done

    cd "$WORK_DIR/$project"
    index=$(git rev-parse --absolute-git-dir)/hybris-index
    rm -f "$index"
    GIT_INDEX_FILE=$index git read-tree HEAD
    for patch in "${series[@]}"; do
        GIT_INDEX_FILE=$index git apply --cached --whitespace=nowarn "$patch"
    done
    tree=$(GIT_INDEX_FILE=$index git write-tree)
    rm -f "$index"

    if git diff --quiet "$tree" --; then
        echo "$project is already patched"
    else
        git read-tree --reset -u "$tree"
        echo "Applied ${#series[@]} patches to $project"
    fi
}
apply_patches bionic
apply_patches build/make
apply_patches frameworks/av
apply_patches frameworks/native frameworks_native_servicemanager-rc.patch
apply_patches hardware/libhardware
apply_patches system/core \
    system_core_init.patch \
    system_core_logd.patch \
    system_core_logd-rc.patch

cd "$WORK_DIR"
unset OUT_DIR_COMMON_BASE
export OUT_DIR=out/$device
rm -rf "$OUT_DIR/target/product/$device/root" "$OUT_DIR/target/product/$device/system"

export PLATFORM_VERSION=9.0
export SOONG_ALLOW_MISSING_DEPENDENCIES=true
export SKIP_ABI_CHECKS=true
export LC_ALL=C

(
    set +eu
    # shellcheck source=/dev/null
    . build/envsetup.sh
    lunch "aosp_armv7_$device-user" \
        && mma -j"$JOBS" \
            servicemanager logcat updater init adbd linker libc \
            libEGL libGLESv1_CM libGLESv2 e2fsdroid libselinux_stubs \
            libsurfaceflinger libhwc2_compat_layer bootctl logd libminisf \
            init-scripts
)

TARGET=$target ANDROID_VERSION=9.0 \
    PRODUCT_DIR=$OUT_DIR/target/product/$device \
    SYSTEM_DIRS="bin etc lib" ABSENT_PROJECT=external/libnfc-nxp \
    ANDROID_ROOT=$WORK_DIR OUTPUT_DIR=$OUTPUT_DIR \
    "$script_dir/package.sh" "${patches[@]}"
