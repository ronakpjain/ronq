#!/usr/bin/env zsh
# Isolated tests for completions/ronq.zsh. Uses a stub ronq on a temp PATH.

emulate -L zsh

SCRIPT_DIR=${0:A:h}
COMPLETION="${SCRIPT_DIR:h}/ronq.zsh"
TMP_ROOT=$(mktemp -d "${TMPDIR:-/tmp}/ronq-zsh-tests.XXXXXX") || exit 1
trap 'rm -rf "$TMP_ROOT"' EXIT INT TERM

STUB_DIR="$TMP_ROOT/bin"
MARKER="$TMP_ROOT/eval-marker"
mkdir -p "$STUB_DIR" "$TMP_ROOT/home" "$TMP_ROOT/zdot"

export RONQ_TEST_MARKER="$MARKER"
export HOME="$TMP_ROOT/home"
export ZDOTDIR="$TMP_ROOT/zdot"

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

source "$COMPLETION"

FAILURES=0

pass() {
    print -r -- "ok - $1"
}

fail() {
    print -u2 -r -- "not ok - $1"
    FAILURES=$((FAILURES + 1))
}

assert_eq() {
    local label=$1 expected=$2 actual=$3
    if [[ "$actual" == "$expected" ]]; then
        pass "$label"
    else
        fail "$label (expected [$expected], got [$actual])"
    fi
}

typeset -ga __ronq_captured

compadd() {
    __ronq_captured=()
    if [[ ${1:-} == -- ]]; then
        shift
    fi
    __ronq_captured+=("$@")
}

run_completion() {
    __ronq_captured=()
    words=("$@")
    CURRENT=${#words}
    _ronq
    local item
    if (( ${#__ronq_captured} > 0 )); then
        for item in "${__ronq_captured[@]}"; do
            print -r -- "$item"
        done
    fi
}

expected_configs=$(
    print -rl -- 'dev' 'my app' 'weird $name' 'a*b' 'axb' "quo'te"
    printf '$(touch %s)\n' "$MARKER"
    printf '`touch %s`\n' "$MARKER"
)
expected_flags=$(print -rl -- --help --list --dry-run --strict --check --jobs --)

if (( $+functions[_ronq] )); then
    pass "defines _ronq completion function"
else
    fail "does not define _ronq completion function"
fi

assert_eq "registered with compdef" "_ronq" "${_comps[ronq]:-}"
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

if [[ -e "$MARKER" ]]; then
    fail "config names are not evaluated"
else
    pass "config names are not evaluated"
fi

if (( FAILURES != 0 )); then
    printf '\n%d zsh completion test(s) failed\n' "$FAILURES" >&2
    exit 1
fi
printf '\nzsh completion tests passed\n'
