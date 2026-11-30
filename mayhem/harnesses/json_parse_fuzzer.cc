// Fuzzes tachyon::base::ParseJson (rapidjson + tachyon's RapidJsonValueConverter
// layer) into a proof-shaped structure: BigInt field elements in fixed arrays
// and nested vectors (as in circom's proof.json / public.json), optionals,
// strings, ints and bools. A successfully parsed value is written back with
// base::WriteToJson, re-parsed, and must compare equal.
#include <stddef.h>
#include <stdint.h>

#include <array>
#include <optional>
#include <string>
#include <vector>

#include "tachyon/base/json/json.h"
#include "tachyon/math/base/big_int.h"

namespace {

using F = tachyon::math::BigInt<4>;

struct FuzzProof {
  std::array<F, 3> pi_a;
  std::vector<std::array<F, 2>> pi_b;
  std::vector<F> publics;
  std::optional<std::string> protocol;
  int index = 0;
  bool flag = false;
  std::vector<uint32_t> data;

  bool operator==(const FuzzProof& o) const {
    return pi_a == o.pi_a && pi_b == o.pi_b && publics == o.publics &&
           protocol == o.protocol && index == o.index && flag == o.flag &&
           data == o.data;
  }
};

}  // namespace

namespace tachyon::base {

template <>
class RapidJsonValueConverter<FuzzProof> {
 public:
  template <typename Allocator>
  static rapidjson::Value From(const FuzzProof& value, Allocator& allocator) {
    rapidjson::Value object(rapidjson::kObjectType);
    AddJsonElement(object, "pi_a", value.pi_a, allocator);
    AddJsonElement(object, "pi_b", value.pi_b, allocator);
    AddJsonElement(object, "publics", value.publics, allocator);
    if (value.protocol.has_value()) {
      std::string_view p = *value.protocol;
      AddJsonElement(object, "protocol", p, allocator);
    }
    AddJsonElement(object, "index", value.index, allocator);
    AddJsonElement(object, "flag", value.flag, allocator);
    AddJsonElement(object, "data", value.data, allocator);
    return object;
  }

  static bool To(const rapidjson::Value& json_value, std::string_view key,
                 FuzzProof* value, std::string* error) {
    FuzzProof v;
    if (!ParseJsonElement(json_value, "pi_a", &v.pi_a, error)) return false;
    if (!ParseJsonElement(json_value, "pi_b", &v.pi_b, error)) return false;
    if (!ParseJsonElement(json_value, "publics", &v.publics, error))
      return false;
    if (!ParseJsonElement(json_value, "protocol", &v.protocol, error))
      return false;
    if (!ParseJsonElement(json_value, "index", &v.index, error)) return false;
    if (!ParseJsonElement(json_value, "flag", &v.flag, error)) return false;
    if (!ParseJsonElement(json_value, "data", &v.data, error)) return false;
    *value = std::move(v);
    return true;
  }
};

}  // namespace tachyon::base

extern "C" int LLVMFuzzerTestOneInput(const uint8_t* data, size_t size) {
  // Copy into a std::string: ParseJson's callers (LoadAndParseJson) pass a
  // file read into a std::string.
  std::string content(reinterpret_cast<const char*>(data), size);
  FuzzProof proof;
  std::string error;
  if (!tachyon::base::ParseJson(content, &proof, &error)) return 0;

  std::string out = tachyon::base::WriteToJson(proof);
  FuzzProof again;
  if (!tachyon::base::ParseJson(out, &again, &error) || !(again == proof)) {
    __builtin_trap();  // a written value must parse back to itself
  }
  return 0;
}
