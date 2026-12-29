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
        if IFS= read -r -t 0.1 -u 3 line; then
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
    # The program can send its last events just before it stops.
    while IFS= read -r -t 0.1 -u 3 line; do
        echo "${line}" >> "${program_dir}/calls.txt"
    done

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
check "maze: what the program prints is sent with its line" "$(cat "${work_dir}/maze/output.txt")" ""
check "maze: the exit code is 0" "${exit_code}" "0"

run_program "${work_dir}/maze" 3 "$(printf 'error\tOuch')"
check "maze: an error reply stops the program after 3 calls" "$(grep -vc '^@' "${work_dir}/maze/calls.txt")" "3"
check "maze: an error reply gives exit code 1" "${exit_code}" "1"

run_program "${work_dir}/maze" 4 "done"
check "maze: a done reply stops the program after 4 calls" "$(grep -vc '^@' "${work_dir}/maze/calls.txt")" "4"
check "maze: a done reply gives exit code 0" "${exit_code}" "0"

# The traced copy reports what each line sets, and a function's last line.
cp -r "${programs_dir}/variables" "${work_dir}/variables"
"${bin_dir}/build-program.sh" "${work_dir}/variables" 2> /dev/null
rm "${work_dir}/variables/main.el"
run_program "${work_dir}/variables" 0 ""
check "variables: each line arrives with what it changed" "$(cat "${work_dir}/variables/calls.txt")" "$(cat "${programs_dir}/variables/expected_calls.txt")"

# After 10,000 lines the program carries on untraced.
cp -r "${programs_dir}/line-limit" "${work_dir}/line-limit"
"${bin_dir}/build-program.sh" "${work_dir}/line-limit" 2> /dev/null
rm "${work_dir}/line-limit/main.el"
run_program "${work_dir}/line-limit" 0 ""
check "line-limit: 10,000 lines are sent" "$(grep -c '^@line_started' "${work_dir}/line-limit/calls.txt")" "10000"
check "line-limit: the limit is sent once" "$(grep '^@lines_stopped' "${work_dir}/line-limit/calls.txt")" "$(printf '@lines_stopped\t7')"
check "line-limit: the calls after the limit arrive" "$(grep '^move' "${work_dir}/line-limit/calls.txt")" "$(printf 'move\t8')"
check "line-limit: the program finishes" "$(tail -n 1 "${work_dir}/line-limit/calls.txt")" "$(printf '@stdout_written\t9\t20000')"

# A program that doesn't compile fails to build, and the error names the line its form starts on.
cp -r "${programs_dir}/does-not-compile" "${work_dir}/does-not-compile"
INTEROP_CALLS="${work_dir}/does-not-compile/build-calls.txt" \
    "${bin_dir}/build-program.sh" "${work_dir}/does-not-compile" 2> "${work_dir}/does-not-compile/build.txt"
check "does-not-compile: the build exits with 1" "$?" "1"
check "does-not-compile: the error names line 4" "$(grep -c '^main\.el:4:[0-9]*: Error: ' "${work_dir}/does-not-compile/build.txt")" "1"
check "does-not-compile: the build sends the error" "$(tail -n 1 "${work_dir}/does-not-compile/build-calls.txt")" \
    "$(printf '@error_raised\tcompile\t4\twrong-type-argument\tWrong type argument: listp, 2\tfile\tmain.el\tstart_column\t2\traw\tmain.el:4:2: Error: Wrong type argument: listp, 2')"

# A missing bracket is a syntax error on the line of the form it doesn't close.
cp -r "${programs_dir}/syntax-error" "${work_dir}/syntax-error"
INTEROP_CALLS="${work_dir}/syntax-error/build-calls.txt" \
    "${bin_dir}/build-program.sh" "${work_dir}/syntax-error" 2> /dev/null
check "syntax-error: the build exits with 1" "$?" "1"
check "syntax-error: the build sends the error" "$(tail -n 1 "${work_dir}/syntax-error/build-calls.txt" | cut -f 1-9)" \
    "$(printf '@error_raised\tsyntax\t6\tend-of-file\tEnd of file during parsing\tfile\tmain.el\tstart_column\t1')"

# An error at run time names its line, and the calls in main.el it happened in.
cp -r "${programs_dir}/runtime-error" "${work_dir}/runtime-error"
"${bin_dir}/build-program.sh" "${work_dir}/runtime-error" 2> /dev/null
rm "${work_dir}/runtime-error/main.el"
run_program "${work_dir}/runtime-error" 0 ""
check "runtime-error: the exit code is not 0" "$([ "${exit_code}" -ne 0 ] && echo yes)" "yes"
check "runtime-error: the error and its frames arrive after the call" "$(grep -e '^@error' -e '^move' "${work_dir}/runtime-error/calls.txt")" "$(printf '%s\n' \
    "$(printf 'move\t6')" \
    "$(printf '@error_raised\truntime\t7\twrong-type-argument\tWrong type argument: listp, 5\tfile\tmain.el')" \
    "$(printf '@error_frame_added\t7\tmain.el\tinner')" \
    "$(printf '@error_frame_added\t10\tmain.el\touter')" \
    "$(printf '@error_frame_added\t12\tmain.el\t')")"

if [ "${failures}" -eq 0 ]; then
    echo "SUCCESS: All program tests passed"
else
    echo "ERROR: ${failures} program checks failed"
    exit 1
fi
