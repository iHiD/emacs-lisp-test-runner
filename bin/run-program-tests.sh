#!/usr/bin/env bash

# Synopsis:
# Test bin/build-program.sh and bin/run-program.sh by building and running the
# programs in program-tests/ with a stand-in for the caller.

# Output:
# One line for each check, and a summary.
# The exit code is 0 if every check passed.

# Example:
# ./bin/run-program-tests.sh

bin_dir="$(realpath "$(dirname "$0")")"
programs_dir="$(realpath "${bin_dir}/../program-tests")"
work_dir="$(mktemp -d)"
failures=0

check() {
    if [ "$2" == "$3" ]; then
        echo "SUCCESS: $1"
    else
        echo "ERROR: $1"
        echo "  expected: $3"
        echo "  actual:   $2"
        failures=$((failures + 1))
    fi
}

# Runs the built program in $1 once. It answers each call with `ok true`, and
# answers call number $2 with $3. The calls go to $1/calls.txt, the program's
# output to $1/output.txt, and its exit code to the variable exit_code.
run_program() {
    local program_dir="$1" special_call="$2" special_reply="$3" count=0 line
    local calls="${program_dir}/calls.fifo" replies="${program_dir}/replies.fifo"
    mkfifo "${calls}" "${replies}"
    exec 3<>"${calls}" 4<>"${replies}"

    INTEROP_CALLS="${calls}" INTEROP_REPLIES="${replies}" \
        "${bin_dir}/run-program.sh" "${program_dir}" > "${program_dir}/output.txt" &
    local pid=$!

    : > "${program_dir}/calls.txt"
    while kill -0 "${pid}" 2> /dev/null; do
        if read -r -t 0.1 -u 3 line; then
            echo "${line}" >> "${program_dir}/calls.txt"
            case "${line}" in @*) continue ;; esac
            count=$((count + 1))
            if [ "${count}" -eq "${special_call}" ]; then
                printf '%s\n' "${special_reply}" >&4
            else
                printf 'ok\ttrue\n' >&4
            fi
        fi
    done
    wait "${pid}"
    exit_code=$?

    exec 3>&- 4>&-
    rm "${calls}" "${replies}"
}

# A program that compiles is built once and then run three times.
cp -r "${programs_dir}/maze" "${work_dir}/maze"
"${bin_dir}/build-program.sh" "${work_dir}/maze" 2> "${work_dir}/maze/build.txt"
check "maze: the build exits with 0" "$?" "0"
check "maze: the build prints nothing" "$(cat "${work_dir}/maze/build.txt")" ""

# With the code gone, a run can only be using what was built.
rm "${work_dir}/maze/main.el"

run_program "${work_dir}/maze" 0 ""
check "maze: every call arrives with its line" "$(cat "${work_dir}/maze/calls.txt")" "$(cat "${programs_dir}/maze/expected_calls.txt")"
check "maze: the program's output is its own" "$(cat "${work_dir}/maze/output.txt")" "The way is clear."
check "maze: the exit code is 0" "${exit_code}" "0"

run_program "${work_dir}/maze" 3 "$(printf 'error\tOuch')"
check "maze: an error reply stops the program after 3 calls" "$(wc -l < "${work_dir}/maze/calls.txt" | tr -d ' ')" "4"
check "maze: an error reply gives exit code 1" "${exit_code}" "1"

run_program "${work_dir}/maze" 4 "done"
check "maze: a done reply stops the program after 4 calls" "$(wc -l < "${work_dir}/maze/calls.txt" | tr -d ' ')" "5"
check "maze: a done reply gives exit code 0" "${exit_code}" "0"

# A program that doesn't compile fails to build, and the error names the line its form starts on.
cp -r "${programs_dir}/does-not-compile" "${work_dir}/does-not-compile"
"${bin_dir}/build-program.sh" "${work_dir}/does-not-compile" 2> "${work_dir}/does-not-compile/build.txt"
check "does-not-compile: the build exits with 1" "$?" "1"
check "does-not-compile: the error names line 4" "$(grep -c '^main\.el:4:[0-9]*: Error: ' "${work_dir}/does-not-compile/build.txt")" "1"

if [ "${failures}" -eq 0 ]; then
    echo "SUCCESS: All program tests passed"
else
    echo "ERROR: ${failures} program checks failed"
    exit 1
fi
