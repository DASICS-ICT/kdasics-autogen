#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck disable=SC1091
source "$SCRIPT_DIR/lib/common.sh"

PYTHON3_BIN=${KDASICS_PYTHON3_BIN:-python3}
FIXTURE_ROOT="$REPO_ROOT/tests/fixtures/idlc-parser-oracle"
GRAMMAR="$IDLC_ROOT/source/parser/idl.peg"
VEMBYR="$IDLC_ROOT/source/parser/vembyr-1.1"
RUN_DIR=${1:-"$OUT_ROOT/idlc-parser-equivalence/$(date +%Y%m%d-%H%M%S)"}

require_git_head "$IDLC_ROOT" "$IDLC_COMMIT"
# PYTHON2_BIN is defined by the sourced common file.
# shellcheck disable=SC2153
require_executable "$PYTHON2_BIN"
require_command "$PYTHON3_BIN"
require_command cmp
require_command patch
require_command sha256sum
require_file "$FIXTURE_ROOT/vembyr-python3-audit.patch"
require_file "$FIXTURE_ROOT/parser.sha256"
require_file "$GRAMMAR"

python2_version=$("$PYTHON2_BIN" --version 2>&1)
python3_version=$("$PYTHON3_BIN" --version 2>&1)
[[ "$python2_version" == "Python $PYTHON2_ORACLE_VERSION" ]] ||
    die "unexpected Python 2 oracle: $python2_version"
[[ "$python3_version" == Python\ 3.* ]] ||
    die "Python 3 interpreter required, got: $python3_version"

actual_grammar_hash=$(sha256sum "$GRAMMAR" | awk '{print $1}')
[[ "$actual_grammar_hash" == "$IDLC_GRAMMAR_SHA256" ]] ||
    die "IDL grammar hash mismatch: $actual_grammar_hash"
[[ ! -e "$RUN_DIR" ]] || die "output already exists: $RUN_DIR"
mkdir -p "$RUN_DIR/python2" "$RUN_DIR/python3/vembyr" "$RUN_DIR/python3-output"
RUN_DIR=$(cd "$RUN_DIR" && pwd)

cp "$VEMBYR"/*.py "$RUN_DIR/python3/vembyr/"
(cd "$RUN_DIR/python3" && patch --ignore-whitespace --quiet -p1 < \
    "$FIXTURE_ROOT/vembyr-python3-audit.patch")

run_generator()
{
    local interpreter=$1
    local generator=$2
    local output_dir=$3

    (cd "$output_dir" && "$interpreter" "$generator" \
        --save="$output_dir/parser.h" --h "$GRAMMAR")
    (cd "$output_dir" && "$interpreter" "$generator" \
        --save="$output_dir/parser.cpp" --cpp "$GRAMMAR")
}

run_generator "$PYTHON2_BIN" "$VEMBYR/peg.py" "$RUN_DIR/python2"
run_generator "$PYTHON3_BIN" "$RUN_DIR/python3/vembyr/peg.py" "$RUN_DIR/python3-output"

for output in parser.h parser.cpp; do
    cmp -s "$RUN_DIR/python2/$output" "$RUN_DIR/python3-output/$output" ||
        die "Python 2/3 output differs: $output"
    expected=$(awk -v name="$output" '$2 == name {print $1}' \
        "$FIXTURE_ROOT/parser.sha256")
    actual=$(sha256sum "$RUN_DIR/python2/$output" | awk '{print $1}')
    [[ -n "$expected" && "$actual" == "$expected" ]] ||
        die "unexpected $output hash: $actual"
done

{
    printf 'idlc_commit=%s\n' "$IDLC_COMMIT"
    printf 'grammar_sha256=%s\n' "$actual_grammar_hash"
    printf 'python2=%s\n' "$python2_version"
    printf 'python3=%s\n' "$python3_version"
    (cd "$RUN_DIR/python2" && sha256sum parser.h parser.cpp)
    (cd "$RUN_DIR/python2" && wc -lc parser.h parser.cpp)
} > "$RUN_DIR/result.txt"

note "Python 2/3 parser outputs are byte-identical: $RUN_DIR/result.txt"
