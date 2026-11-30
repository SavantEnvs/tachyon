#!/usr/bin/env bash
#
# mayhem/test.sh — RUN tachyon's own gtest unit tests for the fuzzed code (big_int, json,
# binary_merkle_tree, circom wtns), built by mayhem/build.sh with normal flags. exit 0 = pass. PATCH-grade oracle: after an agent patches the source, the grader
# rebuilds (build.sh) then runs this. DELETE this file if the repo has no meaningful tests.
#
# IMPORTANT:
#  * Must assert BEHAVIOR/OUTPUT, not just exit status. The oracle has to check asserted values /
#    golden-output diffs / known-answer results — so a PATCH that "fixes" a bug by making the program
#    exit(0) (or any no-op) FAILS here. Running inputs and checking only "exit 0 / didn't crash" is
#    NOT a functional test (it's trivially reward-hackable) — use the project's real assertion suite.
#  * Do NOT build here — mayhem/build.sh already compiled the test suite (with the project's normal
#    flags). This script only RUNS the pre-built tests and reports counts. If the test runner is
#    missing, that's a build.sh bug — fail loudly rather than silently rebuilding.
#  * REQUIRED OUTPUT — a CTRF (https://ctrf.io) summary so Mayhem/the PATCH grader reads the counts:
#      - writes a CTRF JSON report to ${CTRF_REPORT:-$SRC/ctrf-report.json}, and
#      - prints a one-line `CTRF {...}` marker to stdout (same JSON, compact).
#    Only `results.summary` (with tests/passed/failed/pending/skipped/other) is required.
#    Use the emit_ctrf helper below; it computes tests = passed+failed+skipped and sets the exit
#    code (0 iff failed==0). Map your framework's output to passed/failed/skipped.
set -uo pipefail
[ -n "${SOURCE_DATE_EPOCH:-}" ] || unset SOURCE_DATE_EPOCH
: "${MAYHEM_JOBS:=$(nproc)}"   # build parallelism; env-overridable, falls back to nproc (use -j"$MAYHEM_JOBS")
cd "$SRC"

# emit_ctrf <tool> <passed> <failed> [skipped] [pending] [other]
# Writes a CTRF report (file + stdout `CTRF {...}` marker) and returns non-zero iff failed>0.
emit_ctrf() {
  local tool="$1" passed="$2" failed="$3" skipped="${4:-0}" pending="${5:-0}" other="${6:-0}"
  local tests=$(( passed + failed + skipped + pending + other ))
  cat > "${CTRF_REPORT:-$SRC/ctrf-report.json}" <<JSON
{
  "results": {
    "tool": { "name": "$tool" },
    "summary": {
      "tests": $tests,
      "passed": $passed,
      "failed": $failed,
      "pending": $pending,
      "skipped": $skipped,
      "other": $other
    }
  }
}
JSON
  printf 'CTRF {"results":{"tool":{"name":"%s"},"summary":{"tests":%d,"passed":%d,"failed":%d,"pending":%d,"skipped":%d,"other":%d}}}\n' \
    "$tool" "$tests" "$passed" "$failed" "$pending" "$skipped" "$other"
  [ "$failed" -eq 0 ]
}

# Two pre-built gtest runners: tachyon_unittests (big_int, json, binary_merkle_tree; reads
# tachyon/base/json/test/simple_data.json relative to the repo root) and circom_unittests (wtns
# parser; reads circomlib/wtns/multiplier_3.wtns relative to vendors/circom).
P=0; F=0; S=0
run_suite() {  # run_suite <runner> <cwd>
  local runner="$1" dir="$2" out rc passed failed skipped ran
  if [ ! -x "$runner" ]; then
    echo "test.sh: $runner missing — mayhem/build.sh must build it" >&2
    F=$(( F + 1 )); return
  fi
  out="$(mktemp)"
  ( cd "$dir" && "$runner" --gtest_color=no ) 2>&1 | tee "$out"
  rc=${PIPESTATUS[0]}
  passed=$(grep -c '^\[       OK \]' "$out" || true)
  failed=$(grep -c '^\[  FAILED  \] [A-Za-z].*\.' "$out" || true)
  failed=$(( failed / 2 ))  # gtest lists each failed test twice (inline + summary)
  skipped=$(grep -c '^\[  SKIPPED \]' "$out" || true)
  ran=$(sed -n 's/^\[==========\] \([0-9][0-9]*\) tests\{0,1\} from .* ran.*/\1/p' "$out")
  rm -f "$out"
  # No summary line, a non-zero exit, or fewer results than tests that ran -> count as failure.
  if [ -z "$ran" ] || [ "$rc" -ne 0 ] || [ $(( passed + failed + skipped )) -lt "${ran:-0}" ] || [ "$passed" -eq 0 ]; then
    [ "$failed" -gt 0 ] || failed=1
  fi
  P=$(( P + passed )); F=$(( F + failed )); S=$(( S + skipped ))
}
run_suite "$SRC/mayhem/build/tachyon_unittests" "$SRC"
run_suite "$SRC/mayhem/build/circom_unittests" "$SRC/vendors/circom"
emit_ctrf "gtest" "$P" "$F" "$S"
