#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck disable=SC1091
source "$SCRIPT_DIR/lib/common.sh"

SCOPE=${1:-all}
case "$SCOPE" in
    analysis|idlc|integration|all) ;;
    *) die "usage: $0 [analysis|idlc|integration|all]" ;;
esac

failures=0

pass()
{
    echo "PASS  $*"
}

warn()
{
    echo "WARN  $*" >&2
}

fail()
{
    echo "FAIL  $*" >&2
    failures=$((failures + 1))
}

check_command()
{
    if command -v "$1" >/dev/null 2>&1; then
        pass "command $1"
    else
        fail "missing command $1"
    fi
}

check_head()
{
    local label=$1
    local path=$2
    local expected=$3
    local actual

    if ! actual=$(git -C "$path" rev-parse HEAD 2>/dev/null); then
        fail "$label is not a readable Git worktree: $path"
    elif [[ "$actual" == "$expected" ]]; then
        pass "$label HEAD $actual"
    else
        fail "$label HEAD expected $expected, got $actual"
    fi
}

check_component_state()
{
    local idlc_state pdg_state svf_state

    idlc_state=$(git -C "$IDLC_ROOT" status --short)
    svf_state=$(git -C "$SVF_ROOT" status --short)
    pdg_state=$(git -C "$PDG_ROOT" status --short)

    if [[ -z "$idlc_state" ]]; then
        pass "IDLC worktree clean"
    else
        fail "IDLC worktree dirty: $idlc_state"
    fi

    if [[ -z "$svf_state" ]]; then
        pass "SVF worktree clean"
    else
        fail "SVF worktree dirty: $svf_state"
    fi

    if [[ -z "$pdg_state" ]]; then
        pass "PDG worktree clean"
    elif [[ "$pdg_state" == " M .gitmodules" ]] &&
         grep -q 'https://github.com/DASICS-ICT/SVF.git' "$PDG_ROOT/.gitmodules"; then
        warn "PDG has the reviewed, uncommitted SVF fork URL change"
    else
        fail "PDG worktree has unexpected changes: $pdg_state"
    fi
}

check_analysis()
{
    local fixture="$REPO_ROOT/tests/fixtures/upstream-dummy"
    local cmake_hash

    check_head "IDLC" "$IDLC_ROOT" "$IDLC_COMMIT"
    check_head "IDLC/vcpkg" "$IDLC_ROOT/vcpkg" "$IDLC_VCPKG_COMMIT"
    check_head "PDG" "$PDG_ROOT" "$PDG_COMMIT"
    check_head "SVF" "$SVF_ROOT" "$SVF_COMMIT"
    check_component_state

    for tool in clang clang++ llc llvm-link opt; do
        if [[ -x "$LLVM10_ROOT/bin/$tool" ]]; then
            pass "LLVM tool $LLVM10_ROOT/bin/$tool"
        else
            fail "missing LLVM tool $LLVM10_ROOT/bin/$tool"
        fi
    done

    if [[ -x "$LLVM10_ROOT/bin/clang" ]] &&
       "$LLVM10_ROOT/bin/clang" --version | grep -q 'clang version 10.0.1'; then
        pass "Clang version 10.0.1"
    else
        fail "Clang is not version 10.0.1"
    fi

    if [[ -x "$LLVM10_ROOT/bin/llc" ]] &&
       "$LLVM10_ROOT/bin/llc" --version | grep -q 'riscv64' &&
       "$LLVM10_ROOT/bin/llc" --version | grep -q 'x86-64'; then
        pass "LLVM has X86 and RISC-V targets"
    else
        fail "LLVM target list does not contain both x86-64 and riscv64"
    fi

    check_command ninja
    check_command sha256sum

    if [[ -x "$CMAKE_BIN" ]] &&
       "$CMAKE_BIN" --version | head -1 | grep -q "cmake version $CMAKE_VERSION"; then
        pass "CMake version $CMAKE_VERSION"
    else
        fail "missing or unexpected CMake: $CMAKE_BIN"
    fi

    if [[ -f "$CMAKE_BIN" ]]; then
        cmake_hash=$(sha256sum "$CMAKE_BIN" | awk '{print $1}')
        if [[ "$cmake_hash" == "$CMAKE_BINARY_SHA256" ]]; then
            pass "CMake binary hash"
        else
            fail "CMake binary hash mismatch"
        fi
    fi

    if (cd "$fixture" && sha256sum -c manifest.sha256 >/dev/null); then
        pass "upstream dummy fixture hashes"
    else
        fail "upstream dummy fixture hash mismatch"
    fi
}

