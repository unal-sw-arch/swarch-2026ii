#include "session_contract.h"
#include "features/auth/crypto.h"
#include <openssl/rand.h>
#include <algorithm>
#include <limits>
#include <stdexcept>

namespace realtime {
namespace {
void require(bool value) {
    if (!value) throw std::invalid_argument("invalid session contract");
}
std::string string_field(const Json::Value& body, const char* name) {
    require(body[name].isString());
    auto value = body[name].asString();
    require(!value.empty() && value.find('\0') == std::string::npos);
    return value;
}
Timestamp integer_field(const Json::Value& body, const char* name) {
    const auto& value = body[name];
    require((value.type() == Json::intValue || value.type() == Json::uintValue) &&
        value.isInt64());
    return value.asInt64();
}
}

std::string make_session_query(const std::string& sid, const std::string& correlation_id) {
    require(sid.size() == 43 && unbase64url(sid).size() == 32);
    require(!correlation_id.empty() && correlation_id.size() <= 234);
    require(std::all_of(correlation_id.begin(), correlation_id.end(), [](unsigned char c) {
        return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') ||
            (c >= '0' && c <= '9') || c == '-' || c == '_';
    }));
    Json::Value body(Json::objectValue);
    body["sid"] = sid;
    body["correlation_id"] = correlation_id;
    return json_compact(body);
}

SessionReply parse_session_reply(const std::string& body, const std::string& expected_correlation) {
    auto json = strict_json(body);
    require(json.isObject());
    auto correlation = string_field(json, "correlation_id");
    require(correlation == expected_correlation);
    auto status = string_field(json, "status");
    SessionReply reply{correlation, status, std::nullopt};
    if (status == "ACTIVE") {
        require(json.size() == 6);
        auto user_id = integer_field(json, "user_id");
        auto expires_at = integer_field(json, "expires_at");
        auto username = string_field(json, "username");
        auto client = string_field(json, "client");
        require(user_id > 0 && user_id <= std::numeric_limits<int>::max() &&
            expires_at > 0);
        require(client == "admin" || client == "operational");
        reply.session = IdentitySession{static_cast<int>(user_id), username, client, expires_at};
        return reply;
    }
    require(status == "INVALID_SESSION" || status == "INVALID_REQUEST" ||
        status == "UNAVAILABLE");
    require(json.size() == 2);
    return reply;
}

std::string new_correlation_id() {
    unsigned char bytes[16];
    if (RAND_bytes(bytes, sizeof(bytes)) != 1)
        throw std::runtime_error("CSPRNG unavailable");
    return base64url({reinterpret_cast<const char*>(bytes), sizeof(bytes)});
}
}
