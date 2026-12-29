#!/usr/bin/env bash

# Synopsis:
# Run a program once.
# This runs the main-traced.elc file built by bin/build-program.sh, or main.elc
# if the traced copy didn't compile, and passes the INTEROP_CALLS and
# INTEROP_REPLIES environment variables through to it.

# Arguments:
# $1: absolute path to the folder that holds the program

# Output:
# The program's own stdout and stderr.
# The exit code is the program's.

# Example:
# ./bin/run-program.sh /absolute/path/to/program/folder/

if [ -z "$1" ]; then
    echo "usage: ./bin/run-program.sh /absolute/path/to/program/folder/"
    exit 1
fi

runner_dir="$(cd "$(dirname "$0")/.." && pwd)"
cd "${1%/}" || exit 1

features='tests.results_per_test\tprograms.stdout\tprograms.structured_errors'
if [ -f main-traced.elc ]; then
    features="${features}\tprograms.executed_lines\tprograms.stdout_per_line"
fi

# The program inherits this open end of the calls pipe, so a caller that reads
# the pipe until it closes also reads the program's calls.
if [ -n "${INTEROP_CALLS:-}" ]; then
    exec 9> "${INTEROP_CALLS}"
    printf "@launched\t${features}\n" >&9
fi

if [ -f main-traced.elc ]; then
    exec emacs -batch -L . -L "${runner_dir}/program" -l worlds-trace -f worlds-trace-run main-traced.elc
fi
exec emacs -batch -L . -l main.elc
