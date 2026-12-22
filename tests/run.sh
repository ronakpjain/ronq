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
        printf '%s\n' "--- $file ---" >&2
        cat "$file" >&2
    fi
}

assert_line() {
    label=$1
    file=$2
    expected=$3
    if grep -Fxq -- "$expected" "$file"; then
        pass "$label"
    else
        fail "$label (missing exact line [$expected])"
        printf '%s\n' "--- $file ---" >&2
        cat "$file" >&2
    fi
}

strip_ansi() {
    perl -pe 's/\e\[[0-9;]*m//g' "$1"
}

assert_colored_line() {
    label=$1
    file=$2
    code=$3
    cmd=$4
    word=$5
    needle=$(printf '\033[%sm[%s]\033[0m %s' "$code" "$cmd" "$word")
    if grep -Fq -- "$needle" "$file"; then
        pass "$label"
    else
        fail "$label (missing colored line for [$cmd] $word)"
        printf '%s\n' "--- $file ---" >&2
        cat "$file" >&2
    fi
}

# Poll for a marker file with a bounded number of 20ms sleeps.
wait_for_file() {
    file=$1
    max_tries=$2
    n=0
    while [ ! -e "$file" ] && [ "$n" -lt "$max_tries" ]; do
        sleep 0.02
        n=$((n + 1))
    done
    [ -e "$file" ]
}

