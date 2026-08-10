#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck disable=SC1091
source "$SCRIPT_DIR/lib/common.sh"

"$SCRIPT_DIR/check-env.sh" analysis

FIXTURE="$REPO_ROOT/tests/fixtures/upstream-dummy"
PDG_PLUGIN="$PDG_ROOT/build/libpdg.so"
DRIVER="$FIXTURE/dummy.ko.bc"
KERNEL="$FIXTURE/dummy_kernel.bc"
NESCHECK_LIB="$FIXTURE/neschecklib.bc"
LIB_FUNCTIONS="$FIXTURE/liblcd_funcs.txt"
RUN_DIR=${1:-"$OUT_ROOT/upstream-dummy/$(date +%Y%m%d-%H%M%S)"}

require_file "$PDG_PLUGIN"
[[ ! -e "$RUN_DIR" ]] || die "output already exists: $RUN_DIR"
mkdir -p "$RUN_DIR/logs"
RUN_DIR=$(cd "$RUN_DIR" && pwd)

run_stage()
{
    local stage=$1
    shift

    write_command "$RUN_DIR/logs/$stage.command" "$@"
    if ! (cd "$RUN_DIR" && "$@") \
        >"$RUN_DIR/logs/$stage.stdout" \
        2>"$RUN_DIR/logs/$stage.stderr"; then
        die "stage $stage failed; see $RUN_DIR/logs/$stage.stderr"
    fi

    if grep -Eiq 'Broken module|LLVM ERROR|verification error' \
        "$RUN_DIR/logs/$stage.stdout" "$RUN_DIR/logs/$stage.stderr"; then
        die "stage $stage reported invalid LLVM IR"
    fi
}

OPT="$LLVM10_ROOT/bin/opt"
LLVM_LINK="$LLVM10_ROOT/bin/llvm-link"
MERGED="$RUN_DIR/dummy.bc"
NESCHECK_INPUT="$RUN_DIR/dummy-nescheck-input.bc"
NESCHECK_OUTPUT="$RUN_DIR/dummy-nescheck-output.bc"

cat >"$RUN_DIR/input-manifest.txt" <<EOF
idlc=$IDLC_COMMIT
pdg=$PDG_COMMIT
svf=$SVF_COMMIT
bc_files=$BC_FILES_COMMIT
llvm=$("$LLVM10_ROOT/bin/clang" --version | head -1)
nescheck_mode=analysis-only
driver_sha256=$(sha256sum "$DRIVER" | awk '{print $1}')
kernel_sha256=$(sha256sum "$KERNEL" | awk '{print $1}')
neschecklib_sha256=$(sha256sum "$NESCHECK_LIB" | awk '{print $1}')
EOF

run_stage verify-driver "$OPT" -verify -disable-output "$DRIVER"
run_stage verify-kernel "$OPT" -verify -disable-output "$KERNEL"
run_stage verify-neschecklib "$OPT" -verify -disable-output "$NESCHECK_LIB"
run_stage boundary-pass1 "$OPT" -load "$PDG_PLUGIN" \
    -libfile "$LIB_FUNCTIONS" -output-boundary-info -disable-output "$DRIVER"
run_stage link-driver-kernel "$LLVM_LINK" -only-needed -o "$MERGED" "$DRIVER" "$KERNEL"
run_stage verify-merged "$OPT" -verify -disable-output "$MERGED"
run_stage shared-data "$OPT" -load "$PDG_PLUGIN" -shared-data -disable-output "$MERGED"
run_stage boundary-pass2 "$OPT" -load "$PDG_PLUGIN" \
    -libfile "$LIB_FUNCTIONS" -output-boundary-info -disable-output "$DRIVER"
run_stage link-nescheck "$LLVM_LINK" -only-needed -o "$NESCHECK_INPUT" "$MERGED" "$NESCHECK_LIB"
run_stage verify-nescheck-input "$OPT" -verify -disable-output "$NESCHECK_INPUT"
run_stage nescheck "$OPT" -load "$PDG_PLUGIN" -nescheck -nescheck-analysis-only \
    -raw-stats=true -analysis-stats=true -time-passes \
    -o "$NESCHECK_OUTPUT" "$NESCHECK_INPUT"
run_stage verify-nescheck-output "$OPT" -verify -disable-output "$NESCHECK_OUTPUT"

for output in driver_funcs imported_funcs shared_struct_types kernel.idl; do
    require_file "$RUN_DIR/$output"
    [[ -s "$RUN_DIR/$output" ]] || die "empty analysis output: $RUN_DIR/$output"
done

grep -q '^module kernel' "$RUN_DIR/kernel.idl" || die "kernel.idl has no kernel module"
note "upstream dummy analysis ready: $RUN_DIR"
