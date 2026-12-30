#!/bin/sh
# CensusMount harness: pure-core tests, portable (Linux + macOS).
set -eu
cd "$(dirname "$0")/.."
CC="${CC:-cc}"
"$CC" -std=c11 -Wall -Wextra -Werror -O2 \
  src/mountcore.c tests/test_mountcore.c -lm -o /tmp/censusmount-test-$$
/tmp/censusmount-test-$$
rm -f /tmp/censusmount-test-$$
