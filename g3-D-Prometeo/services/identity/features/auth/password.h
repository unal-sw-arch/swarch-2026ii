#pragma once
#include <string>
namespace identity {
// Verifies the source-compatible scrypt format:
// scrypt$131072$8$1$<salt base64>$<key base64>, salt 16, key 64.
bool verify_password(const std::string& password, const std::string& encoded);
// Produces the same scrypt format with a fresh 16-byte salt and 64-byte key.
// Rejects empty or oversized passwords instead of running an unbounded KDF.
std::string hash_password(const std::string& password);
}  // namespace identity
