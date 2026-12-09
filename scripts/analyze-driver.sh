#!/usr/bin/env bash
# Generic RV64 Linux driver KSplit/PDG analysis runner using boundary shadow
# headers for kernel-internal static inline helpers and verifier-clean
# read-only NesCheck pointer classification.
#
# Usage:
#   scripts/analyze-driver.sh --driver <path.c> --out <new-dir> \
#       [--modname <name>] [--kernel-units <u1,u2,...>] [--extra-kernel-c <path.c>]
set -euo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck disable=SC1091
source "$SCRIPT_DIR/lib/common.sh"

DRIVER=""
OUT_DIR=""
MODNAME=""
KERNEL_UNITS=""
EXTRA_KERNEL_C=()
EXTRA_INC=()

while (($#)); do
    case "$1" in
        --driver) DRIVER=$2; shift 2 ;;
        --out) OUT_DIR=$2; shift 2 ;;
        --modname) MODNAME=$2; shift 2 ;;
        --kernel-units) KERNEL_UNITS=$2; shift 2 ;;
        --extra-kernel-c) EXTRA_KERNEL_C+=("$2"); shift 2 ;;
        --extra-inc) EXTRA_INC+=("-I$(realpath "$2")"); shift 2 ;;
        *) die "unknown option: $1" ;;
    esac
done

[[ -n "$DRIVER" && -n "$OUT_DIR" ]] || die "usage: $0 --driver <path.c> --out <new-dir> [--modname <name>] [--kernel-units <u1,u2,...>]"
[[ ! -e "$OUT_DIR" ]] || die "output already exists: $OUT_DIR"

LINUX_ROOT=${KDASICS_LINUX_ROOT:-"$WORKSPACE_ROOT/linux"}
PDG_PLUGIN=${PDG_PLUGIN:-"$PDG_ROOT/build/libpdg.so"}
require_file "$PDG_PLUGIN"
require_file "$LINUX_ROOT/include/linux/kconfig.h"

