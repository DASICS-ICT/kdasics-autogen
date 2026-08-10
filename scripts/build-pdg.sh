#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck disable=SC1091
source "$SCRIPT_DIR/lib/common.sh"

"$SCRIPT_DIR/check-env.sh" analysis

JOBS=${JOBS:-16}
SVF_BUILD="$SVF_ROOT/build"
PDG_BUILD="$PDG_ROOT/build"

note "configuring clean SVF at $SVF_BUILD"
"$CMAKE_BIN" -S "$SVF_ROOT" -B "$SVF_BUILD" -G Ninja \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_C_COMPILER="$LLVM10_ROOT/bin/clang" \
    -DCMAKE_CXX_COMPILER="$LLVM10_ROOT/bin/clang++" \
    -DLLVM_DIR="$LLVM10_ROOT/lib/cmake/llvm"
"$CMAKE_BIN" --build "$SVF_BUILD" -- -j "$JOBS"

note "configuring clean PDG at $PDG_BUILD"
"$CMAKE_BIN" -S "$PDG_ROOT" -B "$PDG_BUILD" -G Ninja \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_C_COMPILER="$LLVM10_ROOT/bin/clang" \
    -DCMAKE_CXX_COMPILER="$LLVM10_ROOT/bin/clang++" \
    -DLLVM_DIR="$LLVM10_ROOT/lib/cmake/llvm"
"$CMAKE_BIN" --build "$PDG_BUILD" -- -j "$JOBS"

require_file "$PDG_BUILD/libpdg.so"
note "PDG ready: $PDG_BUILD/libpdg.so"
