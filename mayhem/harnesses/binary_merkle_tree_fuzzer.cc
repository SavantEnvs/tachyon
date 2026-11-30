// Fuzzes tachyon::crypto::BinaryMerkleTree through its public
// VectorCommitmentScheme API: Commit, CreateOpeningProof, VerifyOpeningProof.
//
// Input layout:
//   byte 0: log2(leaf count)               (taken mod 11 -> 1..1024 leaves)
//   byte 1: log2(leaves_size_for_parallelization) (mod 11; must be a power of
//           two by contract, CHECKed in set_leaves_size_for_parallelization)
//   byte 2..3: opening-proof index (little-endian, reduced mod leaf count)
//   rest: leaf values, 4 bytes each (missing leaves are zero)
//
// Hash storage is a raw `new[]` heap array sized by the library's Allocate()
// call, with no bounds check of its own: an out-of-range node index computed by
// the tree-building ranges (cf. upstream fix 9710261a5e) is caught by ASan as a
// heap-buffer-overflow at the access rather than silently corrupting memory.
#include <stddef.h>
#include <stdint.h>
#include <string.h>

#include <vector>

#include "tachyon/crypto/commitments/merkle_tree/binary_merkle_tree/binary_merkle_tree.h"

namespace {

using namespace tachyon::crypto;

class FuzzHasher : public BinaryMerkleHasher<uint32_t, uint32_t> {
 public:
  uint32_t ComputeLeafHash(const uint32_t& leaf) const override {
    return leaf * 2654435761u + 1;
  }
  uint32_t ComputeParentHash(const uint32_t& left,
                             const uint32_t& right) const override {
    uint32_t h = left * 31u + right * 17u + 0x9e3779b9u;
    return h ^ (h >> 15);
  }
};

class HeapStorage : public BinaryMerkleTreeStorage<uint32_t> {
 public:
  void Allocate(size_t size) override {
    delete[] hashes_;
    hashes_ = new uint32_t[size]();
    size_ = size;
  }
  size_t GetSize() const override { return size_; }
  const uint32_t& GetHash(size_t i) const override { return hashes_[i]; }
  void SetHash(size_t i, const uint32_t& hash) override { hashes_[i] = hash; }
  ~HeapStorage() override { delete[] hashes_; }

 private:
  uint32_t* hashes_ = nullptr;
  size_t size_ = 0;
};

constexpr size_t kMaxLeaves = size_t{1} << 10;

}  // namespace

extern "C" int LLVMFuzzerTestOneInput(const uint8_t* data, size_t size) {
  if (size < 4) return -1;
  size_t n = size_t{1} << (data[0] % 11);
  size_t par = size_t{1} << (data[1] % 11);
  size_t index = (size_t{data[2]} | (size_t{data[3]} << 8)) % n;
  data += 4;
  size -= 4;

  std::vector<uint32_t> leaves(n, 0);
  for (size_t i = 0; i < n && size >= 4; ++i, data += 4, size -= 4) {
    memcpy(&leaves[i], data, 4);
  }

  HeapStorage storage;
  FuzzHasher hasher;
  BinaryMerkleTree<uint32_t, uint32_t, kMaxLeaves> tree(&storage, &hasher);
  tree.set_leaves_size_for_parallelization(par);

  uint32_t root = 0;
  if (!tree.Commit(leaves, &root)) return 0;

  BinaryMerkleProof<uint32_t> proof;
  if (!tree.CreateOpeningProof(index, &proof)) return 0;
  uint32_t leaf_hash = hasher.ComputeLeafHash(leaves[index]);
  if (!tree.VerifyOpeningProof(root, leaf_hash, proof)) {
    __builtin_trap();  // an honest opening proof must verify
  }
  return 0;
}