if [[ "$DRIVER" != /* ]]; then
    if [[ -f "$LINUX_ROOT/$DRIVER" ]]; then
        DRIVER="$LINUX_ROOT/$DRIVER"
    else
        DRIVER=$(realpath "$DRIVER")
    fi
fi
require_file "$DRIVER"
[[ -n "$MODNAME" ]] || MODNAME=$(basename "$DRIVER" .c)

mkdir -p "$OUT_DIR/units" "$OUT_DIR/pdg"
OUT_DIR=$(cd "$OUT_DIR" && pwd)

CLANG="$LLVM10_ROOT/bin/clang"
OPT="$LLVM10_ROOT/bin/opt"
LLVM_LINK="$LLVM10_ROOT/bin/llvm-link"
LLVM_NM="$LLVM10_ROOT/bin/llvm-nm"
LLVM_EXTRACT="$LLVM10_ROOT/bin/llvm-extract"

COMMON_FLAGS=(
    -target riscv64-unknown-linux-gnu -march=rv64imac -mabi=lp64 -mcmodel=medany
    -O0 -g -fno-discard-value-names -std=gnu89 -D__KERNEL__
    -DCONFIG_PAGE_OFFSET=0xffffffe000000000 -nostdinc
    -isystem "$("$CLANG" -print-resource-dir)/include"
    -Iarch/riscv/include -Iarch/riscv/include/generated -Iinclude
    -Iarch/riscv/include/uapi -Iarch/riscv/include/generated/uapi
    -Iinclude/uapi -Iinclude/generated/uapi
    "${EXTRA_INC[@]}"
    -include include/linux/kconfig.h -include include/linux/compiler_types.h
)

# 1. Compile unmodified driver with boundary shadow headers (no edits to driver source).
note "compiling isolated driver bitcode for $MODNAME"
(cd "$LINUX_ROOT" && "$CLANG" -I"$REPO_ROOT/boundary/include" -D__KDASICS_ISOLATED__ \
    -DMODULE "-DKBUILD_MODNAME=\"$MODNAME\"" "${COMMON_FLAGS[@]}" \
    -emit-llvm -c "$DRIVER" -o "$OUT_DIR/driver.bc" 2>"$OUT_DIR/driver-clang.log")
"$OPT" -verify -disable-output "$OUT_DIR/driver.bc"

# Dump Clang JSON AST of the driver for ops-table initializer inspection.
(cd "$LINUX_ROOT" && "$CLANG" -I"$REPO_ROOT/boundary/include" -D__KDASICS_ISOLATED__ \
    -DMODULE "-DKBUILD_MODNAME=\"$MODNAME\"" "${COMMON_FLAGS[@]}" \
    -Xclang -ast-dump=json -fsyntax-only "$DRIVER" >"$OUT_DIR/driver.ast.json" 2>"$OUT_DIR/driver-ast.log")

# 2. Pass 1 boundary analysis on driver bitcode.
LIBFILE="$REPO_ROOT/tests/fixtures/upstream-dummy/liblcd_funcs.txt"
(cd "$OUT_DIR/pdg" && "$OPT" -load "$PDG_PLUGIN" -libfile "$LIBFILE" \
    -output-boundary-info -disable-output "$OUT_DIR/driver.bc" 2>boundary1.log)

# 3. Compile trusted kernel helpers + requested kernel translation units and slice imported symbols.
slices=()
compile_and_slice()
{
    local src=$1
    local tag=$2
    local base=$3
    local dest="$OUT_DIR/units/$tag"

    (cd "$LINUX_ROOT" && "$CLANG" "${COMMON_FLAGS[@]}" \
        "-DKBUILD_MODNAME=\"$base\"" "-DKBUILD_BASENAME=\"$base\"" \
        -emit-llvm -c "$src" -o "$dest.bc" 2>"$dest.log")
    "$OPT" -verify -disable-output "$dest.bc"
    "$LLVM_NM" --defined-only "$dest.bc" | awk '$2 == "T" {print $3}' | sort -u >"$dest.defs"
    comm -12 <(sort -u "$OUT_DIR/pdg/imported_funcs") "$dest.defs" >"$dest.sel"
    mapfile -t sel <"$dest.sel"
    if ((${#sel[@]})); then
        "$LLVM_EXTRACT" "${sel[@]/#/--func=}" "$dest.bc" -o "$dest.slice.bc"
        slices+=("$dest.slice.bc")
    fi
}

compile_and_slice "$REPO_ROOT/boundary/kdasics_kernel_helpers.c" "kdasics_helpers" "kdasics_helpers"

for extra in "${EXTRA_KERNEL_C[@]}"; do
    extra_abs=$(realpath "$extra")
    base=$(basename "$extra_abs" .c)
    compile_and_slice "$extra_abs" "extra_$base" "$base"
done

if [[ -n "$KERNEL_UNITS" ]]; then
    IFS=',' read -r -a unit_list <<<"$KERNEL_UNITS"
    for unit in "${unit_list[@]}"; do
        [[ -n "$unit" ]] || continue
        base=${unit##*/}
        compile_and_slice "$LINUX_ROOT/$unit.c" "${unit//\//_}" "$base"
    done
fi

if ((${#slices[@]})); then
    "$LLVM_LINK" "$OUT_DIR/driver.bc" "${slices[@]}" -o "$OUT_DIR/linked.bc"
else
    cp "$OUT_DIR/driver.bc" "$OUT_DIR/linked.bc"
fi
"$OPT" -verify -disable-output "$OUT_DIR/linked.bc"

# 4. Run shared-data, pass 2 boundary, and verifier-clean read-only NesCheck + callback binding + anon unions.
(cd "$OUT_DIR/pdg" && \
    "$OPT" -load "$PDG_PLUGIN" -shared-data -resolve-anon-unions -disable-output "$OUT_DIR/linked.bc" 2>shared.log && \
    "$OPT" -load "$PDG_PLUGIN" -libfile "$LIBFILE" -output-boundary-info -disable-output "$OUT_DIR/driver.bc" 2>boundary2.log && \
    "$OPT" -load "$PDG_PLUGIN" -nescheck -nescheck-readonly -bind-callback-args -resolve-anon-unions \
        -o "$OUT_DIR/checked.bc" "$OUT_DIR/linked.bc" 2>nescheck.log)
"$OPT" -verify -disable-output "$OUT_DIR/checked.bc"

require_file "$OUT_DIR/pdg/kernel.idl"
note "analysis complete (verifier-clean): $OUT_DIR/pdg/kernel.idl"
