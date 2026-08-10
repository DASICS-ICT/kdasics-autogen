#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck disable=SC1091
source "$SCRIPT_DIR/lib/common.sh"

"$SCRIPT_DIR/check-env.sh" idlc

IDLC_BIN="$IDLC_ROOT/build/idlc"
FIXTURE="$REPO_ROOT/tests/fixtures/idlc-scalar/foo.idl"
RUN_DIR=${1:-"$OUT_ROOT/idlc-scalar/$(date +%Y%m%d-%H%M%S)"}

require_executable "$IDLC_BIN"
require_file "$FIXTURE"
[[ ! -e "$RUN_DIR" ]] || die "output already exists: $RUN_DIR"
mkdir -p "$RUN_DIR"
RUN_DIR=$(cd "$RUN_DIR" && pwd)

write_command "$RUN_DIR/idlc.command" "$IDLC_BIN" "$FIXTURE"
if ! (cd "$RUN_DIR" && "$IDLC_BIN" "$FIXTURE") \
    >"$RUN_DIR/idlc.stdout" 2>"$RUN_DIR/idlc.stderr"; then
    die "IDLC smoke test failed; see $RUN_DIR/idlc.stderr"
fi

for output in client.c server.c common.c common.h trampolines.lds.S; do
    require_file "$RUN_DIR/$output"
done

if grep -Eq 'void ret|ret = foo\(|return ret' "$RUN_DIR/client.c" "$RUN_DIR/server.c"; then
    die "void RPC was generated as a value-returning RPC"
fi

note "IDLC scalar smoke output ready: $RUN_DIR"
