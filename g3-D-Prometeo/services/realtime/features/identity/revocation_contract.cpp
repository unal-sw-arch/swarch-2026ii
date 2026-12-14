#include "revocation_contract.h"
#include "features/auth/crypto.h"
#include <limits>
#include <regex>
#include <stdexcept>

namespace realtime {
namespace {
void require(bool value) {
    if (!value) throw std::invalid_argument("invalid session revocation");
}

int integer_field(const Json::Value& body, const char* name) {
    const auto& value = body[name];
    require((value.type() == Json::intValue || value.type() == Json::uintValue) &&
        value.isInt64());
    auto number = value.asInt64();
    require(number > 0 && number <= std::numeric_limits<int>::max());
    return static_cast<int>(number);
}

std::string string_field(const Json::Value& body, const char* name) {
    require(body[name].isString());
    auto value = body[name].asString();
    require(!value.empty() && value.find('\0') == std::string::npos);
    return value;
}
}

SessionRevocation parse_session_revocation(const std::string& body) {
    auto json = strict_json(body);
    require(json.isObject() && json.size() == 4);
    auto sid = string_field(json, "sid");
    require(sid.size() == 43 && unbase64url(sid).size() == 32);
    auto client = string_field(json, "client");
    require(client == "admin" || client == "operational");
    auto revoked_at = string_field(json, "revokedAt");
    static const std::regex timestamp(
        R"(^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$)");
    require(std::regex_match(revoked_at, timestamp));
    return SessionRevocation{sid, integer_field(json, "userId"), client, revoked_at};
}
}
