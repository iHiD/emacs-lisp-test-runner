#!/usr/bin/env bash

# Synopsis:
# Build a program once, before it is run.
# This byte-compiles every .el file in the folder and leaves each .elc file next to its source.

# Arguments:
# $1: absolute path to the folder that holds the program, with main.el in it

# Output:
# The compiler's errors and warnings go to stderr.
# The exit code is the compiler's.

# Example:
# ./bin/build-program.sh /absolute/path/to/program/folder/

if [ -z "$1" ]; then
    echo "usage: ./bin/build-program.sh /absolute/path/to/program/folder/"
    exit 1
fi

if [ -n "${INTEROP_CALLS:-}" ]; then
    printf '@launched\ttests.results_per_test\tprograms.stdout\n' > "${INTEROP_CALLS}"
fi

cd "${1%/}" || exit 1

exec emacs -batch -L . -f batch-byte-compile ./*.el
