#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck disable=SC1091
source "$SCRIPT_DIR/lib/common.sh"

require_command git
require_command hostname
require_command id

failures=0
SELF='scripts/check-repository-portability.sh'

report_matches()
{
    local label=$1
    local matches=$2

    [[ -z "$matches" ]] && return
    echo "FAIL  tracked files contain $label:" >&2
    echo "$matches" >&2
    failures=$((failures + 1))
}

grep_fixed()
{
    local needle=$1
    local matches

    [[ -n "$needle" ]] || return
    matches=$(git -C "$REPO_ROOT" grep -nIF -- "$needle" -- . ":!$SELF" || true)
    report_matches "host-specific value '$needle'" "$matches"
}

grep_identity()
{
    local needle=$1
    local matches

    [[ -n "$needle" ]] || return
    matches=$(git -C "$REPO_ROOT" grep -nIFw -- "$needle" -- . ":!$SELF" || true)
    report_matches "host identity '$needle'" "$matches"
}

local_path_pattern='(/home/[^/[:space:]]+|/data/[^/[:space:]]+/|/Users/[^/[:space:]]+|/mnt/[[:alpha:]]/Users/[^/[:space:]]+|[[:alpha:]]:\\Users\\[^\\[:space:]]+)'
path_matches=$(git -C "$REPO_ROOT" grep -nEI -- "$local_path_pattern" -- . ":!$SELF" || true)
report_matches "a hard-coded user/workspace path" "$path_matches"

grep_fixed "$REPO_ROOT"
grep_fixed "$WORKSPACE_ROOT"
grep_identity "$(id -un)"
grep_identity "$(hostname)"
grep_identity "$(git -C "$REPO_ROOT" config --get user.name || true)"
grep_identity "$(git -C "$REPO_ROOT" config --get user.email || true)"

if ((failures)); then
    die "$failures repository portability check(s) failed"
fi

note "tracked repository contains no detected host-specific paths or identity"
