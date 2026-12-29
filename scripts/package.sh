#!/bin/bash
set -euo pipefail

usage() {
    cat <<EOF
Usage: TARGET=<name> ANDROID_ROOT=<built source tree> [OUTPUT_DIR=<dir>] ${0##*/} [patch]...

Writes <name>.tar.gz and its .sha256 to OUTPUT_DIR (default: \$PWD).
The given patches are recorded as applied in include/git-revisions.txt.

Environment:
  PRODUCT_DIR      Product directory in the source tree (default: out/target/product/generic)
  ANDROID_VERSION  Version passed to extract-headers.sh (default: 6.0.1)
  SYSTEM_DIRS      Directories to pack from system/ (default: "bin lib usr")
  ROOT_FILES       Entries of root/ to pack into system/bin/ (default: "init")
  ABSENT_PROJECT   Project extract-headers.sh looks for but the manifest lacks
  ANDROID_CONFIG_DEFINES
                   Macros to define to 1 in include/android-config.h (default: none)
EOF
}

die() {
    echo "Error: $*" >&2
    exit 1
}

case ${1-} in
    -h|--help) usage; exit 0 ;;
    -*) usage >&2; exit 2 ;;
esac
if [ -z "${TARGET-}" ] || [ -z "${ANDROID_ROOT-}" ]; then
    usage >&2
    exit 2
fi

repo_dir=$(dirname "$(dirname "$(realpath "$0")")")
patches=()
for patch in "$@"; do
    [ -f "$patch" ] || die "$patch is missing"
    patches+=("$(realpath --relative-to="$repo_dir" "$patch")")
done

ANDROID_ROOT=$(realpath "$ANDROID_ROOT")
OUTPUT_DIR=${OUTPUT_DIR:-$PWD}
mkdir -p "$OUTPUT_DIR"
OUTPUT_DIR=$(realpath "$OUTPUT_DIR")

ANDROID_VERSION=${ANDROID_VERSION:-6.0.1}
read -ra system_dirs <<< "${SYSTEM_DIRS:-bin lib usr}"
read -ra root_files <<< "${ROOT_FILES:-init}"
read -ra config_defines <<< "${ANDROID_CONFIG_DEFINES-}"

archive=$TARGET.tar.gz
product_dir=$ANDROID_ROOT/${PRODUCT_DIR:-out/target/product/generic}

command -v repo >/dev/null || die "repo is not in PATH"
for file in "${root_files[@]}"; do
    [ -e "$product_dir/root/$file" ] || die "$product_dir/root/$file is missing"
done
for directory in "${system_dirs[@]}"; do
    [ -d "$product_dir/system/$directory" ] || die "$product_dir/system/$directory is missing"
done

STAGE_DIR=$(mktemp -d)
trap 'rm -rf "$STAGE_DIR"' EXIT

system_dir=$STAGE_DIR/usr/libexec/hal-droid/system
mkdir -p "$system_dir" "$STAGE_DIR/include"
for directory in "${system_dirs[@]}"; do
    cp -a "$product_dir/system/$directory" "$system_dir/"
done
for file in "${root_files[@]}"; do
    cp -a "$product_dir/root/$file" "$system_dir/bin/"
done

"$ANDROID_ROOT/libhybris/utils/extract-headers.sh" \
    -v "$ANDROID_VERSION" -p /usr/include/android \
    "$(realpath "$ANDROID_ROOT")" "$(realpath "$STAGE_DIR/include")"

if [ ${#config_defines[@]} -gt 0 ]; then
    config_header=$STAGE_DIR/include/android-config.h
    grep -qxF '/* CONFIG GOES HERE */' "$config_header" \
        || die "android-config.h has no CONFIG GOES HERE line"
    for macro in "${config_defines[@]}"; do
        [[ $macro =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || die "invalid macro name: $macro"
        sed -i "s|^/\* CONFIG GOES HERE \*/\$|#ifndef $macro\n#define $macro 1\n#endif\n&|" \
            "$config_header"
    done
fi

(cd "$ANDROID_ROOT" && repo manifest -r -o "$STAGE_DIR/include/manifest.xml")
chmod 0644 "$STAGE_DIR/include/manifest.xml"

revisions=$STAGE_DIR/include/git-revisions.txt
[ -s "$revisions" ] || die "git-revisions.txt was not generated"
if grep -nE 'fatal:|No such file|does not contain a Git repository' "$revisions" \
    | grep -vF "WARNING: ${ABSENT_PROJECT:-none} " >&2; then
    die "git-revisions.txt contains errors"
fi

if [ -e "$repo_dir/.git" ]; then
    manifest_revision=$(git -C "$repo_dir" describe --always --abbrev=40 --exclude='*' --dirty)
    printf '\nandroid_manifest revision:\n%s\n' "$manifest_revision" >> "$revisions"
fi
if [ ${#patches[@]} -gt 0 ]; then
    printf '\nApplied patches (sha256):\n' >> "$revisions"
    (cd "$repo_dir" && sha256sum -- "${patches[@]}") >> "$revisions"
fi

tar --sort=name --owner=0 --group=0 --numeric-owner \
    -czf "$OUTPUT_DIR/$archive" -C "$STAGE_DIR" include usr
(cd "$OUTPUT_DIR" && sha256sum "$archive" > "$archive.sha256")

echo "Wrote $OUTPUT_DIR/$archive"
cat "$OUTPUT_DIR/$archive.sha256"
