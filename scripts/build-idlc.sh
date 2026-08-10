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

note "preparing IDLC dependencies with the upstream setup script"
(cd "$IDLC_ROOT" && ./setup)

note "configuring clean IDLC at $IDLC_BUILD"
"$CMAKE_BIN" -S "$IDLC_ROOT" -B "$IDLC_BUILD" -G Ninja \
    -DPython3_EXECUTABLE="$PYTHON3_PATH"
"$CMAKE_BIN" --build "$IDLC_BUILD" -- -j "$JOBS"

require_executable "$IDLC_BUILD/idlc"
note "IDLC ready: $IDLC_BUILD/idlc"
