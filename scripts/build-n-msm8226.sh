#!/bin/bash
set -euo pipefail

usage() {
    cat <<EOF
Usage: ${0##*/}

Environment:
  WORK_DIR    Android source tree, reused when already synced (default: \$PWD/android-n)
  OUTPUT_DIR  Where the tarball is written (default: \$PWD/output)
  JOBS        Build jobs (default: number of CPUs)
  SYNC_JOBS   repo sync jobs (default: 4)
EOF
}

case ${1-} in
    '') ;;
    -h|--help) usage; exit 0 ;;
    *) usage >&2; exit 2 ;;
esac

script_dir=$(dirname "$(realpath "$0")")
repo_dir=$(dirname "$script_dir")
manifest=$repo_dir/manifests/hybris-n-msm8226.xml
common_dir=$repo_dir/patches/hybris-n-msm8909
patch_dir=$repo_dir/patches/hybris-n-msm8226

WORK_DIR=${WORK_DIR:-$PWD/android-n}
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
    shift
    local -a series=("$@")

    cd "$WORK_DIR/$project"
    index=$(git rev-parse --absolute-git-dir)/hybris-index
    rm -f "$index"
    GIT_INDEX_FILE=$index git read-tree HEAD
    for patch in "${series[@]}"; do
        GIT_INDEX_FILE=$index git apply --cached --whitespace=nowarn "$patch"
        patches+=("$patch")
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
apply_patches bionic "$common_dir"/bionic/*.patch
apply_patches frameworks/native "$common_dir"/frameworks/native/*.patch
apply_patches hardware/libhardware "$common_dir"/hardware/libhardware/*.patch \
    "$patch_dir"/hardware/libhardware/*.patch
apply_patches hardware/qcom/display "$patch_dir"/hardware/qcom/display/*.patch
apply_patches system/core "$common_dir"/system/core/*.patch

cd "$WORK_DIR"
unset OUT_DIR OUT_DIR_COMMON_BASE
rm -rf out/target/product/generic/root out/target/product/generic/system

export TARGET_USES_C2D_COMPOSITION=true
export TARGET_USES_QCOM_BSP=true
export TARGET_BOARD_PLATFORM=msm8226
export QCOM_BOARD_PLATFORMS=msm8226
export PLATFORM_VERSION=7.1.1
export LC_ALL=C

(
    set +eu
    # shellcheck source=/dev/null
    . build/envsetup.sh
    mmma -j"$JOBS" \
        hardware/qcom/display/msm8226/ \
        frameworks/native/cmds/servicemanager/ \
        system/core/logd/ \
        system/core/init/
)

TARGET=hybris-n-msm8226 ANDROID_VERSION=7.1.1 \
    SYSTEM_DIRS="bin etc lib usr" ROOT_FILES="init sbin" \
    ANDROID_ROOT=$WORK_DIR OUTPUT_DIR=$OUTPUT_DIR \
    ANDROID_CONFIG_DEFINES=QCOM_BSP \
    "$script_dir/package.sh" "${patches[@]}"
