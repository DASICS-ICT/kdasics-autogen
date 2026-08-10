#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck disable=SC1091
source "$SCRIPT_DIR/lib/common.sh"

JOBS=${JOBS:-16}
SOURCE_URL="https://www.python.org/ftp/python/$PYTHON2_ORACLE_VERSION/Python-$PYTHON2_ORACLE_VERSION.tar.xz"
SOURCE_ROOT="$WORKSPACE_ROOT/toolchains/sources"
SOURCE_ARCHIVE="$SOURCE_ROOT/Python-$PYTHON2_ORACLE_VERSION.tar.xz"
BUILD_ROOT="$REPO_ROOT/build/python-$PYTHON2_ORACLE_VERSION-oracle"
SOURCE_TREE="$BUILD_ROOT/Python-$PYTHON2_ORACLE_VERSION"
BUILD_TREE="$BUILD_ROOT/build"
INSTALL_ROOT=$(dirname "$(dirname "$PYTHON2_BIN")")

require_command curl
require_command make
require_command sha256sum
require_command tar

if [[ -x "$PYTHON2_BIN" ]]; then
    version=$("$PYTHON2_BIN" --version 2>&1)
    [[ "$version" == "Python $PYTHON2_ORACLE_VERSION" ]] ||
        die "unexpected existing oracle version: $version"
    note "isolated Python oracle already ready: $PYTHON2_BIN"
    exit 0
fi

[[ ! -e "$INSTALL_ROOT" ]] ||
    die "refusing to overwrite incomplete oracle prefix: $INSTALL_ROOT"

mkdir -p "$SOURCE_ROOT" "$BUILD_ROOT"
if [[ ! -f "$SOURCE_ARCHIVE" ]]; then
    note "downloading pinned Python $PYTHON2_ORACLE_VERSION source"
    curl --fail --location --silent --show-error "$SOURCE_URL" --output "$SOURCE_ARCHIVE"
fi

actual_source_hash=$(sha256sum "$SOURCE_ARCHIVE" | awk '{print $1}')
[[ "$actual_source_hash" == "$PYTHON2_ORACLE_SOURCE_SHA256" ]] ||
    die "Python source hash mismatch: $actual_source_hash"

if [[ ! -x "$SOURCE_TREE/configure" ]]; then
    tar -xf "$SOURCE_ARCHIVE" -C "$BUILD_ROOT"
fi
mkdir -p "$BUILD_TREE"

note "configuring isolated Python oracle at $INSTALL_ROOT"
(cd "$BUILD_TREE" && "$SOURCE_TREE/configure" \
    --prefix="$INSTALL_ROOT" --disable-shared --without-ensurepip)
make -C "$BUILD_TREE" -j "$JOBS"
make -C "$BUILD_TREE" install

require_executable "$PYTHON2_BIN"
version=$("$PYTHON2_BIN" --version 2>&1)
[[ "$version" == "Python $PYTHON2_ORACLE_VERSION" ]] ||
    die "installed oracle has unexpected version: $version"
note "isolated Python oracle ready: $PYTHON2_BIN"
