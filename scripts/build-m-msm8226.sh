#!/bin/bash
set -euo pipefail

usage() {
    cat <<EOF
Usage: ${0##*/}

Environment:
  WORK_DIR    Android source tree, reused when already synced (default: \$PWD/android-m)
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
manifest=$repo_dir/manifests/hybris-m-msm8226.xml

WORK_DIR=${WORK_DIR:-$PWD/android-m}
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

cd "$WORK_DIR"
unset OUT_DIR OUT_DIR_COMMON_BASE
rm -rf out/target/product/generic/root out/target/product/generic/system

export TARGET_USES_C2D_COMPOSITION=true
export TARGET_USES_QCOM_BSP=true
export ANDROID_BUILDSPEC=$repo_dir/buildspecs/m-msm8226.mk
export TARGET_BOARD_PLATFORM=msm8226
export QCOM_BOARD_PLATFORMS=msm8226
export PLATFORM_VERSION=6.0.1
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

TARGET=hybris-m-msm8226 ANDROID_ROOT=$WORK_DIR OUTPUT_DIR=$OUTPUT_DIR \
    ANDROID_CONFIG_DEFINES=QCOM_BSP \
    "$script_dir/package.sh"