# Poll until every process in a process group is gone, with a bounded wait.
wait_for_group_exit() {
    pgid=$1
    max_tries=$2
    n=0
    while kill -0 "-$pgid" 2>/dev/null && [ "$n" -lt "$max_tries" ]; do
        sleep 0.02
        n=$((n + 1))
    done
    ! kill -0 "-$pgid" 2>/dev/null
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

# 2b. NO_COLOR support: non-empty disables ronq ANSI prefixes; child bytes stay intact.
CASE="$TMP_ROOT/no-color"
mkdir -p "$CASE"
(
    cd "$CASE" || exit 1
    env NO_COLOR=1 "$BIN" "echo hello" "echo err >&2"
) >"$TMP_ROOT/out" 2>"$TMP_ROOT/err"
assert_eq "NO_COLOR raw command exits 0" 0 "$?"
assert_line "NO_COLOR prefix has no ANSI or reset" "$TMP_ROOT/out" "[echo hello] hello"
assert_line "NO_COLOR stderr prefix has no ANSI or reset" "$TMP_ROOT/out" "[echo err >&2] err"
if LC_ALL=C grep -q "$(printf '\033')" "$TMP_ROOT/out"; then
    fail "NO_COLOR output contains escape bytes"
else
    pass "NO_COLOR output contains no escape bytes"
fi

CASE="$TMP_ROOT/no-color-zero"
mkdir -p "$CASE"
(
    cd "$CASE" || exit 1
    env NO_COLOR=0 "$BIN" "echo zero"
) >"$TMP_ROOT/out" 2>"$TMP_ROOT/err"
assert_eq "NO_COLOR=0 still disables color" 0 "$?"
assert_line "NO_COLOR=0 prefix is plain" "$TMP_ROOT/out" "[echo zero] zero"
if LC_ALL=C grep -q "$(printf '\033')" "$TMP_ROOT/out"; then
    fail "NO_COLOR=0 output contains escape bytes"
else
    pass "NO_COLOR=0 output contains no escape bytes"
fi

CASE="$TMP_ROOT/no-color-child-bytes"
mkdir -p "$CASE"
CHILD_CMD="printf '\033[31mred\033[0m \377\n'"
printf '[%s] ' "$CHILD_CMD" >"$TMP_ROOT/expected"
printf '\033[31mred\033[0m \377\n' >>"$TMP_ROOT/expected"
(
    cd "$CASE" || exit 1
    env NO_COLOR=1 "$BIN" "$CHILD_CMD"
) >"$TMP_ROOT/out" 2>"$TMP_ROOT/err"
assert_eq "NO_COLOR child bytes exits 0" 0 "$?"
if cmp -s "$TMP_ROOT/expected" "$TMP_ROOT/out"; then
    pass "NO_COLOR preserves child ANSI and non-UTF-8 bytes"
else
    fail "NO_COLOR altered child bytes (expected $(od -An -tx1 "$TMP_ROOT/expected"), got $(od -An -tx1 "$TMP_ROOT/out"))"
fi

CASE="$TMP_ROOT/no-color-empty"
mkdir -p "$CASE"
printf '\033[32m[echo color]\033[0m color\n' >"$TMP_ROOT/expected"
(
    cd "$CASE" || exit 1
    env NO_COLOR= "$BIN" "echo color"
) >"$TMP_ROOT/out" 2>"$TMP_ROOT/err"
assert_eq "empty NO_COLOR raw command exits 0" 0 "$?"
if cmp -s "$TMP_ROOT/expected" "$TMP_ROOT/out"; then
    pass "empty NO_COLOR keeps colored prefix"
else
    fail "empty NO_COLOR lost colored prefix (expected $(od -An -tx1 "$TMP_ROOT/expected"), got $(od -An -tx1 "$TMP_ROOT/out"))"
fi

CASE="$TMP_ROOT/no-color-default"
mkdir -p "$CASE"
printf '\033[32m[echo default]\033[0m default\n' >"$TMP_ROOT/expected"
(
    cd "$CASE" || exit 1
    env -u NO_COLOR "$BIN" "echo default"
) >"$TMP_ROOT/out" 2>"$TMP_ROOT/err"
assert_eq "default raw command exits 0" 0 "$?"
if cmp -s "$TMP_ROOT/expected" "$TMP_ROOT/out"; then
    pass "default keeps colored prefix"
else
    fail "default lost colored prefix (expected $(od -An -tx1 "$TMP_ROOT/expected"), got $(od -An -tx1 "$TMP_ROOT/out"))"
fi

CASE="$TMP_ROOT/no-color-config"
mkdir -p "$CASE"
cat >"$CASE/ronq.toml" <<'EOF'
[configs.demo]
bg = "echo bg-out; touch bg-done"
fg = "i=0; while [ ! -e bg-done ] && [ $i -lt 100 ]; do sleep 0.02; i=$((i+1)); done; echo fg-out"
EOF
(
    cd "$CASE" || exit 1
    env NO_COLOR=1 "$BIN" demo
) >"$TMP_ROOT/out" 2>"$TMP_ROOT/err"
assert_eq "NO_COLOR config exits 0" 0 "$?"
assert_line "NO_COLOR config fg remains unprefixed" "$TMP_ROOT/out" "fg-out"
assert_line "NO_COLOR config bg prefix has no ANSI or reset" "$TMP_ROOT/out" "[bg:demo] bg-out"
if LC_ALL=C grep -q "$(printf '\033')" "$TMP_ROOT/out"; then
    fail "NO_COLOR config output contains escape bytes"
else
    pass "NO_COLOR config output contains no escape bytes"
fi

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
# The fg waits for bg's marker so bg output is never cut off by fg exiting early.
CASE="$TMP_ROOT/config"
mkdir -p "$CASE"
cat >"$CASE/ronq.toml" <<'EOF'
# demo config
[configs.demo]
bg = "echo bg-out; echo bg-err >&2; touch bg-done"
fg = "i=0; while [ ! -e bg-done ] && [ $i -lt 100 ]; do sleep 0.02; i=$((i+1)); done; echo fg-out; exit 7"
EOF
(
    cd "$CASE" || exit 1
    "$BIN" demo
) >"$TMP_ROOT/out" 2>"$TMP_ROOT/err"
assert_eq "fg exit code propagated" 7 "$?"
strip_ansi "$TMP_ROOT/out" >"$TMP_ROOT/plain"
assert_line "fg output is unprefixed exact line" "$TMP_ROOT/plain" "fg-out"
assert_contains "bg stdout is prefixed" "$TMP_ROOT/plain" "[bg:demo] bg-out"
assert_contains "bg stderr is prefixed" "$TMP_ROOT/plain" "[bg:demo] bg-err"

# 5. Multiple background commands get distinct suffixed labels. The fg waits for
# both bg markers instead of relying on a fixed sleep.
CASE="$TMP_ROOT/config-multi-bg"
mkdir -p "$CASE"
cat >"$CASE/ronq.toml" <<'EOF'
[configs.multi]
bg = ["echo one; touch bg1-done", "echo two; touch bg2-done"]
fg = "i=0; while [ $i -lt 100 ]; do [ -e bg1-done ] && [ -e bg2-done ] && break; sleep 0.02; i=$((i+1)); done"
EOF
(
    cd "$CASE" || exit 1
    "$BIN" multi
) >"$TMP_ROOT/out" 2>"$TMP_ROOT/err"
assert_eq "multiple bg config exits 0" 0 "$?"
strip_ansi "$TMP_ROOT/out" >"$TMP_ROOT/plain"
assert_contains "first bg label" "$TMP_ROOT/plain" "[bg:multi#1] one"
assert_contains "second bg label" "$TMP_ROOT/plain" "[bg:multi#2] two"

# 5b. bg_names overrides the default background labels. The fg waits for both
# bg markers instead of relying on a fixed sleep.
CASE="$TMP_ROOT/config-bg-names"
mkdir -p "$CASE"
cat >"$CASE/ronq.toml" <<'EOF'
[configs.labels]
bg = ["echo api-out; touch api-done", "echo web-out; touch web-done"]
bg_names = ["api", "web"]
fg = "i=0; while [ $i -lt 100 ]; do [ -e api-done ] && [ -e web-done ] && break; sleep 0.02; i=$((i+1)); done"
EOF
(
    cd "$CASE" || exit 1
    "$BIN" labels
) >"$TMP_ROOT/out" 2>"$TMP_ROOT/err"
assert_eq "bg_names config exits 0" 0 "$?"
strip_ansi "$TMP_ROOT/out" >"$TMP_ROOT/plain"
assert_contains "first named bg label" "$TMP_ROOT/plain" "[bg:api] api-out"
assert_contains "second named bg label" "$TMP_ROOT/plain" "[bg:web] web-out"

# 5c. Duplicate bg_names labels are rejected.
CASE="$TMP_ROOT/config-bg-names-duplicate"
mkdir -p "$CASE"
cat >"$CASE/ronq.toml" <<'EOF'
[configs.bad]
bg = ["true", "true"]
bg_names = ["api", "api"]
fg = "true"
EOF
(
    cd "$CASE" || exit 1
    "$BIN" bad
) >"$TMP_ROOT/out" 2>"$TMP_ROOT/err"
assert_eq "duplicate bg_names exits 1" 1 "$?"
assert_contains "duplicate bg_names reports label" "$TMP_ROOT/err" "config 'bad' has duplicate 'bg_names' label 'api'"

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

# 9. Background process groups are terminated when the foreground exits. The fg
# waits for the bg to start; the bg would touch bg-survived after 3s if it kept
# running, leaving enough time to detect a leaked group without a sleep race.
CASE="$TMP_ROOT/cleanup"
mkdir -p "$CASE"
cat >"$CASE/ronq.toml" <<'EOF'
[configs.cleanup]
bg = "echo $$ > bg.pid; touch bg-started; sleep 3; touch bg-survived"
fg = "i=0; while [ ! -e bg-started ] && [ $i -lt 100 ]; do sleep 0.02; i=$((i+1)); done"
EOF
(
    cd "$CASE" || exit 1
    "$BIN" cleanup
) >"$TMP_ROOT/out" 2>"$TMP_ROOT/err"
assert_eq "cleanup config exits 0" 0 "$?"
BG_PID=$(cat "$CASE/bg.pid" 2>/dev/null)
if [ -z "$BG_PID" ]; then
    fail "background process did not write its pid"
else
    if wait_for_group_exit "$BG_PID" 150; then
        pass "background process group terminated after fg exits"
    else
        fail "background process group still alive after fg exits"
        kill -KILL "-$BG_PID" 2>/dev/null || true
    fi
    if [ -e "$CASE/bg-survived" ]; then
        fail "background command kept running after fg exits"
    else
        pass "background command did not run past fg exit"
    fi
fi

# 10. SIGTERM sent to ronq is forwarded to the foreground process group. The
# subshell execs ronq so the signaled pid is ronq itself, not a wrapper shell.
# Wait for the foreground to write a readiness marker, then require the fg trap
# to touch a marker and re-raise TERM (so ronq reports 128+15).
CASE="$TMP_ROOT/signal"
mkdir -p "$CASE"
cat >"$CASE/ronq.toml" <<'EOF'
[configs.signal]
bg = "sleep 5"
fg = "trap 'touch fg-sigterm; trap - TERM; kill -TERM $$' TERM; echo ready > fg-ready; n=0; while [ $n -lt 200 ]; do sleep 0.02; n=$((n+1)); done; exit 99"
EOF
(
    cd "$CASE" || exit 1
    exec "$BIN" signal
) >"$TMP_ROOT/out" 2>"$TMP_ROOT/err" &
PID=$!
if ! wait_for_file "$CASE/fg-ready" 150; then
    kill -KILL "$PID" 2>/dev/null || true
    wait "$PID" 2>/dev/null || true
    fail "signal foreground did not become ready"
else
    pass "signal foreground ready"
    kill -TERM "$PID" 2>/dev/null || true
    wait "$PID"
    RC=$?
    assert_eq "SIGTERM exits as 128+15" 143 "$RC"
    if [ -e "$CASE/fg-sigterm" ]; then
        pass "SIGTERM reached foreground trap"
    else
        fail "foreground trap marker missing"
    fi
fi

# 11. --help prints usage on stdout and exits 0.
CASE="$TMP_ROOT/help"
mkdir -p "$CASE"
(
    cd "$CASE" || exit 1
    "$BIN" --help
) >"$TMP_ROOT/out" 2>"$TMP_ROOT/err"
assert_eq "--help exits 0" 0 "$?"
assert_contains "--help prints usage on stdout" "$TMP_ROOT/out" "Usage:"
assert_contains "--help documents list" "$TMP_ROOT/out" "--list"

# 12. --list prints sorted config names one per line.
CASE="$TMP_ROOT/list"
mkdir -p "$CASE"
cat >"$CASE/ronq.toml" <<'EOF'
[configs.zeta]
fg = "true"
[configs.alpha]
fg = "true"
[configs.middle]
fg = "true"
EOF
(
    cd "$CASE" || exit 1
    "$BIN" --list
) >"$TMP_ROOT/out" 2>"$TMP_ROOT/err"
assert_eq "--list exits 0" 0 "$?"
printf 'alpha\nmiddle\nzeta\n' >"$TMP_ROOT/expected"
if cmp -s "$TMP_ROOT/expected" "$TMP_ROOT/out"; then
    pass "--list prints sorted config names one per line"
else
    fail "--list output mismatch"
    cat "$TMP_ROOT/out" >&2
fi

# 13. --list errors for missing and invalid config files.
CASE="$TMP_ROOT/list-missing"
mkdir -p "$CASE"
(
    cd "$CASE" || exit 1
    "$BIN" --list
) >"$TMP_ROOT/out" 2>"$TMP_ROOT/err"
assert_eq "--list missing config exits 1" 1 "$?"
assert_contains "--list missing config reports error" "$TMP_ROOT/err" "Error: Failed to read ronq.toml"
CASE="$TMP_ROOT/list-invalid"
mkdir -p "$CASE"
cat >"$CASE/ronq.toml" <<'EOF'
[bad]
fg = "true"
EOF
(
    cd "$CASE" || exit 1
    "$BIN" --list
) >"$TMP_ROOT/out" 2>"$TMP_ROOT/err"
assert_eq "--list invalid config exits 1" 1 "$?"
assert_contains "--list invalid config reports line" "$TMP_ROOT/err" "ronq.toml:1: unsupported section [bad]"

# 14. -- is a literal raw escape: matching config names and flags stay raw.
CASE="$TMP_ROOT/literal"
mkdir -p "$CASE"
cat >"$CASE/ronq.toml" <<'EOF'
[configs.true]
fg = "echo from-config"
EOF
(
    cd "$CASE" || exit 1
    "$BIN" -- true
) >"$TMP_ROOT/out" 2>"$TMP_ROOT/err"
assert_eq "-- literal raw command exits 0" 0 "$?"
if grep -Fq "from-config" "$TMP_ROOT/out"; then
    fail "-- literal accidentally ran matching config"
else
    pass "-- literal bypasses matching config"
fi
(
    cd "$CASE" || exit 1
    "$BIN" -- "--list"
) >"$TMP_ROOT/out" 2>"$TMP_ROOT/err"
assert_eq "-- literal flag-like raw command exits 0" 0 "$?"
strip_ansi "$TMP_ROOT/out" >"$TMP_ROOT/plain"
assert_contains "-- literal keeps --list as raw command" "$TMP_ROOT/plain" "[--list]"
if grep -Fq "Options (recognized" "$TMP_ROOT/out"; then
    fail "-- literal triggered help"
else
    pass "-- literal did not trigger help"
fi

# 15. --dry-run previews raw commands without spawning them.
CASE="$TMP_ROOT/dry-raw"
mkdir -p "$CASE"
(
    cd "$CASE" || exit 1
    "$BIN" --dry-run "touch raw-marker" "echo second"
) >"$TMP_ROOT/out" 2>"$TMP_ROOT/err"
assert_eq "--dry-run raw exits 0" 0 "$?"
printf 'raw: touch raw-marker\nraw: echo second\n' >"$TMP_ROOT/expected"
if cmp -s "$TMP_ROOT/expected" "$TMP_ROOT/out"; then
    pass "--dry-run labels raw commands"
else
    fail "--dry-run raw preview mismatch"
    cat "$TMP_ROOT/out" >&2
fi
if [ -e "$CASE/raw-marker" ]; then
    fail "--dry-run spawned a raw command"
else
    pass "--dry-run did not spawn raw commands"
fi

# 16. --dry-run previews fg and bg config commands without spawning them.
CASE="$TMP_ROOT/dry-config"
mkdir -p "$CASE"
cat >"$CASE/ronq.toml" <<'EOF'
[configs.demo]
bg = ["touch bg1-marker", "touch bg2-marker"]
fg = "touch fg-marker"
EOF
(
    cd "$CASE" || exit 1
    "$BIN" --dry-run demo
) >"$TMP_ROOT/out" 2>"$TMP_ROOT/err"
assert_eq "--dry-run config exits 0" 0 "$?"
printf 'fg: touch fg-marker\nbg: touch bg1-marker\nbg: touch bg2-marker\n' >"$TMP_ROOT/expected"
if cmp -s "$TMP_ROOT/expected" "$TMP_ROOT/out"; then
    pass "--dry-run labels fg and bg config commands"
else
    fail "--dry-run config preview mismatch"
    cat "$TMP_ROOT/out" >&2
fi
if [ -e "$CASE/fg-marker" ] || [ -e "$CASE/bg1-marker" ] || [ -e "$CASE/bg2-marker" ]; then
    fail "--dry-run spawned a config command"
else
    pass "--dry-run did not spawn config commands"
fi

# 17. --dry-run -- keeps literal raw operands and rejects missing operands.
CASE="$TMP_ROOT/dry-literal"
mkdir -p "$CASE"
cat >"$CASE/ronq.toml" <<'EOF'
[configs.true]
fg = "touch config-marker"
EOF
(
    cd "$CASE" || exit 1
    "$BIN" --dry-run -- true
) >"$TMP_ROOT/out" 2>"$TMP_ROOT/err"
assert_eq "--dry-run -- literal exits 0" 0 "$?"
printf 'raw: true\n' >"$TMP_ROOT/expected"
if cmp -s "$TMP_ROOT/expected" "$TMP_ROOT/out"; then
    pass "--dry-run -- previews literal raw commands"
else
    fail "--dry-run -- literal preview mismatch"
    cat "$TMP_ROOT/out" >&2
fi
if [ -e "$CASE/config-marker" ]; then
    fail "--dry-run -- ran matching config"
else
    pass "--dry-run -- bypassed matching config"
fi
(
    cd "$CASE" || exit 1
    "$BIN" --dry-run
) >"$TMP_ROOT/out" 2>"$TMP_ROOT/err"
assert_eq "--dry-run missing operands exits 1" 1 "$?"
assert_contains "--dry-run missing operands reports error" "$TMP_ROOT/err" "Error: missing arguments"
(
    cd "$CASE" || exit 1
    "$BIN" --dry-run --
) >"$TMP_ROOT/out" 2>"$TMP_ROOT/err"
assert_eq "--dry-run -- missing operands exits 1" 1 "$?"
assert_contains "--dry-run -- missing operands reports error" "$TMP_ROOT/err" "Error: missing arguments"
(
    cd "$CASE" || exit 1
    "$BIN" --list --dry-run
) >"$TMP_ROOT/out" 2>"$TMP_ROOT/err"
assert_eq "--list with --dry-run exits 1" 1 "$?"
assert_contains "--list with --dry-run reports conflict" "$TMP_ROOT/err" "--list cannot be combined with --dry-run"

# 18. Default raw mode preserves legacy behavior: failures are ignored and exit is 0.
CASE="$TMP_ROOT/strict-legacy"
mkdir -p "$CASE"
(
    cd "$CASE" || exit 1
    "$BIN" "exit 7" "echo legacy-ok"
) >"$TMP_ROOT/out" 2>"$TMP_ROOT/err"
assert_eq "legacy raw failure exits 0" 0 "$?"
strip_ansi "$TMP_ROOT/out" >"$TMP_ROOT/plain"
assert_contains "legacy raw still runs other commands" "$TMP_ROOT/plain" "legacy-ok"

# 19. --strict succeeds only when every raw command succeeds.
CASE="$TMP_ROOT/strict"
mkdir -p "$CASE"
(
    cd "$CASE" || exit 1
    "$BIN" --strict "echo strict-ok" "echo strict-second"
) >"$TMP_ROOT/out" 2>"$TMP_ROOT/err"
assert_eq "--strict all success exits 0" 0 "$?"
strip_ansi "$TMP_ROOT/out" >"$TMP_ROOT/plain"
assert_contains "--strict runs first command" "$TMP_ROOT/plain" "strict-ok"
assert_contains "--strict runs second command" "$TMP_ROOT/plain" "strict-second"

# 20. --strict waits for all commands despite failure and exits nonzero.
CASE="$TMP_ROOT/strict-fail"
mkdir -p "$CASE"
(
    cd "$CASE" || exit 1
    "$BIN" --strict "exit 7" "sleep 0.1; echo strict-waited"
) >"$TMP_ROOT/out" 2>"$TMP_ROOT/err"
assert_eq "--strict nonzero exits 1" 1 "$?"
strip_ansi "$TMP_ROOT/out" >"$TMP_ROOT/plain"
assert_contains "--strict waited for remaining command" "$TMP_ROOT/plain" "strict-waited"

# 21. --strict counts signaled commands as failures.
CASE="$TMP_ROOT/strict-signal"
mkdir -p "$CASE"
(
    cd "$CASE" || exit 1
    "$BIN" --strict 'kill -TERM $$'
) >"$TMP_ROOT/out" 2>"$TMP_ROOT/err"
assert_eq "--strict signaled command exits 1" 1 "$?"

# 22. --strict is raw-only; config mode is rejected without spawning.
CASE="$TMP_ROOT/strict-config"
mkdir -p "$CASE"
cat >"$CASE/ronq.toml" <<'EOF'
[configs.demo]
fg = "touch strict-config-marker"
EOF
(
    cd "$CASE" || exit 1
    "$BIN" --strict demo
) >"$TMP_ROOT/out" 2>"$TMP_ROOT/err"
assert_eq "--strict config exits 1" 1 "$?"
assert_contains "--strict config reports raw-only" "$TMP_ROOT/err" "--strict is only supported for raw commands"
if [ -e "$CASE/strict-config-marker" ]; then
    fail "--strict config spawned a command"
else
    pass "--strict config did not spawn commands"
fi
(
    cd "$CASE" || exit 1
    "$BIN" --strict -- true
) >"$TMP_ROOT/out" 2>"$TMP_ROOT/err"
assert_eq "--strict -- literal raw command exits 0" 0 "$?"
if [ -e "$CASE/strict-config-marker" ]; then
    fail "--strict -- ran matching config"
else
    pass "--strict -- bypassed matching config"
fi

# 23. --strict with --dry-run only previews; missing operands and list conflicts error.
(
    cd "$CASE" || exit 1
    "$BIN" --strict --dry-run "touch strict-dry-marker"
) >"$TMP_ROOT/out" 2>"$TMP_ROOT/err"
assert_eq "--strict --dry-run exits 0" 0 "$?"
printf 'raw: touch strict-dry-marker\n' >"$TMP_ROOT/expected"
if cmp -s "$TMP_ROOT/expected" "$TMP_ROOT/out"; then
    pass "--strict --dry-run previews raw command"
else
    fail "--strict --dry-run preview mismatch"
    cat "$TMP_ROOT/out" >&2
fi
if [ -e "$CASE/strict-dry-marker" ]; then
    fail "--strict --dry-run spawned a command"
else
    pass "--strict --dry-run did not spawn"
fi
(
    cd "$CASE" || exit 1
    "$BIN" --strict
) >"$TMP_ROOT/out" 2>"$TMP_ROOT/err"
assert_eq "--strict missing operands exits 1" 1 "$?"
assert_contains "--strict missing operands reports error" "$TMP_ROOT/err" "Error: missing arguments"
(
    cd "$CASE" || exit 1
    "$BIN" --list --strict
) >"$TMP_ROOT/out" 2>"$TMP_ROOT/err"
assert_eq "--list with --strict exits 1" 1 "$?"
assert_contains "--list with --strict reports conflict" "$TMP_ROOT/err" "--list cannot be combined with --strict"

# 24. Flag-looking arguments after the first operand stay literal operands.
(
    cd "$CASE" || exit 1
    "$BIN" --dry-run "echo hi" --strict
) >"$TMP_ROOT/out" 2>"$TMP_ROOT/err"
assert_eq "--dry-run preserves trailing flag-like operand" 0 "$?"
printf 'raw: echo hi\nraw: --strict\n' >"$TMP_ROOT/expected"
if cmp -s "$TMP_ROOT/expected" "$TMP_ROOT/out"; then
    pass "trailing --strict stays literal operand"
else
    fail "trailing --strict was parsed as option"
    cat "$TMP_ROOT/out" >&2
fi

# 11. --check validates a config without executing commands.
CASE="$TMP_ROOT/check-valid"
mkdir -p "$CASE"
cat >"$CASE/ronq.toml" <<'EOF'
[configs.one]
fg = "touch fg-ran"
[configs.two]
bg = "touch bg-ran"
fg = "touch fg2-ran"
EOF
(
    cd "$CASE" || exit 1
    "$BIN" --check
) >"$TMP_ROOT/out" 2>"$TMP_ROOT/err"
assert_eq "--check valid exits 0" 0 "$?"
assert_contains "--check reports config count" "$TMP_ROOT/out" "ronq.toml: 2 configs valid"
if [ -e "$CASE/fg-ran" ] || [ -e "$CASE/bg-ran" ] || [ -e "$CASE/fg2-ran" ]; then
    fail "--check executed configured commands"
else
    pass "--check does not execute configured commands"
fi

# 12. --check reports missing config.
CASE="$TMP_ROOT/check-missing"
mkdir -p "$CASE"
(
    cd "$CASE" || exit 1
    "$BIN" --check
) >"$TMP_ROOT/out" 2>"$TMP_ROOT/err"
assert_eq "--check missing exits 1" 1 "$?"
assert_contains "--check missing reports error" "$TMP_ROOT/err" "Error: ronq.toml not found"

# 13. --check reports invalid config without executing commands.
CASE="$TMP_ROOT/check-invalid"
mkdir -p "$CASE"
cat >"$CASE/ronq.toml" <<'EOF'
[configs.x]
fg = "touch fg-ran"
bad = 1
EOF
(
    cd "$CASE" || exit 1
    "$BIN" --check
) >"$TMP_ROOT/out" 2>"$TMP_ROOT/err"
assert_eq "--check invalid exits 1" 1 "$?"
assert_contains "--check invalid reports line" "$TMP_ROOT/err" "ronq.toml:3: unsupported key 'bad'"
if [ -e "$CASE/fg-ran" ]; then
    fail "--check invalid executed configured commands"
else
    pass "--check invalid does not execute configured commands"
fi

# 14. --init creates a minimal starter config that passes --check.
CASE="$TMP_ROOT/init-create"
mkdir -p "$CASE"
(
    cd "$CASE" || exit 1
    "$BIN" --init
) >"$TMP_ROOT/out" 2>"$TMP_ROOT/err"
assert_eq "--init create exits 0" 0 "$?"
assert_contains "--init reports created file" "$TMP_ROOT/out" "Created ronq.toml"
if grep -Fq "hello" "$TMP_ROOT/out" "$TMP_ROOT/err"; then
    fail "--init executed configured command"
else
    pass "--init does not execute configured commands"
fi
(
    cd "$CASE" || exit 1
    "$BIN" --check
) >"$TMP_ROOT/out" 2>"$TMP_ROOT/err"
assert_eq "--init starter passes --check" 0 "$?"
assert_contains "--init starter has one config" "$TMP_ROOT/out" "ronq.toml: 1 config valid"

# 15. --init refuses to overwrite an existing file.
CASE="$TMP_ROOT/init-existing"
mkdir -p "$CASE"
printf 'keep = "me"\n' >"$CASE/ronq.toml"
(
    cd "$CASE" || exit 1
    "$BIN" --init
) >"$TMP_ROOT/out" 2>"$TMP_ROOT/err"
assert_eq "--init existing exits 1" 1 "$?"
assert_contains "--init existing reports refusal" "$TMP_ROOT/err" "already exists"
assert_eq "--init existing content unchanged" 'keep = "me"' "$(cat "$CASE/ronq.toml")"

# 16. --init never follows or overwrites a symlink, including a dangling one.
CASE="$TMP_ROOT/init-symlink"
mkdir -p "$CASE"
printf 'target-content\n' >"$CASE/target.toml"
ln -s target.toml "$CASE/ronq.toml"
(
    cd "$CASE" || exit 1
    "$BIN" --init
) >"$TMP_ROOT/out" 2>"$TMP_ROOT/err"
assert_eq "--init symlink exits 1" 1 "$?"
assert_contains "--init symlink reports refusal" "$TMP_ROOT/err" "already exists"
if [ -L "$CASE/ronq.toml" ]; then
    pass "--init symlink preserved"
else
    fail "--init symlink was replaced"
fi
assert_eq "--init symlink target unchanged" "target-content" "$(cat "$CASE/target.toml")"

CASE="$TMP_ROOT/init-dangling-symlink"
mkdir -p "$CASE"
ln -s missing-target.toml "$CASE/ronq.toml"
(
    cd "$CASE" || exit 1
    "$BIN" --init
) >"$TMP_ROOT/out" 2>"$TMP_ROOT/err"
assert_eq "--init dangling symlink exits 1" 1 "$?"
assert_contains "--init dangling symlink reports refusal" "$TMP_ROOT/err" "already exists"
if [ -L "$CASE/ronq.toml" ] && [ ! -e "$CASE/missing-target.toml" ]; then
    pass "--init dangling symlink not followed"
else
    fail "--init dangling symlink was followed or replaced"
fi

# 11. Per-config cwd applies natively to fg and bg, including paths with spaces
# and shell metacharacters. A shell-interpolated cd would execute $(touch ...).
CASE="$TMP_ROOT/config-cwd"
mkdir -p "$CASE"
WORK="$CASE/work dir with spaces \$(touch injected)"
mkdir -p "$WORK"
cat >"$CASE/ronq.toml" <<'EOF'
[configs.cwd]
cwd = "work dir with spaces $(touch injected)"
bg = "pwd -P > bg-pwd.txt; touch bg-ready"
fg = "i=0; while [ ! -e bg-ready ] && [ $i -lt 100 ]; do sleep 0.02; i=$((i+1)); done; pwd -P > fg-pwd.txt; exit 7"
EOF
(
    cd "$CASE" || exit 1
    "$BIN" cwd
) >"$TMP_ROOT/out" 2>"$TMP_ROOT/err"
assert_eq "cwd config preserves fg exit code" 7 "$?"
EXPECTED_CWD=$(cd "$WORK" && pwd -P)
assert_eq "fg runs in config cwd" "$EXPECTED_CWD" "$(cat "$WORK/fg-pwd.txt" 2>/dev/null)"
assert_eq "bg runs in config cwd" "$EXPECTED_CWD" "$(cat "$WORK/bg-pwd.txt" 2>/dev/null)"
if [ -e "$CASE/injected" ] || [ -e "$WORK/injected" ]; then
    fail "cwd path was interpolated into the shell"
else
    pass "cwd path is not interpolated into the shell"
fi

# 12. Invalid cwd fails both background and foreground startup without running
# the config's commands.
CASE="$TMP_ROOT/cwd-invalid"
mkdir -p "$CASE"
cat >"$CASE/ronq.toml" <<'EOF'
[configs.bad-bg]
cwd = "missing dir"
bg = "touch bg-ran"
fg = "touch fg-ran"

[configs.bad-fg]
cwd = "missing dir"
fg = "touch fg-ran"
EOF
(
    cd "$CASE" || exit 1
    "$BIN" bad-bg
) >"$TMP_ROOT/out" 2>"$TMP_ROOT/err"
assert_eq "invalid bg cwd exits 1" 1 "$?"
assert_contains "invalid bg cwd reports start error" "$TMP_ROOT/err" "Failed to start bg command 1"
if [ -e "$CASE/bg-ran" ] || [ -e "$CASE/fg-ran" ]; then
    fail "invalid bg cwd still ran a command"
else
    pass "invalid bg cwd ran no command"
fi
(
    cd "$CASE" || exit 1
    "$BIN" bad-fg
) >"$TMP_ROOT/out" 2>"$TMP_ROOT/err"
assert_eq "invalid fg cwd exits 1" 1 "$?"
assert_contains "invalid fg cwd reports start error" "$TMP_ROOT/err" "Failed to start fg command"
if [ -e "$CASE/fg-ran" ]; then
    fail "invalid fg cwd still ran the foreground command"
else
    pass "invalid fg cwd ran no command"
fi

# 13. Signal forwarding still works when the config uses cwd: TERM reaches the
# foreground trap and ronq exits 128+15.
CASE="$TMP_ROOT/cwd-signal"
mkdir -p "$CASE/signal dir"
cat >"$CASE/ronq.toml" <<'EOF'
[configs.signal-cwd]
cwd = "signal dir"
bg = "sleep 5"
fg = "trap 'touch fg-sigterm; trap - TERM; kill -TERM $$' TERM; echo ready > fg-ready; n=0; while [ $n -lt 200 ]; do sleep 0.02; n=$((n+1)); done; exit 99"
EOF
(
    cd "$CASE" || exit 1
    exec "$BIN" signal-cwd
) >"$TMP_ROOT/out" 2>"$TMP_ROOT/err" &
PID=$!
if ! wait_for_file "$CASE/signal dir/fg-ready" 150; then
    kill -KILL "$PID" 2>/dev/null || true
    wait "$PID" 2>/dev/null || true
    fail "cwd signal foreground did not become ready"
else
    pass "cwd signal foreground ready"
    kill -TERM "$PID" 2>/dev/null || true
    wait "$PID"
    RC=$?
    assert_eq "cwd SIGTERM exits as 128+15" 143 "$RC"
    if [ -e "$CASE/signal dir/fg-sigterm" ]; then
        pass "cwd SIGTERM reached foreground trap"
    else
        fail "cwd foreground trap marker missing"
    fi
fi

# 25. --jobs limits concurrent raw commands, refills freed slots promptly, and
# keeps each command's original palette color and launch order.
CASE="$TMP_ROOT/raw-jobs"
mkdir -p "$CASE"
CMD1='touch s1; i=0; while [ ! -e r1 ] && [ $i -lt 300 ]; do sleep 0.02; i=$((i+1)); done; echo one'
CMD2='touch s2; i=0; while [ ! -e r2 ] && [ $i -lt 300 ]; do sleep 0.02; i=$((i+1)); done; echo two'
CMD3='touch s3; i=0; while [ ! -e r3 ] && [ $i -lt 300 ]; do sleep 0.02; i=$((i+1)); done; echo three'
CMD4='touch s4; i=0; while [ ! -e r4 ] && [ $i -lt 300 ]; do sleep 0.02; i=$((i+1)); done; echo four'
(
    cd "$CASE" || exit 1
    exec env -u NO_COLOR "$BIN" --jobs 2 "$CMD1" "$CMD2" "$CMD3" "$CMD4"
) >"$CASE/out" 2>"$CASE/err" &
JOBS_PID=$!
if wait_for_file "$CASE/s1" 150 && wait_for_file "$CASE/s2" 150; then
    pass "--jobs starts up to two commands"
    sleep 0.05
    if [ ! -e "$CASE/s3" ] && [ ! -e "$CASE/s4" ]; then
        pass "--jobs does not exceed the limit"
    else
        fail "--jobs launched more than two commands"
    fi
    touch "$CASE/r1"
    if wait_for_file "$CASE/s3" 150; then
        pass "--jobs refills a freed slot promptly"
    else
        fail "--jobs did not refill a freed slot promptly"
    fi
    sleep 0.05
    if [ -e "$CASE/s4" ]; then
        fail "--jobs launched fourth command before second slot freed"
    else
        pass "--jobs keeps remaining command queued"
    fi
    touch "$CASE/r2"
    if wait_for_file "$CASE/s4" 150; then
        pass "--jobs launches next queued command after second slot frees"
    else
        fail "--jobs did not launch fourth command after second slot freed"
    fi
    touch "$CASE/r3" "$CASE/r4"
    wait "$JOBS_PID"
    assert_eq "--jobs run exits 0" 0 "$?"
    assert_colored_line "--jobs retains first command color" "$CASE/out" 32 "$CMD1" one
    assert_colored_line "--jobs retains second command color" "$CASE/out" 36 "$CMD2" two
    assert_colored_line "--jobs retains third command color" "$CASE/out" 33 "$CMD3" three
    assert_colored_line "--jobs retains fourth command color" "$CASE/out" 35 "$CMD4" four
    assert_eq "--jobs run writes no stderr" "" "$(cat "$CASE/err")"
else
    kill -KILL "$JOBS_PID" 2>/dev/null || true
    wait "$JOBS_PID" 2>/dev/null || true
    fail "--jobs did not start initial commands"
fi

# 26. --jobs drives both legacy and --strict raw modes, including combined flags.
CASE="$TMP_ROOT/jobs-strict"
mkdir -p "$CASE"
(
    cd "$CASE" || exit 1
    "$BIN" --strict --jobs 1 false true
) >"$TMP_ROOT/out" 2>"$TMP_ROOT/err"
assert_eq "--strict --jobs 1 false true exits 1" 1 "$?"
(
    cd "$CASE" || exit 1
    "$BIN" --strict --jobs 1 "exit 7" "touch strict-jobs-after"
) >"$TMP_ROOT/out" 2>"$TMP_ROOT/err"
assert_eq "--strict --jobs waits for remaining command" 1 "$?"
if [ -e "$CASE/strict-jobs-after" ]; then
    pass "--strict --jobs runs queued command after failure"
else
    fail "--strict --jobs skipped queued command"
fi
(
    cd "$CASE" || exit 1
    "$BIN" --jobs 1 --strict "echo strict-one" "echo strict-two"
) >"$TMP_ROOT/out" 2>"$TMP_ROOT/err"
assert_eq "--jobs before --strict exits 0 on success" 0 "$?"
strip_ansi "$TMP_ROOT/out" >"$TMP_ROOT/plain"
assert_contains "--jobs --strict runs first" "$TMP_ROOT/plain" "strict-one"
assert_contains "--jobs --strict runs second" "$TMP_ROOT/plain" "strict-two"
(
    cd "$CASE" || exit 1
    "$BIN" --jobs 1 false true
) >"$TMP_ROOT/out" 2>"$TMP_ROOT/err"
assert_eq "legacy --jobs ignores nonzero exits" 0 "$?"

# 27. --jobs combines with --dry-run without spawning and with -- literal commands.
CASE="$TMP_ROOT/jobs-dry-literal"
mkdir -p "$CASE"
cat >"$CASE/ronq.toml" <<'EOF'
[configs.true]
fg = "touch jobs-config-marker"
[configs.demo]
bg = "touch jobs-bg-marker"
fg = "touch jobs-fg-marker"
EOF
(
    cd "$CASE" || exit 1
    "$BIN" --dry-run --jobs 1 "touch jobs-dry-marker"
) >"$TMP_ROOT/out" 2>"$TMP_ROOT/err"
assert_eq "--dry-run --jobs exits 0" 0 "$?"
printf 'raw: touch jobs-dry-marker\n' >"$TMP_ROOT/expected"
if cmp -s "$TMP_ROOT/expected" "$TMP_ROOT/out"; then
    pass "--dry-run --jobs previews without spawning"
else
    fail "--dry-run --jobs preview mismatch"
    cat "$TMP_ROOT/out" >&2
fi
if [ -e "$CASE/jobs-dry-marker" ]; then
    fail "--dry-run --jobs spawned a command"
else
    pass "--dry-run --jobs did not spawn commands"
fi
(
    cd "$CASE" || exit 1
    "$BIN" --strict --dry-run --jobs 1 "touch jobs-strict-dry-marker"
) >"$TMP_ROOT/out" 2>"$TMP_ROOT/err"
assert_eq "--strict --dry-run --jobs exits 0" 0 "$?"
(
    cd "$CASE" || exit 1
    "$BIN" --jobs 2 --dry-run demo
) >"$TMP_ROOT/out" 2>"$TMP_ROOT/err"
assert_eq "--dry-run --jobs config previews" 0 "$?"
printf 'fg: touch jobs-fg-marker\nbg: touch jobs-bg-marker\n' >"$TMP_ROOT/expected"
if cmp -s "$TMP_ROOT/expected" "$TMP_ROOT/out"; then
    pass "--dry-run --jobs config preview labels"
else
    fail "--dry-run --jobs config preview mismatch"
    cat "$TMP_ROOT/out" >&2
fi
if [ -e "$CASE/jobs-fg-marker" ] || [ -e "$CASE/jobs-bg-marker" ] || [ -e "$CASE/jobs-strict-dry-marker" ]; then
    fail "--dry-run --jobs spawned config or strict command"
else
    pass "--dry-run --jobs spawned nothing"
fi
(
    cd "$CASE" || exit 1
    "$BIN" --jobs 1 -- true
) >"$TMP_ROOT/out" 2>"$TMP_ROOT/err"
assert_eq "--jobs -- literal raw command exits 0" 0 "$?"
if [ -e "$CASE/jobs-config-marker" ]; then
    fail "--jobs -- ran matching config"
else
    pass "--jobs -- bypassed matching config"
fi

# 28. --jobs validation rejects bad values, duplicates, config mode, and --list.
CASE="$TMP_ROOT/jobs-invalid"
mkdir -p "$CASE"
for BAD in 0 -1 abc 1x; do
    (
        cd "$CASE" || exit 1
        "$BIN" --jobs "$BAD" "echo hi"
    ) >"$TMP_ROOT/out" 2>"$TMP_ROOT/err"
    assert_eq "--jobs $BAD exits 1" 1 "$?"
    assert_contains "--jobs $BAD reports error" "$TMP_ROOT/err" "--jobs must be a positive integer"
done
(
    cd "$CASE" || exit 1
    "$BIN" --jobs
) >"$TMP_ROOT/out" 2>"$TMP_ROOT/err"
assert_eq "--jobs without value exits 1" 1 "$?"
assert_contains "--jobs without value reports error" "$TMP_ROOT/err" "--jobs must be a positive integer"
(
    cd "$CASE" || exit 1
    "$BIN" --jobs 1 --jobs 2 "echo hi"
) >"$TMP_ROOT/out" 2>"$TMP_ROOT/err"
assert_eq "duplicate --jobs exits 1" 1 "$?"
assert_contains "duplicate --jobs reports error" "$TMP_ROOT/err" "--jobs specified more than once"
(
    cd "$CASE" || exit 1
    "$BIN" --jobs=2 "echo alpha" "echo beta"
) >"$TMP_ROOT/out" 2>"$TMP_ROOT/err"
assert_eq "--jobs=2 exits 0" 0 "$?"
strip_ansi "$TMP_ROOT/out" >"$TMP_ROOT/plain"
assert_contains "--jobs=2 runs first command" "$TMP_ROOT/plain" "[echo alpha] alpha"
assert_contains "--jobs=2 runs second command" "$TMP_ROOT/plain" "[echo beta] beta"
(
    cd "$CASE" || exit 1
    "$BIN" --list --jobs 2
) >"$TMP_ROOT/out" 2>"$TMP_ROOT/err"
assert_eq "--list with --jobs exits 1" 1 "$?"
assert_contains "--list with --jobs reports conflict" "$TMP_ROOT/err" "--list cannot be combined with --jobs"

CASE="$TMP_ROOT/jobs-config"
mkdir -p "$CASE"
cat >"$CASE/ronq.toml" <<'EOF'
[configs.demo]
fg = "touch jobs-config-run-marker"
EOF
(
    cd "$CASE" || exit 1
    "$BIN" --jobs 2 demo
) >"$TMP_ROOT/out" 2>"$TMP_ROOT/err"
assert_eq "--jobs with config exits 1" 1 "$?"
assert_contains "--jobs with config reports raw-only" "$TMP_ROOT/err" "--jobs is only supported for raw commands"
if [ -e "$CASE/jobs-config-run-marker" ]; then
    fail "--jobs with config spawned a command"
else
    pass "--jobs with config did not spawn commands"
fi

# 29. --jobs combines with NO_COLOR, preserving plain prefixes for all commands.
CASE="$TMP_ROOT/jobs-no-color"
mkdir -p "$CASE"
(
    cd "$CASE" || exit 1
    env NO_COLOR=1 "$BIN" --jobs 1 "echo alpha" "echo beta"
) >"$TMP_ROOT/out" 2>"$TMP_ROOT/err"
assert_eq "NO_COLOR --jobs exits 0" 0 "$?"
assert_line "NO_COLOR --jobs first plain prefix" "$TMP_ROOT/out" "[echo alpha] alpha"
assert_line "NO_COLOR --jobs second plain prefix" "$TMP_ROOT/out" "[echo beta] beta"
if LC_ALL=C grep -q "$(printf '\033')" "$TMP_ROOT/out"; then
    fail "NO_COLOR --jobs output contains escape bytes"
else
    pass "NO_COLOR --jobs output contains no escape bytes"
fi

if [ "$FAILURES" -ne 0 ]; then
    printf '\n%d test(s) failed\n' "$FAILURES" >&2
    exit 1
fi

printf '\nall tests passed\n'
