#pragma once
#include <memory>
#include <string>
#include <string_view>
#include <json/json.h>
#include <openssl/evp.h>

namespace realtime {
using Key = std::unique_ptr<EVP_PKEY, decltype(&EVP_PKEY_free)>;

std::string base64url(std::string_view bytes);
std::string unbase64url(const std::string& value);
std::string sha256url(std::string_view value);
// 16 CSPRNG bytes encoded as unpadded base64url (22 characters).
std::string new_correlation_id();
std::string json_compact(const Json::Value& value);
Json::Value strict_json(const std::string& value);
Key read_private_key(const std::string& pem);
Key read_public_key(const std::string& pem);
std::string public_pem(EVP_PKEY* key);
Json::Value public_jwk(EVP_PKEY* key);
std::string p256_public_pem(const Json::Value& jwk);
std::string thumbprint(const Json::Value& jwk);
}
