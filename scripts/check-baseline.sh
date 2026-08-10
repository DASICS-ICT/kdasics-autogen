#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck disable=SC1091
source "$SCRIPT_DIR/lib/common.sh"

# OUT_ROOT is defined by the sourced common file.
# shellcheck disable=SC2153
RUN_ROOT="$OUT_ROOT/baseline/$(date +%Y%m%d-%H%M%S)"
mkdir -p "$RUN_ROOT/logs"

run_step()
{
    local name=$1
    shift

    note "running baseline step: $name"
    write_command "$RUN_ROOT/logs/$name.command" "$@"
    if ! "$@" >"$RUN_ROOT/logs/$name.stdout" 2>"$RUN_ROOT/logs/$name.stderr"; then
        echo "baseline stopped at $name" >&2
        echo "stdout: $RUN_ROOT/logs/$name.stdout" >&2
        echo "stderr: $RUN_ROOT/logs/$name.stderr" >&2
        exit 1
    fi
}

run_step check-repository-portability "$SCRIPT_DIR/check-repository-portability.sh"
run_step check-analysis-env "$SCRIPT_DIR/check-env.sh" analysis
run_step build-pdg "$SCRIPT_DIR/build-pdg.sh"
run_step analyze-upstream-dummy "$SCRIPT_DIR/run-upstream-dummy.sh" "$RUN_ROOT/upstream-dummy"
run_step check-idlc-env "$SCRIPT_DIR/check-env.sh" idlc
run_step build-idlc "$SCRIPT_DIR/build-idlc.sh"
run_step idlc-scalar "$SCRIPT_DIR/run-idlc-smoke.sh" "$RUN_ROOT/idlc-scalar"
run_step idlc-upstream-dummy "$SCRIPT_DIR/run-idlc-dummy.sh" \
    "$RUN_ROOT/upstream-dummy" "$RUN_ROOT/idlc-upstream-dummy"
run_step check-integration-env "$SCRIPT_DIR/check-env.sh" integration

note "baseline ready: $RUN_ROOT"
