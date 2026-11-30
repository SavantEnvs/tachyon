// Fuzzes the circom R1CS constraint-system parser
// (vendors/circom/circomlib/r1cs/r1cs.h) over bn254::Fr.
//
// Mirrors circom::ParseR1CS<F>() minus the file read: little-endian, "r1cs"
// magic + version, then v1::R1CS<F>::Read(buffer). ParseR1CS wraps that Read in
// CHECK(), i.e. aborts on any malformed file by design; the harness calls
// Read() and rejects a `false` result instead.
#include <stddef.h>
#include <stdint.h>
#include <string.h>

#include <vector>

#include "circomlib/r1cs/r1cs.h"
#include "tachyon/math/elliptic_curves/bn/bn254/fr.h"

using F = tachyon::math::bn254::Fr;

extern "C" int LLVMFuzzerTestOneInput(const uint8_t* data, size_t size) {
  std::vector<uint8_t> bytes(data, data + size);
  tachyon::base::ReadOnlyBuffer buffer(bytes.data(), bytes.size());
  buffer.set_endian(tachyon::base::Endian::kLittle);
  char magic[4];
  uint32_t version;
  if (!buffer.ReadMany(magic, &version)) return -1;
  if (memcmp(magic, tachyon::circom::kR1CSMagic, 4) != 0) return -1;
  if (version != 1) return -1;

  tachyon::circom::v1::R1CS<F> r1cs;
  if (!r1cs.Read(buffer)) return 0;
  // Walk the parsed constraints (every term's field element) via ToString().
  volatile size_t sink = r1cs.ToString().size();
  (void)sink;
  return 0;
}
