#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck disable=SC1091
source "$SCRIPT_DIR/lib/common.sh"

"$SCRIPT_DIR/check-env.sh" idlc

[[ $# -ge 1 && $# -le 2 ]] ||
    die "usage: $0 <upstream-dummy-analysis-dir> [output-dir]"

ANALYSIS_DIR=$(cd "$1" && pwd)
RUN_DIR=${2:-"$OUT_ROOT/idlc-upstream-dummy/$(date +%Y%m%d-%H%M%S)"}
RAW_IDL="$ANALYSIS_DIR/kernel.idl"
IDLC_BIN="$IDLC_ROOT/build/idlc"
NORMALIZATION_PATCH="$REPO_ROOT/tests/fixtures/upstream-dummy/idlc-normalization.patch"
EXPECTED_HASHES="$REPO_ROOT/tests/fixtures/upstream-dummy/lvd-output.sha256"

require_file "$RAW_IDL"
require_executable "$IDLC_BIN"
require_file "$NORMALIZATION_PATCH"
require_file "$EXPECTED_HASHES"

raw_hash=$(sha256sum "$RAW_IDL" | awk '{print $1}')
[[ "$raw_hash" == "$UPSTREAM_DUMMY_IDL_SHA256" ]] ||
    die "unexpected upstream dummy kernel.idl hash: $raw_hash"

[[ ! -e "$RUN_DIR" ]] || die "output already exists: $RUN_DIR"
mkdir -p "$RUN_DIR"
RUN_DIR=$(cd "$RUN_DIR" && pwd)

cp "$RAW_IDL" "$RUN_DIR/kernel.raw.idl"
cp "$RAW_IDL" "$RUN_DIR/kernel.idl"

write_command "$RUN_DIR/normalize.command" \
    patch --batch --forward --fuzz=0 -p0 -i "$NORMALIZATION_PATCH"
if ! (cd "$RUN_DIR" && \
    patch --batch --forward --fuzz=0 -p0 -i "$NORMALIZATION_PATCH") \
    >"$RUN_DIR/normalize.stdout" 2>"$RUN_DIR/normalize.stderr"; then
    die "dummy IDL normalization failed; see $RUN_DIR/normalize.stderr"
fi

[[ $(grep -Fc 'rpc_ptr setup  setup' "$RUN_DIR/kernel.raw.idl") -eq 1 ]] ||
    die "raw dummy IDL no longer has the expected unresolved setup callback"
[[ $(grep -Fc 'rpc_ptr dummy_setup  setup' "$RUN_DIR/kernel.idl") -eq 1 ]] ||
    die "normalized dummy IDL did not bind alloc_netdev_mqs to dummy_setup"

write_command "$RUN_DIR/idlc.command" "$IDLC_BIN" "$RUN_DIR/kernel.idl"
if ! (cd "$RUN_DIR" && "$IDLC_BIN" "$RUN_DIR/kernel.idl") \
    >"$RUN_DIR/idlc.stdout" 2>"$RUN_DIR/idlc.stderr"; then
    die "dummy IDLC generation failed; see $RUN_DIR/idlc.stdout and idlc.stderr"
fi

[[ ! -s "$RUN_DIR/idlc.stderr" ]] ||
    die "dummy IDLC emitted unexpected stderr: $RUN_DIR/idlc.stderr"
if grep -q '^Error:' "$RUN_DIR/idlc.stdout"; then
    die "dummy IDLC reported a semantic error: $RUN_DIR/idlc.stdout"
fi

outputs=(client.c server.c common.c common.h trampolines.lds.S)
for output in "${outputs[@]}"; do
    require_file "$RUN_DIR/$output"
    [[ -s "$RUN_DIR/$output" ]] || die "empty IDLC output: $RUN_DIR/$output"
done

grep -q 'RPC_ID_dummy_xmit' "$RUN_DIR/common.h" ||
    die "generated common.h has no dummy_xmit RPC"
grep -q 'fptr_dummy_setup' "$RUN_DIR/common.h" ||
    die "generated common.h has no dummy_setup callback type"

(cd "$RUN_DIR" && sha256sum "${outputs[@]}") >"$RUN_DIR/output-hashes.txt"
if ! (cd "$RUN_DIR" && sha256sum -c "$EXPECTED_HASHES") \
    >"$RUN_DIR/hash-check.stdout" 2>"$RUN_DIR/hash-check.stderr"; then
    die "dummy LVD glue hashes changed; see $RUN_DIR/hash-check.stdout"
fi

{
    printf 'idlc_commit=%s\n' "$IDLC_COMMIT"
    printf 'raw_idl_sha256=%s\n' "$raw_hash"
    sha256sum "$NORMALIZATION_PATCH" "$EXPECTED_HASHES" "$IDLC_BIN"
} >"$RUN_DIR/input-manifest.txt"

note "upstream dummy LVD glue ready: $RUN_DIR"
