#!/usr/bin/env bash

# Synopsis:
# Build a program once, before it is run.
# This byte-compiles every .el file in the folder and leaves each .elc file next to its source.
# It then compiles main.el a second time with program/worlds-trace.el, to main-traced.elc,
# which sends each line as it runs. If that copy doesn't compile, the program runs untraced.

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
    printf '@launched\ttests.results_per_test\tprograms.stdout\tprograms.executed_lines\tprograms.stdout_per_line\n' > "${INTEROP_CALLS}"
fi

runner_dir="$(cd "$(dirname "$0")/.." && pwd)"
cd "${1%/}" || exit 1

emacs -batch -L . -f batch-byte-compile ./*.el || exit $?

# The tracer runs much faster compiled. The image compiles it when it is built.
if [ ! "${runner_dir}/program/worlds-trace.elc" -nt "${runner_dir}/program/worlds-trace.el" ]; then
    emacs -batch -f batch-byte-compile "${runner_dir}/program/worlds-trace.el" > /dev/null 2>&1
fi

# The plain build has already shown the compiler's warnings.
emacs -batch -L . -L "${runner_dir}/program" -l worlds-trace -f worlds-trace-compile main.el > /dev/null 2>&1
exit 0
