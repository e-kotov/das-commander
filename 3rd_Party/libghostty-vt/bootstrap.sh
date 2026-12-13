#!/usr/bin/env bash
# Fetch, verify, and thin the pinned official libghostty-vt macOS XCFramework to arm64.
#
# Usage:
#   3rd_Party/libghostty-vt/bootstrap.sh [--output <dir>] [--archive <path>]
#
# Options:
#   --output <dir>   Destination prefix for include/ and lib/ (default: 3rd_Party/libghostty-vt)
#   --archive <path> Use an already-downloaded XCFramework zip (still SHA-256 verified)
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=/dev/null
source "${SCRIPT_DIR}/VERSION"

OUTPUT_DIR="${SCRIPT_DIR}"
ARCHIVE_PATH=""

while [ $# -gt 0 ]; do
    case "$1" in
        --output)
            shift
            OUTPUT_DIR="${1:-}"
            ;;
        --archive)
            shift
            ARCHIVE_PATH="${1:-}"
            ;;
        -h|--help)
            sed -n '2,9p' "$0" | sed 's/^# \{0,1\}//'
            exit 0
            ;;
        *)
            echo "Unknown argument: $1" >&2
            exit 1
            ;;
    esac
    shift
done

if [ -z "${OUTPUT_DIR}" ]; then
    echo "--output requires a directory path" >&2
    exit 1
fi

SCRATCH="$(mktemp -d)"
trap 'rm -rf "${SCRATCH}"' EXIT

if [ -n "${ARCHIVE_PATH}" ]; then
    ZIP_FILE="${ARCHIVE_PATH}"
else
    ZIP_FILE="${SCRATCH}/ghostty-vt-${VERSION}.xcframework.zip"
    curl --fail --silent --show-error --location --retry 3 \
        "${XCFRAMEWORK_URL}" -o "${ZIP_FILE}"
fi

printf '%s  %s\n' "${XCFRAMEWORK_SHA256}" "${ZIP_FILE}" | shasum -a 256 -c -

unzip -q "${ZIP_FILE}" 'ghostty-vt.xcframework/macos-arm64_x86_64/*' -d "${SCRATCH}"

SLICE="${SCRATCH}/ghostty-vt.xcframework/macos-arm64_x86_64"
FAT_LIB="${SLICE}/libghostty-vt.a"
HEADERS_DIR="${SLICE}/Headers/ghostty"

if [ ! -f "${FAT_LIB}" ] || [ ! -d "${HEADERS_DIR}" ]; then
    echo "Unexpected XCFramework layout under ${SLICE}" >&2
    exit 1
fi

# Das Commander targets Apple Silicon (arm64) macOS 13.0+.
THIN_LIB="${SCRATCH}/libghostty-vt.a"
lipo "${FAT_LIB}" -thin arm64 -output "${THIN_LIB}"

# Zig bundles its own ___ubsan_* handlers as private externs. Turn them into local symbols so that
# UBSAN builds resolve those handlers against Clang's runtime instead of Zig's copies. nmedit changes
# only the listed symbols and keeps the debug information.
UBSAN_PRIVATE_EXTERN='\) private external .*___ubsan_'
OBJ_DIR="${SCRATCH}/objs"
mkdir -p "${OBJ_DIR}"
(
    cd "${OBJ_DIR}"
    members=()
    while IFS= read -r member; do
        case "${member}" in
            __.SYMDEF*) ;;
            *) members+=("${member}") ;;
        esac
    done < <(ar t "${THIN_LIB}")
    if [ -n "$(printf '%s\n' "${members[@]}" | sort | uniq -d)" ]; then
        echo "Duplicate member names in ${THIN_LIB}; cannot rebuild it member by member" >&2
        exit 1
    fi
    ar x "${THIN_LIB}"
    chmod u+rw "${members[@]}"
    for obj in "${members[@]}"; do
        symbols="$(nm -m "${obj}")"
        ubsan_symbols="$(grep -E "${UBSAN_PRIVATE_EXTERN}" <<<"${symbols}" | awk '{print $NF}' || true)"
        [ -z "${ubsan_symbols}" ] && continue
        printf '%s\n' "${ubsan_symbols}" > "${obj}.ubsan"
        nmedit -R "${obj}.ubsan" "${obj}" -o "${obj}.localized"
        mv "${obj}.localized" "${obj}"
    done
    rm -f "${THIN_LIB}"
    libtool -static -o "${THIN_LIB}" "${members[@]}"
)
lib_symbols="$(nm -m "${THIN_LIB}")"
remaining_ubsan="$(grep -cE "${UBSAN_PRIVATE_EXTERN}" <<<"${lib_symbols}" || true)"
if [ "${remaining_ubsan}" -ne 0 ]; then
    echo "${remaining_ubsan} ___ubsan_* handlers are still private externs in ${THIN_LIB}" >&2
    exit 1
fi

# Verify every arm64 archive member matches the macOS 13.0 deployment target.
OBJ_CHECK="${SCRATCH}/objcheck"
mkdir -p "${OBJ_CHECK}"
(
    cd "${OBJ_CHECK}"
    ar x "${THIN_LIB}"
    chmod -R u+r .
    for obj in *.o; do
        if ! vtool -show-build "${obj}" | grep -q "minos 13.0"; then
            echo "Unexpected deployment target in ${obj}:" >&2
            vtool -show-build "${obj}" >&2
            exit 1
        fi
    done
)

mkdir -p "${OUTPUT_DIR}/include" "${OUTPUT_DIR}/lib"
rm -rf "${OUTPUT_DIR}/include/ghostty"
cp -R "${HEADERS_DIR}" "${OUTPUT_DIR}/include/ghostty"
install -m 0644 "${THIN_LIB}" "${OUTPUT_DIR}/lib/libghostty-vt.a"

echo "Installed libghostty-vt ${VERSION} (arm64, macOS 13.0) into ${OUTPUT_DIR}"
