#pragma once
#include <string>
#include <json/json.h>
namespace test {
std::string private_key(bool rsa = false);
Json::Value public_key(const std::string& pem);
std::string proof(const std::string& pem, Json::Value payload,
    Json::Value jwk = {}, const std::string& type = "dpop+jwt");
Json::Value proof_claims(std::int64_t now, const std::string& jti = "proof-1",
    const std::string& method = "POST",
    const std::string& url = "https://localhost:8443/api/v1/auth/login");
std::string password_hash(const std::string& password);
}
