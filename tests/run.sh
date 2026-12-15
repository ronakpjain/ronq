#!/bin/sh
# End-to-end tests for the ronq binary. Runs each case in a temp directory so
# ronq.toml lookup in the current working directory stays isolated.

set -u

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
BIN="$ROOT/ronq"
TMP_ROOT=$(mktemp -d "${TMPDIR:-/tmp}/ronq-tests.XXXXXX") || exit 1
trap 'rm -rf "$TMP_ROOT"' EXIT INT TERM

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

assert_contains() {
    label=$1
    file=$2
    needle=$3
    if grep -Fq -- "$needle" "$file"; then
        pass "$label"
    else
        fail "$label (missing [$needle])"
        printf '--- %s ---\n' "$file" >&2
        cat "$file" >&2
    fi
}

strip_ansi() {
    perl -pe 's/\e\[[0-9;]*m//g' "$1"
}

if [ ! -x "$BIN" ]; then
    printf 'ronq binary not found at %s (run make first)\n' "$BIN" >&2
    exit 1
fi

# 1. Usage with no arguments.
"$BIN" >"$TMP_ROOT/out" 2>"$TMP_ROOT/err"
assert_eq "no args exits 1" 1 "$?"
assert_contains "no args prints usage" "$TMP_ROOT/err" "Usage:"

# 2. Single raw command: prefix, stdout and exit status.
CASE="$TMP_ROOT/raw"
mkdir -p "$CASE"
(
    cd "$CASE" || exit 1
    "$BIN" "echo hello"
) >"$TMP_ROOT/out" 2>"$TMP_ROOT/err"
assert_eq "raw command exits 0" 0 "$?"
strip_ansi "$TMP_ROOT/out" >"$TMP_ROOT/plain"
assert_contains "raw command prefixes output" "$TMP_ROOT/plain" "[echo hello] hello"

# 3. Multiple raw commands: both run, stdout and stderr are captured per command.
CASE="$TMP_ROOT/raw-multi"
mkdir -p "$CASE"
(
    cd "$CASE" || exit 1
    "$BIN" "echo alpha; echo aerr >&2" "echo beta"
) >"$TMP_ROOT/out" 2>"$TMP_ROOT/err"
assert_eq "multiple raw commands exit 0" 0 "$?"
strip_ansi "$TMP_ROOT/out" >"$TMP_ROOT/plain"
assert_contains "first raw command stdout" "$TMP_ROOT/plain" "[echo alpha; echo aerr >&2] alpha"
assert_contains "first raw command stderr" "$TMP_ROOT/plain" "[echo alpha; echo aerr >&2] aerr"
assert_contains "second raw command stdout" "$TMP_ROOT/plain" "[echo beta] beta"

# 4. Config mode: fg output unprefixed, bg output prefixed, exit code propagated.
CASE="$TMP_ROOT/config"
mkdir -p "$CASE"
cat >"$CASE/ronq.toml" <<'EOF'
# demo config
[configs.demo]
bg = ["echo bg-out; echo bg-err >&2"]
fg = "sleep 0.2; echo fg-out; exit 7"
EOF
(
    cd "$CASE" || exit 1
    "$BIN" demo
) >"$TMP_ROOT/out" 2>"$TMP_ROOT/err"
assert_eq "fg exit code propagated" 7 "$?"
strip_ansi "$TMP_ROOT/out" >"$TMP_ROOT/plain"
assert_contains "fg output is unprefixed" "$TMP_ROOT/plain" "fg-out"
if grep -Fq "[fg-out]" "$TMP_ROOT/plain"; then
    fail "fg output should not have a command prefix"
else
    pass "fg output has no command prefix"
fi
assert_contains "bg stdout is prefixed" "$TMP_ROOT/plain" "[bg:demo] bg-out"
assert_contains "bg stderr is prefixed" "$TMP_ROOT/plain" "[bg:demo] bg-err"

