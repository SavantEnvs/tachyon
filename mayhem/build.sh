#!/usr/bin/env bash
#
# mayhem/build.sh — build tachyon's fuzz harnesses and the upstream unit tests they cover.
#
# Upstream builds with Bazel and downloads every dependency at build time; that cannot run
# air-gapped, so this script compiles the tachyon translation units the harnesses need directly
# with $CXX, against apt gflags/gtest/rapidjson/gmp and upstream's pinned abseil ($ABSL_PREFIX) and
# patched glog ($GLOG_PREFIX) (built by mayhem/Dockerfile). Bazel-only glue is recreated here:
#   * tachyon/math/base/gmp/gmp_util.h includes "third_party/gmp/include/gmpxx.h" (a header
#     upstream's gmp_configure repo rule generates) -> a symlink shim under mayhem/build/inc.
#   * bn254::Fr (needed by the circom wtns/r1cs parsers) is code that Bazel's generate_large_fft_prime_fields
#     rule emits with //tachyon/math/finite_fields/generator/prime_field_generator. That generator is
#     built here (normal flags, host tool) and run with the arguments from
#     tachyon/math/elliptic_curves/bn/bn254/BUILD.bazel + prime_field_generator/build_defs.bzl, without
#     --use_asm (the portable prime_field_fallback.h implementation, which the sanitizers instrument),
#     into a bazel-out-shaped tree under mayhem/build/gen (cc_writer derives header guards from it).
set -euo pipefail
[ -n "${SOURCE_DATE_EPOCH:-}" ] || unset SOURCE_DATE_EPOCH

: "${SANITIZER_FLAGS=-fsanitize=address,undefined -fno-sanitize-recover=all -fno-omit-frame-pointer}"
: "${DEBUG_FLAGS:=-g -gdwarf-3}"
: "${CC:=clang}" ; : "${CXX:=clang++}" ; : "${LIB_FUZZING_ENGINE:=-fsanitize=fuzzer}"
: "${MAYHEM_JOBS:=$(nproc)}"
: "${COVERAGE_FLAGS=}"
: "${ABSL_PREFIX:=/opt/toolchains/deps/abseil-20230125.3}"
: "${GLOG_PREFIX:=/opt/toolchains/deps/glog-0.5.0}"
: "${EIGEN_DIR:=/opt/toolchains/deps/eigen-0b51f763cbbd0ed08168f88972724329f0375498/src}"
: "${STANDALONE_FUZZ_MAIN:=/opt/mayhem/StandaloneFuzzTargetMain.c}"
export SANITIZER_FLAGS DEBUG_FLAGS CC CXX LIB_FUZZING_ENGINE MAYHEM_JOBS COVERAGE_FLAGS

cd "$SRC"
B="$SRC/mayhem/build"          # gitignored (mayhem/.gitignore)
mkdir -p "$B/inc/third_party/gmp/include" "$B/fuzz" "$B/test"
ln -sf /usr/include/gmpxx.h "$B/inc/third_party/gmp/include/gmpxx.h"
ln -sf /usr/include/x86_64-linux-gnu/gmp.h "$B/inc/third_party/gmp/include/gmp.h"

GEN_ROOT="$B/gen"; GEN_OUT="bazel-out/k8-fastbuild/bin"
INC=(-I"$SRC" -I"$SRC/vendors/circom" -I"$B/inc" -I"$GEN_ROOT/$GEN_OUT" -I"$GLOG_PREFIX/include" -I"$ABSL_PREFIX/include" -I"$EIGEN_DIR")
# abseil static libs, in link order resolved by the linker group
ABSL_LIBS=(-Wl,--start-group "$ABSL_PREFIX"/lib/libabsl_*.a -Wl,--end-group)
SYS_LIBS=("$GLOG_PREFIX/lib/libglog.a" -lgflags -lgmpxx -lgmp -lpthread)

