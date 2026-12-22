#!/bin/sh
# Run the isolated bash and zsh completion test suites.

set -eu

DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
STATUS=0

if command -v bash >/dev/null 2>&1; then
    bash "$DIR/test.bash" || STATUS=1
else
    printf 'bash not found; cannot run bash completion tests\n' >&2
    STATUS=1
fi

if command -v zsh >/dev/null 2>&1; then
    zsh "$DIR/test.zsh" || STATUS=1
else
    printf 'zsh not found; cannot run zsh completion tests\n' >&2
    STATUS=1
fi

if [ "$STATUS" -ne 0 ]; then
    exit 1
fi
printf '\ncompletion test suites passed\n'
