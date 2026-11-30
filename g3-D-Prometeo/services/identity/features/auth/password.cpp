#include "password.h"
#include "crypto.h"
#include <openssl/crypto.h>
#include <openssl/evp.h>
#include <openssl/rand.h>
#include <array>
#include <sstream>
#include <stdexcept>
#include <vector>
namespace identity {
namespace {
constexpr std::size_t kSaltBytes = 16;
constexpr std::size_t kKeyBytes = 64;
constexpr std::size_t kMaxPasswordBytes = 4096;
std::string decode_base64(std::string value) {
    // Stored Node hashes use padded base64, not JOSE's unpadded base64url.
    while (!value.empty() && value.back() == '=') value.pop_back();
    for (auto& c : value) { if (c == '+') c = '-'; else if (c == '/') c = '_'; }
    return unbase64url(value);
}
std::string encode_base64(const unsigned char* bytes, std::size_t size) {
    // Node writes standard padded base64 into the stored hash.
    std::string encoded(4 * ((size + 2) / 3), '\0');
    int written = EVP_EncodeBlock(reinterpret_cast<unsigned char*>(encoded.data()),
        bytes, static_cast<int>(size));
    if (written < 0) throw std::runtime_error("base64 encoding failed");
    encoded.resize(static_cast<std::size_t>(written));
    return encoded;
}
bool derive(const std::string& password, const unsigned char* salt, std::size_t salt_size,
    unsigned char* key, std::size_t key_size) {
    return EVP_PBE_scrypt(password.data(), password.size(), salt, salt_size,
        131072, 8, 1, 256 * 1024 * 1024, key, key_size) == 1;
}
}  // namespace
bool verify_password(const std::string& password, const std::string& encoded) {
    try {
        std::istringstream stream(encoded);
        std::vector<std::string> fields;
        for (std::string field; std::getline(stream, field, '$');) fields.push_back(field);
        if (fields.size() != 6 || fields[0] != "scrypt" || fields[1] != "131072" ||
            fields[2] != "8" || fields[3] != "1") return false;
        auto salt = decode_base64(fields[4]), expected = decode_base64(fields[5]);
        if (salt.size() != kSaltBytes || expected.size() != kKeyBytes ||
            password.size() > kMaxPasswordBytes) return false;
        std::array<unsigned char, kKeyBytes> actual{};
        bool derived = derive(password, reinterpret_cast<const unsigned char*>(salt.data()),
            salt.size(), actual.data(), actual.size());
        bool matches = derived && CRYPTO_memcmp(actual.data(), expected.data(), actual.size()) == 0;
        OPENSSL_cleanse(actual.data(), actual.size());
        return matches;
    } catch (const std::exception&) { return false; }
}
std::string hash_password(const std::string& password) {
    if (password.empty() || password.size() > kMaxPasswordBytes ||
        password.find('\0') != std::string::npos)
        throw std::invalid_argument("invalid password for hashing");
    std::array<unsigned char, kSaltBytes> salt{};
    std::array<unsigned char, kKeyBytes> key{};
    if (RAND_bytes(salt.data(), salt.size()) != 1)
        throw std::runtime_error("CSPRNG unavailable");
    bool derived = derive(password, salt.data(), salt.size(), key.data(), key.size());
    std::string encoded;
    if (derived) {
        encoded = "scrypt$131072$8$1$" + encode_base64(salt.data(), salt.size()) +
            "$" + encode_base64(key.data(), key.size());
    }
    OPENSSL_cleanse(key.data(), key.size());
    if (!derived) throw std::runtime_error("scrypt derivation failed");
    return encoded;
}
}  // namespace identity