# tachyon translation units linked into the BigInt harness/test (the //tachyon/math/base:big_int
# closure that is not header-only).
BIGINT_SRCS=(
  tachyon/math/base/big_int.cc
  tachyon/math/base/gmp/gmp_util.cc
  tachyon/base/strings/string_util.cc
  tachyon/base/buffer/buffer.cc
  tachyon/base/buffer/read_only_buffer.cc
  tachyon/base/buffer/vector_buffer.cc
  tachyon/base/random.cc
)
# rapidjson 1.1.0 (the version upstream pins too) computes `nullptr + offset` in
# rapidjson/internal/stack.h on every parse; that one UBSan check (pointer-overflow) is relaxed
# for the TUs that instantiate rapidjson (the converter glue and the JSON harness) and nowhere else.
JSON_SRCS=(tachyon/base/json/rapidjson_util.cc)
JSON_RELAX=(-fno-sanitize=pointer-overflow)

# compile <outdir> <flags...> -- <srcs...>: one object per source, in parallel, re-runnable.
compile() {
  local out="$1"; shift
  local flags=()
  while [ "$1" != "--" ]; do flags+=("$1"); shift; done; shift
  local pids=() s o
  for s in "$@"; do
    o="$out/$(echo "$s" | tr / _).o"
    "$CXX" -std=c++17 "${flags[@]}" "${INC[@]}" -c "$SRC/$s" -o "$o" &
    pids+=($!)
  done
  local p; for p in "${pids[@]}"; do wait "$p"; done
}

# 0) generated code: bn254::Fr from tachyon's own prime_field_generator (host tool, normal flags)
mkdir -p "$B/gen-tool" "$GEN_ROOT/$GEN_OUT/tachyon/math/elliptic_curves/bn/bn254"
PFGEN_SRCS=(
  tachyon/math/finite_fields/generator/prime_field_generator/prime_field_generator.cc
  tachyon/math/finite_fields/generator/generator_util.cc
  tachyon/base/console/console.cc tachyon/base/console/console_stream.cc
  tachyon/base/console/iostream.cc tachyon/base/console/sgr_parameters.cc
  tachyon/base/flag/flag.cc tachyon/base/flag/flag_parser.cc tachyon/base/environment_posix.cc
  tachyon/build/cc_writer.cc tachyon/build/writer.cc
  tachyon/base/strings/string_number_conversions.cc tachyon/math/finite_fields/prime_field_util.cc
)
# tachyon/base/files (posix) + base/time: needed by the generator, the circom BinFile and
# json_unittest's LoadAndParseJson
FILES_SRCS=(tachyon/base/files/file.cc tachyon/base/files/file_path.cc tachyon/base/files/file_posix.cc
  tachyon/base/files/file_util.cc tachyon/base/files/file_util_posix.cc tachyon/base/files/file_enumerator.cc
  tachyon/base/files/file_enumerator_posix.cc tachyon/base/files/scoped_file.cc tachyon/base/files/scoped_file_linux.cc
  tachyon/base/time/time.cc tachyon/base/time/time_conversion_posix.cc tachyon/base/time/time_now_posix.cc)