check_idlc()
{
    local idlc_state python3_version vcpkg_state

    check_head "IDLC" "$IDLC_ROOT" "$IDLC_COMMIT"
    check_head "IDLC/vcpkg" "$IDLC_ROOT/vcpkg" "$IDLC_VCPKG_COMMIT"
    idlc_state=$(git -C "$IDLC_ROOT" status --short)
    vcpkg_state=$(git -C "$VCPKG_ROOT" status --short)
    if [[ -z "$idlc_state" ]]; then
        pass "IDLC worktree clean"
    else
        fail "IDLC worktree dirty: $idlc_state"
    fi
    if [[ -z "$vcpkg_state" ]]; then
        pass "IDLC/vcpkg worktree clean"
    else
        fail "IDLC/vcpkg worktree dirty: $vcpkg_state"
    fi
    check_command ninja
    check_command curl
    check_command patch
    check_command sha512sum
    check_command unzip
    check_command tar

    if [[ -x "$HOST_CC" ]] && [[ -x "$HOST_CXX" ]] &&
       "$HOST_CC" --version | head -1 | grep -q 'clang version 10.0.1' &&
       "$HOST_CXX" --version | head -1 | grep -q 'clang version 10.0.1'; then
        pass "IDLC host compiler Clang 10.0.1"
    else
        fail "missing fixed Clang 10 host compiler under $LLVM10_ROOT"
    fi

    if command -v "$PYTHON3_BIN" >/dev/null 2>&1; then
        python3_version=$("$PYTHON3_BIN" --version 2>&1)
        if [[ "$python3_version" == Python\ 3.* ]]; then
            pass "IDLC interpreter $python3_version"
        else
            fail "Python 3 interpreter required, got: $python3_version"
        fi
    else
        fail "missing Python 3 interpreter: $PYTHON3_BIN"
    fi

    if [[ -x "$CMAKE_BIN" ]] &&
       "$CMAKE_BIN" --version | head -1 | grep -q "cmake version $CMAKE_VERSION"; then
        pass "CMake version $CMAKE_VERSION"
    else
        fail "missing or unexpected CMake: $CMAKE_BIN"
    fi
}

check_integration()
{
    check_head "Linux" "$WORKSPACE_ROOT/linux" "$LINUX_COMMIT"
    check_head "rootfs" "$WORKSPACE_ROOT/rootfs" "$ROOTFS_COMMIT"
    check_head "OpenSBI" "$WORKSPACE_ROOT/opensbi" "$OPENSBI_COMMIT"
    check_head "QEMU-DASICS" "$WORKSPACE_ROOT/qemu-dasics" "$QEMU_DASICS_COMMIT"

    note "integration dirty states are reported but preserved"
    git -C "$WORKSPACE_ROOT/linux" status --short
    git -C "$WORKSPACE_ROOT/rootfs" status --short
    git -C "$WORKSPACE_ROOT/opensbi" status --short
    git -C "$WORKSPACE_ROOT/qemu-dasics" status --short
}

case "$SCOPE" in
    analysis) check_analysis ;;
    idlc) check_idlc ;;
    integration) check_integration ;;
    all)
        check_analysis
        check_idlc
        check_integration
        ;;
esac

if ((failures)); then
    die "$failures environment check(s) failed"
fi

pass "$SCOPE environment ready"
