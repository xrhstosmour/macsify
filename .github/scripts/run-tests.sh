#!/bin/bash

# Runs every `tests/*.sh`, one per core at a time, and fails if any of them failed.
# A failed test does not stop the others, so one broken test does not hide the rest.
# A test prints one line when it ends, and all outputs follow at the end, one test after
# the other. Printed from the parallel jobs, the outputs of two tests would mix.
# Usage:
#   .github/scripts/run-tests.sh [directory of the tests]

set -eo pipefail

tests_directory="${1:-tests}"
jobs=$(getconf _NPROCESSORS_ONLN)

export OUTPUT_DIRECTORY
OUTPUT_DIRECTORY=$(mktemp -d)
trap 'rm -rf "$OUTPUT_DIRECTORY"' EXIT

# An unmatched pattern stays as text, so an empty folder fails here instead of passing.
test_files=("$tests_directory"/*.sh)
if [ ! -f "${test_files[0]}" ]; then
    echo "::error::No tests found under $tests_directory"
    exit 1
fi

# `xargs` exits non-zero when any test did, after all of them ran.
status=0
# shellcheck disable=SC2016
printf '%s\0' "${test_files[@]}" | xargs -0 -n 1 -P "$jobs" bash -c '
    SECONDS=0
    if bash "$1" >"$OUTPUT_DIRECTORY/$(basename "$1")" 2>&1; then
        echo "Passed $1, ${SECONDS}s"
    else
        echo "::error file=$1::Failed $1, ${SECONDS}s"
        exit 1
    fi
' _ || status=1

for test_file in "${test_files[@]}"; do
    echo "== $test_file"
    cat "$OUTPUT_DIRECTORY/$(basename "$test_file")"
done

exit "$status"
