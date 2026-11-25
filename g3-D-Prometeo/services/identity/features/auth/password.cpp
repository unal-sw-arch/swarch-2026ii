#include "password.h"
#include "crypto.h"
#include <openssl/crypto.h>
#include <array>
#include <sstream>
#include <vector>
namespace identity {
namespace {
std::string decode_base64(std::string value) {
    // Stored Node hashes use padded base64, not JOSE's unpadded base64url.
    while (!value.empty() && value.back() == '=') value.pop_back();
    for (auto& c : value) { if (c == '+') c = '-'; else if (c == '/') c = '_'; }
    return unbase64url(value);
}
}
bool verify_password(const std::string& password, const std::string& encoded) {
    try {
        std::istringstream stream(encoded);
        std::vector<std::string> fields;
        for (std::string field; std::getline(stream, field, '$');) fields.push_back(field);
        if (fields.size() != 6 || fields[0] != "scrypt" || fields[1] != "131072" ||
            fields[2] != "8" || fields[3] != "1") return false;
        auto salt = decode_base64(fields[4]), expected = decode_base64(fields[5]);
        if (salt.size() != 16 || expected.size() != 64 || password.size() > 4096) return false;
        std::array<unsigned char, 64> actual{};
        bool derived = EVP_PBE_scrypt(password.data(), password.size(),
            reinterpret_cast<const unsigned char*>(salt.data()), salt.size(),
            131072, 8, 1, 256 * 1024 * 1024, actual.data(), actual.size()) == 1;
        bool matches = derived && CRYPTO_memcmp(actual.data(), expected.data(), actual.size()) == 0;
        OPENSSL_cleanse(actual.data(), actual.size());
        return matches;
    } catch (const std::exception&) { return false; }
}
}