compile "$B/gen-tool" -O1 -- "${PFGEN_SRCS[@]}" "${BIGINT_SRCS[@]}" "${FILES_SRCS[@]}"
G=(); for s in "${PFGEN_SRCS[@]}" "${BIGINT_SRCS[@]}" "${FILES_SRCS[@]}"; do G+=("$B/gen-tool/$(echo "$s" | tr / _).o"); done
"$CXX" "${G[@]}" "${ABSL_LIBS[@]}" "${SYS_LIBS[@]}" -o "$B/gen-tool/prime_field_generator"
PFT="$SRC/tachyon/math/finite_fields/generator/prime_field_generator"
for f in fr_config.h fr_config.cc fr.h; do
  ( cd "$GEN_ROOT" && "$B/gen-tool/prime_field_generator" \
      --out="$GEN_OUT/tachyon/math/elliptic_curves/bn/bn254/$f" \
      --namespace=tachyon::math::bn254 --class=Fr \
      --modulus=21888242871839275222246405745257275088548364400416034343698204186575808495617 \
      --x86_hdr_tpl_path="$PFT/prime_field_x86.h.tpl" --fail_hdr_tpl_path="$PFT/fail.h.tpl" \
      --fail_src_tpl_path="$PFT/fail.cc.tpl" --config_hdr_tpl_path="$PFT/prime_field_config.h.tpl" \
      --config_src_tpl_path="$PFT/prime_field_config.cc.tpl" \
      --small_config_hdr_tpl_path="$PFT/small_prime_field_config.h.tpl" \
      --small_config_src_tpl_path="$PFT/small_prime_field_config.cc.tpl" \
      --cpu_hdr_tpl_path="$PFT/prime_field_cpu.h.tpl" --small_cpu_hdr_tpl_path="$PFT/small_prime_field_cpu.h.tpl" \
      --gpu_hdr_tpl_path="$PFT/prime_field_gpu.h.tpl" --small_gpu_hdr_tpl_path="$PFT/small_prime_field_gpu.h.tpl" \
      --use_montgomery --subgroup_generator=5 --small_subgroup_adicity=2 --small_subgroup_base=3 )
done
# compile() takes paths relative to $SRC; the generated TU is addressed through mayhem/build/gen.
FR_SRCS=("mayhem/build/gen/$GEN_OUT/tachyon/math/elliptic_curves/bn/bn254/fr_config.cc")
CIRCOM_SRCS=(vendors/circom/circomlib/base/modulus.cc vendors/circom/circomlib/wtns/wtns.cc
  vendors/circom/circomlib/r1cs/r1cs.cc tachyon/base/files/bin_file.cc
  tachyon/base/files/memory_mapped_file.cc tachyon/base/files/memory_mapped_file_posix.cc
  tachyon/base/system/sys_info_posix.cc)

# 1) the tachyon code under test, instrumented
FUZZ_FLAGS=($SANITIZER_FLAGS $DEBUG_FLAGS -O1 -fsanitize=fuzzer-no-link)
compile "$B/fuzz" "${FUZZ_FLAGS[@]}" -- "${BIGINT_SRCS[@]}"
compile "$B/fuzz" "${FUZZ_FLAGS[@]}" "${JSON_RELAX[@]}" -- "${JSON_SRCS[@]}"
BIGINT_OBJS=(); for s in "${BIGINT_SRCS[@]}" "${JSON_SRCS[@]}"; do BIGINT_OBJS+=("$B/fuzz/$(echo "$s" | tr / _).o"); done
compile "$B/fuzz" "${FUZZ_FLAGS[@]}" -- "${FR_SRCS[@]}" "${CIRCOM_SRCS[@]}" "${FILES_SRCS[@]}"
CIRCOM_OBJS=("${BIGINT_OBJS[@]}")
for s in "${FR_SRCS[@]}" "${CIRCOM_SRCS[@]}" "${FILES_SRCS[@]}"; do CIRCOM_OBJS+=("$B/fuzz/$(echo "$s" | tr / _).o"); done

"$CXX" -std=c++17 $SANITIZER_FLAGS $DEBUG_FLAGS -c "$SRC/mayhem/lsan_off.cc" -o "$B/fuzz/lsan_off.o"
"$CC" $SANITIZER_FLAGS $DEBUG_FLAGS -c "$STANDALONE_FUZZ_MAIN" -o "$B/fuzz/standalone_main.o"

