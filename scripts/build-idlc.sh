#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck disable=SC1091
source "$SCRIPT_DIR/lib/common.sh"

"$SCRIPT_DIR/check-env.sh" idlc

JOBS=${JOBS:-16}
IDLC_BUILD="$IDLC_ROOT/build"
# PYTHON3_BIN is defined by the sourced common file.
# shellcheck disable=SC2153
PYTHON3_PATH=$(command -v "$PYTHON3_BIN")

note "preparing IDLC dependencies with the pinned host toolchain"
"$SCRIPT_DIR/bootstrap-idlc-deps.sh"

note "configuring clean IDLC at $IDLC_BUILD"
env -u CFLAGS -u CXXFLAGS "$CMAKE_BIN" \
    -S "$IDLC_ROOT" -B "$IDLC_BUILD" -G Ninja \
    -DCMAKE_C_COMPILER="$HOST_CC" \
    -DCMAKE_CXX_COMPILER="$HOST_CXX" \
    -DPython3_EXECUTABLE="$PYTHON3_PATH"

IDLC_CACHE="$IDLC_BUILD/CMakeCache.txt"
require_file "$IDLC_CACHE"
cache_has_compiler()
{
    grep -Fxq "$1:FILEPATH=$2" "$IDLC_CACHE" ||
        grep -Fxq "$1:UNINITIALIZED=$2" "$IDLC_CACHE"
}
cache_has_compiler CMAKE_C_COMPILER "$HOST_CC" ||
    die "IDLC CMake cache did not select fixed Clang 10 C compiler: $IDLC_CACHE"
cache_has_compiler CMAKE_CXX_COMPILER "$HOST_CXX" ||
    die "IDLC CMake cache did not select fixed Clang 10 C++ compiler: $IDLC_CACHE"

env -u CFLAGS -u CXXFLAGS "$CMAKE_BIN" --build "$IDLC_BUILD" -- -j "$JOBS"

require_executable "$IDLC_BUILD/idlc"
note "IDLC ready: $IDLC_BUILD/idlc"
