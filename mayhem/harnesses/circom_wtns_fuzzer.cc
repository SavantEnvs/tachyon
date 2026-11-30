// Fuzzes the circom witness-file parser (vendors/circom/circomlib/wtns/wtns.h)
// over bn254::Fr, the field circom's BN254 circuits use.
//
// Mirrors circom::ParseWtns<F>() minus the file I/O: little-endian, "wtns"
// magic + version, then v2::Wtns<F>::Read(buffer). ParseWtns itself wraps the
// v2 Read in CHECK(), i.e. aborts on any malformed file by design; the harness
// calls Read() and rejects a `false` result instead, so the fuzzer explores the
// parser rather than that intentional CHECK.
//
// The input is copied into a fresh heap buffer: ParseWtns loads the file into a
// writable BinFile and WtnsDataSection::Read converts the witnesses in place.
#include <stddef.h>
#include <stdint.h>
#include <string.h>

#include <vector>

#include "circomlib/wtns/wtns.h"
#include "tachyon/math/elliptic_curves/bn/bn254/fr.h"

using F = tachyon::math::bn254::Fr;

extern "C" int LLVMFuzzerTestOneInput(const uint8_t* data, size_t size) {
  std::vector<uint8_t> bytes(data, data + size);
  tachyon::base::ReadOnlyBuffer buffer(bytes.data(), bytes.size());
  buffer.set_endian(tachyon::base::Endian::kLittle);
  char magic[4];
  uint32_t version;
  if (!buffer.ReadMany(magic, &version)) return -1;
  if (memcmp(magic, tachyon::circom::kWtnsMagic, 4) != 0) return -1;
  if (version != 2) return -1;

  tachyon::circom::v2::Wtns<F> wtns{tachyon::base::BinFile()};
  if (!wtns.Read(buffer)) return 0;
  // Walk every converted witness via ToString().
  volatile size_t sink = wtns.ToString().size();
  (void)sink;
  return 0;
}
