#!/usr/bin/env bash

# Synopsis:
# Run a program once.
# This runs the main.elc file built by bin/build-program.sh, and passes the
# INTEROP_CALLS and INTEROP_REPLIES environment variables through to it.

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

cd "${1%/}" || exit 1

exec emacs -batch -L . -l main.elc
