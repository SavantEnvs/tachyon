// Fuzzes tachyon::math::BigInt<N>::FromDecString / FromHexString (the
// string -> limb parsers used for field elements in JSON, flags and circom
// outputs) and checks round-trips through ToString / ToHexString.
//
// The input is copied into a std::string before parsing: gmp::ParseIntoMpz
// hands string_view::data() to mpz_set_str, which reads up to a NUL, so a
// view that is not NUL-terminated overreads on every input. Upstream callers
// pass std::string (JSON values, flags), which is what this models.
#include <stddef.h>
#include <stdint.h>

#include <string>
#include <string_view>

#include "tachyon/math/base/big_int.h"

namespace {

template <size_t N>
void RoundTrip(std::string_view s) {
  using BI = tachyon::math::BigInt<N>;
  if (std::optional<BI> v = BI::FromDecString(s)) {
    std::string out = v->ToString();
    std::optional<BI> again = BI::FromDecString(out);
    if (!again || *again != *v) __builtin_trap();
  }
  if (std::optional<BI> v = BI::FromHexString(s)) {
    std::string out = v->ToHexString();
    std::optional<BI> again = BI::FromHexString(out);
    if (!again || *again != *v) __builtin_trap();
  }
}

}  // namespace

extern "C" int LLVMFuzzerTestOneInput(const uint8_t* data, size_t size) {
  std::string str(reinterpret_cast<const char*>(data), size);
  std::string_view s(str);
  RoundTrip<1>(s);
  RoundTrip<4>(s);
  RoundTrip<8>(s);
  return 0;
}
