#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck disable=SC1091
source "$SCRIPT_DIR/lib/common.sh"

"$SCRIPT_DIR/check-env.sh" idlc

VCPKG_BIN="$VCPKG_ROOT/vcpkg"
VCPKG_CACHE="$VCPKG_ROOT/toolsrc/build.rel/CMakeCache.txt"
RUN_DIR=${1:-"$OUT_ROOT/idlc-deps/$(date +%Y%m%d-%H%M%S)"}
NINJA_BIN=$(command -v ninja)
HOST_PATH="$LLVM10_ROOT/bin:$(dirname "$CMAKE_BIN"):$(dirname "$NINJA_BIN"):$PATH"

[[ ! -e "$RUN_DIR" ]] || die "output already exists: $RUN_DIR"
mkdir -p "$RUN_DIR"
RUN_DIR=$(cd "$RUN_DIR" && pwd)

bootstrap_cache_matches()
{
    [[ -x "$VCPKG_BIN" ]] &&
        [[ -f "$VCPKG_CACHE" ]] &&
        grep -Fxq "CMAKE_CXX_COMPILER:FILEPATH=$HOST_CXX" "$VCPKG_CACHE" &&
        grep -Fxq "CMAKE_CXX_FLAGS:STRING=$VCPKG_BOOTSTRAP_CXXFLAGS" "$VCPKG_CACHE"
}

if bootstrap_cache_matches; then
    note "reusing vcpkg executable built by fixed Clang 10"
    printf 'reused=1\n' > "$RUN_DIR/bootstrap-state.txt"
else
    note "bootstrapping pinned vcpkg with fixed Clang 10"
    write_command "$RUN_DIR/bootstrap.command" \
        env -u CFLAGS PATH="$HOST_PATH" CC="$HOST_CC" CXX="$HOST_CXX" \
        CXXFLAGS="$VCPKG_BOOTSTRAP_CXXFLAGS" VCPKG_DISABLE_METRICS=1 \
        ./bootstrap-vcpkg.sh --disableMetrics --useSystemBinaries

    if ! (cd "$VCPKG_ROOT" && \
        env -u CFLAGS PATH="$HOST_PATH" CC="$HOST_CC" CXX="$HOST_CXX" \
        CXXFLAGS="$VCPKG_BOOTSTRAP_CXXFLAGS" VCPKG_DISABLE_METRICS=1 \
        ./bootstrap-vcpkg.sh --disableMetrics --useSystemBinaries) \
        > "$RUN_DIR/bootstrap.stdout" 2> "$RUN_DIR/bootstrap.stderr"; then
        die "vcpkg bootstrap failed; see $RUN_DIR/bootstrap.stderr"
    fi
fi

bootstrap_cache_matches ||
    die "vcpkg bootstrap cache does not match fixed compiler/compatibility flag"
require_executable "$VCPKG_BIN"

write_command "$RUN_DIR/install.command" \
    env -u CFLAGS PATH="$HOST_PATH" CC="$HOST_CC" CXX="$HOST_CXX" \
    CXXFLAGS="$VCPKG_PORT_CXXFLAGS" \
    VCPKG_DISABLE_METRICS=1 VCPKG_FORCE_SYSTEM_BINARIES=1 \
    "$VCPKG_BIN" install "ms-gsl:$VCPKG_TARGET_TRIPLET" \
    "abseil:$VCPKG_TARGET_TRIPLET" \
    "--overlay-ports=$VCPKG_OVERLAY_PORTS"

note "installing pinned IDLC dependencies with fixed Clang 10"
if ! env -u CFLAGS PATH="$HOST_PATH" CC="$HOST_CC" CXX="$HOST_CXX" \
    CXXFLAGS="$VCPKG_PORT_CXXFLAGS" VCPKG_DISABLE_METRICS=1 \
    VCPKG_FORCE_SYSTEM_BINARIES=1 "$VCPKG_BIN" install \
    "ms-gsl:$VCPKG_TARGET_TRIPLET" "abseil:$VCPKG_TARGET_TRIPLET" \
    "--overlay-ports=$VCPKG_OVERLAY_PORTS" \
    > "$RUN_DIR/install.stdout" 2> "$RUN_DIR/install.stderr"; then
    die "vcpkg dependency install failed; see $RUN_DIR/install.stderr"
fi

require_file "$VCPKG_ROOT/installed/$VCPKG_TARGET_TRIPLET/share/Microsoft.GSL/Microsoft.GSLConfig.cmake"
require_file "$VCPKG_ROOT/installed/$VCPKG_TARGET_TRIPLET/share/absl/abslConfig.cmake"
require_file "$VCPKG_ROOT/installed/vcpkg/info/ms-gsl_3.1.0_${VCPKG_TARGET_TRIPLET}.list"
require_file "$VCPKG_ROOT/installed/vcpkg/info/abseil_2020-03-03_${VCPKG_TARGET_TRIPLET}.list"

{
    printf 'idlc_commit=%s\n' "$IDLC_COMMIT"
    printf 'vcpkg_commit=%s\n' "$IDLC_VCPKG_COMMIT"
    printf 'triplet=%s\n' "$VCPKG_TARGET_TRIPLET"
    printf 'bootstrap_cxxflags=%s\n' "$VCPKG_BOOTSTRAP_CXXFLAGS"
    printf 'port_cxxflags=%s\n' "$VCPKG_PORT_CXXFLAGS"
    printf 'overlay_ports=%s\n' "$VCPKG_OVERLAY_PORTS"
    sha256sum "$VCPKG_OVERLAY_PORTS/abseil/portfile.cmake" \
        "$VCPKG_OVERLAY_PORTS/abseil/fix-sigstksz-type.patch" \
        "$VCPKG_OVERLAY_PORTS/abseil/fix-missing-limits.patch"
    printf 'host_cc=%s\n' "$HOST_CC"
    printf 'host_cxx=%s\n' "$HOST_CXX"
    "$HOST_CC" --version | head -1
    "$CMAKE_BIN" --version | head -1
    "$VCPKG_BIN" version
    sha256sum "$VCPKG_BIN"
} > "$RUN_DIR/input-manifest.txt"

note "IDLC dependencies ready: $RUN_DIR/input-manifest.txt"
