#!/usr/bin/env bash
# Isolated tests for completions/ronq.bash. Uses a stub ronq on a temp PATH.

set -u

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
COMPLETION="$SCRIPT_DIR/../ronq.bash"
TMP_ROOT=$(mktemp -d "${TMPDIR:-/tmp}/ronq-bash-tests.XXXXXX") || exit 1
trap 'rm -rf "$TMP_ROOT"' EXIT INT TERM

STUB_DIR="$TMP_ROOT/bin"
MARKER="$TMP_ROOT/eval-marker"
mkdir -p "$STUB_DIR"

export RONQ_TEST_MARKER="$MARKER"

cat >"$STUB_DIR/ronq" <<'STUB'
#!/bin/sh
if [ "${1:-}" = "--list" ]; then
    printf '%s\n' 'dev' 'my app' 'weird $name' 'a*b' 'axb' "quo'te"
    printf '$(touch %s)\n' "$RONQ_TEST_MARKER"
    printf '`touch %s`\n' "$RONQ_TEST_MARKER"
    exit 0
fi
exit 2
STUB
chmod +x "$STUB_DIR/ronq"
PATH="$STUB_DIR:/usr/bin:/bin"
export PATH

# shellcheck source=../ronq.bash
. "$COMPLETION"

FAILURES=0

pass() {
    printf 'ok - %s\n' "$1"
}

fail() {
    printf 'not ok - %s\n' "$1" >&2
    FAILURES=$((FAILURES + 1))
}

assert_eq() {
    label=$1
    expected=$2
    actual=$3
    if [ "$actual" = "$expected" ]; then
        pass "$label"
    else
        fail "$label (expected [$expected], got [$actual])"
    fi
}

run_completion() {
    COMP_WORDS=("$@")
    COMP_CWORD=$(( ${#COMP_WORDS[@]} - 1 ))
    COMPREPLY=()
    _ronq_complete
    local item
    if (( ${#COMPREPLY[@]} > 0 )); then
        for item in "${COMPREPLY[@]}"; do
            printf '%s\n' "$item"
        done
    fi
}

expected_configs=$(
    printf '%s\n' 'dev' 'my app' 'weird $name' 'a*b' 'axb' "quo'te"
    printf '$(touch %s)\n' "$MARKER"
    printf '`touch %s`\n' "$MARKER"
)
expected_flags=$(printf '%s\n' --help --list --dry-run --strict --check --jobs --)

if complete -p ronq 2>/dev/null | grep -Fq -- '-F _ronq_complete'; then
    pass "completion is registered for ronq"
else
    fail "completion is not registered for ronq"
fi

assert_eq "completes config names from --list" "$expected_configs" "$(run_completion ronq "")"
assert_eq "prefix matches config with a space" "my app" "$(run_completion ronq my)"
assert_eq "preserves dollar in config name" 'weird $name' "$(run_completion ronq 'weird $')"
assert_eq "matches glob characters literally" 'a*b' "$(run_completion ronq 'a*')"
assert_eq "offers all options after -- prefix" "$expected_flags" "$(run_completion ronq --)"
assert_eq "offers all options after - prefix" "$expected_flags" "$(run_completion ronq -)"
assert_eq "filters --jobs option" "--jobs" "$(run_completion ronq --jo)"
assert_eq "filters --dry-run option" "--dry-run" "$(run_completion ronq --dry)"
assert_eq "no positional completion after first argument" "" "$(run_completion ronq dev "")"
assert_eq "offers options after first argument" "--dry-run" "$(run_completion ronq dev --dry)"
assert_eq "--jobs consumes the next word" "" "$(run_completion ronq --jobs "")"
assert_eq "completes configs after --jobs value" "$expected_configs" "$(run_completion ronq --jobs 4 "")"
assert_eq "does not offer options after --" "" "$(run_completion ronq -- --he)"
assert_eq "completes configs after --" "my app" "$(run_completion ronq -- my)"

if [ -e "$MARKER" ]; then
    fail "config names are not evaluated"
else
    pass "config names are not evaluated"
fi

if [ "$FAILURES" -ne 0 ]; then
    printf '\n%d bash completion test(s) failed\n' "$FAILURES" >&2
    exit 1
fi
printf '\nbash completion tests passed\n'
