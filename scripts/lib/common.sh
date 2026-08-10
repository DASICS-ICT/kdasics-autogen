#!/usr/bin/env bash

set -euo pipefail

REPO_ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
WORKSPACE_ROOT=$(cd "$REPO_ROOT/.." && pwd)

# These variables are consumed by scripts that source this file.
# shellcheck disable=SC2034
LLVM10_ROOT=${KDASICS_LLVM10_ROOT:-"$WORKSPACE_ROOT/toolchains/llvm-10.0.1"}
# shellcheck disable=SC2034
HOST_CC="$LLVM10_ROOT/bin/clang"
# shellcheck disable=SC2034
HOST_CXX="$LLVM10_ROOT/bin/clang++"
# shellcheck disable=SC2034
CMAKE_BIN=${KDASICS_CMAKE_BIN:-"$WORKSPACE_ROOT/toolchains/cmake-3.18.4/bin/cmake"}
# shellcheck disable=SC2034
PDG_ROOT="$REPO_ROOT/components/pdg"
# shellcheck disable=SC2034
SVF_ROOT="$PDG_ROOT/SVF"
# shellcheck disable=SC2034
IDLC_ROOT="$REPO_ROOT/components/idlc"
# shellcheck disable=SC2034
VCPKG_ROOT="$IDLC_ROOT/vcpkg"
# shellcheck disable=SC2034
VCPKG_OVERLAY_PORTS="$REPO_ROOT/overlays/vcpkg"
# shellcheck disable=SC2034
OUT_ROOT="$REPO_ROOT/out"

# shellcheck disable=SC1091
source "$REPO_ROOT/versions.env"

# This oracle is deliberately workspace-local. It is used to validate the
# Python 3 migration, not installed into or aliased over the host Python.
# shellcheck disable=SC2034
PYTHON2_BIN=${KDASICS_PYTHON2_BIN:-"$WORKSPACE_ROOT/toolchains/python-$PYTHON2_ORACLE_VERSION/bin/python2.7"}
# shellcheck disable=SC2034
PYTHON3_BIN=${KDASICS_PYTHON3_BIN:-python3}

die()
{
    echo "error: $*" >&2
    exit 1
}

note()
{
    echo "[kdasics] $*"
}

require_file()
{
    [[ -f "$1" ]] || die "missing file: $1"
}

require_executable()
{
    [[ -x "$1" ]] || die "missing executable: $1"
}

require_command()
{
    command -v "$1" >/dev/null 2>&1 || die "missing command: $1"
}

git_head()
{
    git -C "$1" rev-parse HEAD
}

require_git_head()
{
    local path=$1
    local expected=$2
    local actual

    actual=$(git_head "$path")
    [[ "$actual" == "$expected" ]] ||
        die "unexpected HEAD for $path: expected $expected, got $actual"
}

write_command()
{
    local output=$1
    shift
    printf '%q ' "$@" > "$output"
    printf '\n' >> "$output"
}
