#include "crypto.h"
#include <jwt-cpp/traits/open-source-parsers-jsoncpp/defaults.h>
#include <openssl/core_names.h>
#include <openssl/pem.h>
#include <openssl/rand.h>
#include <algorithm>
#include <stdexcept>

namespace realtime {
namespace {
using Bio = std::unique_ptr<BIO, decltype(&BIO_free)>;

void require(bool value) {
    if (!value) throw std::invalid_argument("invalid cryptographic input");
}

std::string bn_parameter(EVP_PKEY* key, const char* parameter, int width = 0) {
    BIGNUM* raw = nullptr;
    require(EVP_PKEY_get_bn_param(key, parameter, &raw) == 1);
    std::unique_ptr<BIGNUM, decltype(&BN_free)> bn(raw, BN_free);
    auto size = width ? width : BN_num_bytes(bn.get());
    std::string bytes(size, '\0');
    require(BN_bn2binpad(bn.get(), reinterpret_cast<unsigned char*>(bytes.data()), size) == size);
    return base64url(bytes);
}
}

std::string base64url(std::string_view bytes) {
    if (bytes.empty()) return {};
    require(bytes.size() <= 1024 * 1024);
    std::string encoded(4 * ((bytes.size() + 2) / 3) + 1, '\0');
    int size = EVP_EncodeBlock(reinterpret_cast<unsigned char*>(encoded.data()),
        reinterpret_cast<const unsigned char*>(bytes.data()), bytes.size());
    require(size > 0);
    encoded.resize(size);
    while (encoded.back() == '=') encoded.pop_back();
    for (auto& c : encoded) {
        if (c == '+') c = '-';
        else if (c == '/') c = '_';
    }
    return encoded;
}

std::string unbase64url(const std::string& value) {
    require(!value.empty() && value.size() <= 1024 * 1024 && value.size() % 4 != 1);
    require(std::all_of(value.begin(), value.end(), [](unsigned char c) {
        return (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') ||
            (c >= '0' && c <= '9') || c == '-' || c == '_';
    }));
    auto padded = value;
    for (auto& c : padded) {
        if (c == '-') c = '+';
        else if (c == '_') c = '/';
    }
    auto pad_size = (4 - padded.size() % 4) % 4;
    padded.append(pad_size, '=');
    std::string decoded(padded.size() / 4 * 3, '\0');
    int size = EVP_DecodeBlock(reinterpret_cast<unsigned char*>(decoded.data()),
        reinterpret_cast<const unsigned char*>(padded.data()), padded.size());
    require(size >= static_cast<int>(pad_size));
    decoded.resize(size - pad_size);
    require(base64url(decoded) == value);
    return decoded;
}

std::string sha256url(std::string_view value) {
    unsigned char digest[EVP_MAX_MD_SIZE];
    unsigned int size = 0;
    require(EVP_Digest(value.data(), value.size(), digest, &size, EVP_sha256(), nullptr) == 1);
    return base64url({reinterpret_cast<const char*>(digest), size});
}

std::string new_correlation_id() {
    unsigned char bytes[16];
    require(RAND_bytes(bytes, sizeof(bytes)) == 1);
    return base64url({reinterpret_cast<const char*>(bytes), sizeof(bytes)});
}

std::string json_compact(const Json::Value& value) {
    Json::StreamWriterBuilder builder;
    builder["indentation"] = "";
    builder["commentStyle"] = "None";
    return Json::writeString(builder, value);
}

Json::Value strict_json(const std::string& value) {
    Json::CharReaderBuilder builder;
    builder["allowComments"] = false;
    builder["collectComments"] = false;
    builder["allowTrailingCommas"] = false;
    builder["failIfExtra"] = true;
    builder["rejectDupKeys"] = true;
    builder["stackLimit"] = 32;
    std::unique_ptr<Json::CharReader> reader(builder.newCharReader());
    Json::Value result;
    require(reader->parse(value.data(), value.data() + value.size(), &result, nullptr));
    return result;
}

Key read_private_key(const std::string& pem) {
    Bio bio(BIO_new_mem_buf(pem.data(), pem.size()), BIO_free);
    require(static_cast<bool>(bio));
    Key key(PEM_read_bio_PrivateKey(bio.get(), nullptr,
        [](char*, int, int, void*) { return 0; }, nullptr), EVP_PKEY_free);
    require(static_cast<bool>(key));
    return key;
}

Key read_public_key(const std::string& pem) {
    Bio bio(BIO_new_mem_buf(pem.data(), pem.size()), BIO_free);
    require(static_cast<bool>(bio));
    Key key(PEM_read_bio_PUBKEY(bio.get(), nullptr, nullptr, nullptr), EVP_PKEY_free);
    require(static_cast<bool>(key));
    return key;
}

std::string public_pem(EVP_PKEY* key) {
    Bio bio(BIO_new(BIO_s_mem()), BIO_free);
    require(bio && PEM_write_bio_PUBKEY(bio.get(), key) == 1);
    char* data = nullptr;
    auto size = BIO_get_mem_data(bio.get(), &data);
    require(size > 0);
    return {data, static_cast<size_t>(size)};
}

Json::Value public_jwk(EVP_PKEY* key) {
    Json::Value result;
    if (EVP_PKEY_is_a(key, "RSA")) {
        result["kty"] = "RSA";
        result["n"] = bn_parameter(key, OSSL_PKEY_PARAM_RSA_N);
        result["e"] = bn_parameter(key, OSSL_PKEY_PARAM_RSA_E);
        return result;
    }
    require(EVP_PKEY_is_a(key, "EC") && EVP_PKEY_get_bits(key) == 256);
    result["kty"] = "EC";
    result["crv"] = "P-256";
    result["x"] = bn_parameter(key, OSSL_PKEY_PARAM_EC_PUB_X, 32);
    result["y"] = bn_parameter(key, OSSL_PKEY_PARAM_EC_PUB_Y, 32);
    return result;
}

std::string p256_public_pem(const Json::Value& jwk) {
    require(jwk.isObject() && jwk["kty"] == "EC" && jwk["crv"] == "P-256");
    for (const auto* field : {"d", "p", "q", "dp", "dq", "qi", "oth", "k"})
        require(!jwk.isMember(field));
    require(jwk["x"].isString() && jwk["y"].isString());
    require(unbase64url(jwk["x"].asString()).size() == 32 &&
        unbase64url(jwk["y"].asString()).size() == 32);
    if (jwk.isMember("alg")) require(jwk["alg"] == "ES256");
    auto pem = jwt::helper::create_public_key_from_ec_components("P-256",
        jwk["x"].asString(), jwk["y"].asString(), unbase64url);
    Bio bio(BIO_new_mem_buf(pem.data(), pem.size()), BIO_free);
    Key key(PEM_read_bio_PUBKEY(bio.get(), nullptr, nullptr, nullptr), EVP_PKEY_free);
    require(static_cast<bool>(key));
    std::unique_ptr<EVP_PKEY_CTX, decltype(&EVP_PKEY_CTX_free)> context(
        EVP_PKEY_CTX_new(key.get(), nullptr), EVP_PKEY_CTX_free);
    require(context && EVP_PKEY_public_check(context.get()) == 1);
    return pem;
}

std::string thumbprint(const Json::Value& jwk) {
    // RFC 7638: only the required EC members, lexicographically ordered.
    Json::Value canonical;
    for (const auto* field : {"crv", "kty", "x", "y"}) {
        require(jwk[field].isString());
        canonical[field] = jwk[field];
    }
    return sha256url(json_compact(canonical));
}
}
