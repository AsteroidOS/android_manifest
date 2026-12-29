#!/bin/bash
set -euo pipefail

usage() {
    cat <<EOF
Usage: ${0##*/}

Environment:
  WORK_DIR    Android source tree, reused when already synced (default: \$PWD/android-o)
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
manifest=$repo_dir/manifests/hybris-o-msm8909.xml

WORK_DIR=${WORK_DIR:-$PWD/android-o}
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

kernel_out=out/kernel-headers
make -s -C kernel/msm O="$WORK_DIR/$kernel_out" ARCH=arm headers_install

export TARGET_BOARD_PLATFORM=msm8909
export QCOM_BOARD_PLATFORMS=msm8909
export TARGET_USES_C2D_COMPOSITION=true
export TARGET_USES_QCOM_BSP=true
export BOARD_DISPLAY_HAL=hardware/qcom/display/msm8909
export BOARD_OPENSOURCE_DIR=vendor/qcom/opensource
export BOARD_QCOM_OPENSOURCE_DIR=vendor/qcom/opensource/display-frameworks
export BOARD_KERNEL_HEADER_DIR=$kernel_out/usr/include
export PLATFORM_VERSION=8.0.0
export SOONG_ALLOW_MISSING_DEPENDENCIES=true
export LC_ALL=C

(
    set +eu
    # shellcheck source=/dev/null
    . build/envsetup.sh
    mmma -j"$JOBS" \
        hardware/qcom/display/msm8909/ \
        frameworks/native/cmds/servicemanager/ \
        system/core/logd/ \
        system/core/init/ \
        external/selinux_stubs/ \
        && mma -j"$JOBS" libminisf
)

TARGET=hybris-o-msm8909 ANDROID_VERSION=8.0.0 \
    SYSTEM_DIRS="bin etc lib usr vendor" ROOT_FILES="init sbin" \
    ABSENT_PROJECT=external/libnfc-nxp \
    ANDROID_ROOT=$WORK_DIR OUTPUT_DIR=$OUTPUT_DIR \
    "$script_dir/package.sh"