# 2) harnesses: libFuzzer binary + run-once standalone reproducer each
# build_harness <name> <extra compile flags (one word, may be empty)> <objects...>
build_harness() {
  local name="$1" extra="$2"; shift 2
  local h="$SRC/mayhem/harnesses/$name.cc"
  "$CXX" -std=c++17 "${FUZZ_FLAGS[@]}" $extra "${INC[@]}" -c "$h" -o "$B/fuzz/$name.o"
  "$CXX" $SANITIZER_FLAGS $DEBUG_FLAGS $LIB_FUZZING_ENGINE "$B/fuzz/$name.o" "$@" "$B/fuzz/lsan_off.o" \
    "${ABSL_LIBS[@]}" "${SYS_LIBS[@]}" -o "$SRC/$name"
  "$CXX" $SANITIZER_FLAGS $DEBUG_FLAGS "$B/fuzz/standalone_main.o" "$B/fuzz/$name.o" "$@" "$B/fuzz/lsan_off.o" \
    "${ABSL_LIBS[@]}" "${SYS_LIBS[@]}" -o "$SRC/$name-standalone"
}
build_harness binary_merkle_tree_fuzzer ""
build_harness big_int_string_fuzzer "" "${BIGINT_OBJS[@]}"
build_harness json_parse_fuzzer "${JSON_RELAX[*]}" "${BIGINT_OBJS[@]}"
# WtnsDataSection::Read (wtns.h) takes an F* straight into the file buffer; circom writes the data
# section at a 4-byte-aligned offset (0x20c in upstream's own circomlib/wtns/multiplier_3.wtns),
# so UBSan's alignment check fires on every well-formed .wtns. Misaligned 8-byte loads are benign
# on x86-64; only that check is relaxed, only on this TU (where the template is instantiated).
build_harness circom_wtns_fuzzer "-fno-sanitize=alignment" "${CIRCOM_OBJS[@]}"
build_harness circom_r1cs_fuzzer "" "${CIRCOM_OBJS[@]}"

# 3) upstream's own unit tests for the fuzzed code, NORMAL flags (no sanitizers), for test.sh
TEST_FLAGS=(-O1 $COVERAGE_FLAGS)
compile "$B/test" "${TEST_FLAGS[@]}" -- "${BIGINT_SRCS[@]}" "${JSON_SRCS[@]}" "${FILES_SRCS[@]}" \
  tachyon/base/json/json_unittest.cc \
  tachyon/math/base/big_int_unittest.cc \
  tachyon/crypto/commitments/merkle_tree/binary_merkle_tree/binary_merkle_tree_unittest.cc
T=()
for s in "${BIGINT_SRCS[@]}" "${JSON_SRCS[@]}" "${FILES_SRCS[@]}"; do T+=("$B/test/$(echo "$s" | tr / _).o"); done
"$CXX" $COVERAGE_FLAGS "$B/test/tachyon_math_base_big_int_unittest.cc.o" \
  "$B/test/tachyon_base_json_json_unittest.cc.o" \
  "$B/test/tachyon_crypto_commitments_merkle_tree_binary_merkle_tree_binary_merkle_tree_unittest.cc.o" \
  "${T[@]}" -lgtest_main -lgtest "${ABSL_LIBS[@]}" "${SYS_LIBS[@]}" -o "$B/tachyon_unittests"
# circom wtns parser test (reads circomlib/wtns/multiplier_3.wtns relative to vendors/circom). The
# r1cs unittest needs examples/multiplier_3.r1cs, which upstream produces by running the circom
# compiler at build time, so it is not built.
compile "$B/test" "${TEST_FLAGS[@]}" -- "${FR_SRCS[@]}" "${CIRCOM_SRCS[@]}" vendors/circom/circomlib/wtns/wtns_unittest.cc
C=("${T[@]}"); for s in "${FR_SRCS[@]}" "${CIRCOM_SRCS[@]}" vendors/circom/circomlib/wtns/wtns_unittest.cc; do C+=("$B/test/$(echo "$s" | tr / _).o"); done
"$CXX" $COVERAGE_FLAGS "${C[@]}" -lgtest_main -lgtest "${ABSL_LIBS[@]}" "${SYS_LIBS[@]}" -o "$B/circom_unittests"
echo "build.sh: done"