# 5. Multiple background commands get distinct suffixed labels.
CASE="$TMP_ROOT/config-multi-bg"
mkdir -p "$CASE"
cat >"$CASE/ronq.toml" <<'EOF'
[configs.multi]
bg = ["echo one", "sleep 0.05; echo two"]
fg = "sleep 0.3"
EOF
(
    cd "$CASE" || exit 1
    "$BIN" multi
) >"$TMP_ROOT/out" 2>"$TMP_ROOT/err"
assert_eq "multiple bg config exits 0" 0 "$?"
strip_ansi "$TMP_ROOT/out" >"$TMP_ROOT/plain"
assert_contains "first bg label" "$TMP_ROOT/plain" "[bg:multi#1] one"
assert_contains "second bg label" "$TMP_ROOT/plain" "[bg:multi#2] two"

# 6. Single argument matching a config name uses the config; otherwise raw.
CASE="$TMP_ROOT/selection"
mkdir -p "$CASE"
cat >"$CASE/ronq.toml" <<'EOF'
[configs.echo]
fg = "echo from-config"
EOF
(
    cd "$CASE" || exit 1
    "$BIN" echo
) >"$TMP_ROOT/out" 2>"$TMP_ROOT/err"
assert_eq "config name match exits 0" 0 "$?"
strip_ansi "$TMP_ROOT/out" >"$TMP_ROOT/plain"
assert_contains "config name match runs config" "$TMP_ROOT/plain" "from-config"
(
    cd "$CASE" || exit 1
    "$BIN" "echo raw"
) >"$TMP_ROOT/out" 2>"$TMP_ROOT/err"
assert_eq "unmatched single arg exits 0" 0 "$?"
strip_ansi "$TMP_ROOT/out" >"$TMP_ROOT/plain"
assert_contains "unmatched single arg runs raw command" "$TMP_ROOT/plain" "[echo raw] raw"

# 7. Unsupported config key is rejected with a line-numbered error.
CASE="$TMP_ROOT/bad-key"
mkdir -p "$CASE"
cat >"$CASE/ronq.toml" <<'EOF'
[configs.x]
fg = "true"
bad = 1
EOF
(
    cd "$CASE" || exit 1
    "$BIN" x
) >"$TMP_ROOT/out" 2>"$TMP_ROOT/err"
assert_eq "unsupported key exits 1" 1 "$?"
assert_contains "unsupported key reports line" "$TMP_ROOT/err" "ronq.toml:3: unsupported key 'bad'"

# 8. Config missing required fg is rejected.
CASE="$TMP_ROOT/missing-fg"
mkdir -p "$CASE"
cat >"$CASE/ronq.toml" <<'EOF'
[configs.x]
bg = "true"
EOF
(
    cd "$CASE" || exit 1
    "$BIN" x
) >"$TMP_ROOT/out" 2>"$TMP_ROOT/err"
assert_eq "missing fg exits 1" 1 "$?"
assert_contains "missing fg error names config" "$TMP_ROOT/err" "config 'x' is missing required non-empty 'fg'"

# 9. Background processes are terminated when the foreground exits.
CASE="$TMP_ROOT/cleanup"
mkdir -p "$CASE"
cat >"$CASE/ronq.toml" <<'EOF'
[configs.cleanup]
bg = "sleep 0.4; touch bg-survived"
fg = "sleep 0.1"
EOF
(
    cd "$CASE" || exit 1
    "$BIN" cleanup
) >"$TMP_ROOT/out" 2>"$TMP_ROOT/err"
assert_eq "cleanup config exits 0" 0 "$?"
sleep 0.6
if [ -e "$CASE/bg-survived" ]; then
    fail "background process should be terminated after fg exits"
else
    pass "background process terminated after fg exits"
fi

# 10. SIGTERM is forwarded to the foreground group and reflected in exit code.
CASE="$TMP_ROOT/signal"
mkdir -p "$CASE"
cat >"$CASE/ronq.toml" <<'EOF'
[configs.signal]
bg = "sleep 5"
fg = "sleep 5"
EOF
(
    cd "$CASE" || exit 1
    "$BIN" signal
) >"$TMP_ROOT/out" 2>"$TMP_ROOT/err" &
PID=$!
sleep 0.3
kill -TERM "$PID" 2>/dev/null
wait "$PID"
RC=$?
assert_eq "SIGTERM exits as 128+15" 143 "$RC"

if [ "$FAILURES" -ne 0 ]; then
    printf '\n%d test(s) failed\n' "$FAILURES" >&2
    exit 1
fi

printf '\nall tests passed\n'
