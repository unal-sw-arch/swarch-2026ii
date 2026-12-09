#pragma once
#include "crypto.h"
#include "domain.h"
#include <jwt-cpp/traits/open-source-parsers-jsoncpp/defaults.h>
namespace identity {
using JsonTraits = jwt::traits::open_source_parsers_jsoncpp;
struct JoseClock {
    Clock clock;
    jwt::date now() const { return jwt::date(std::chrono::seconds(clock())); }
};
struct JoseDocument {
    Json::Value header;
    Json::Value payload;
    jwt::decoded_jwt<JsonTraits> decoded;
};
inline void require_jose(bool valid) {
    if (!valid) throw std::invalid_argument("invalid JOSE input");
}
inline JoseDocument decode_jose(const std::string& token) {
    require_jose(token.size() <= 16384);
    auto first = token.find('.'), last = token.rfind('.');
    require_jose(first != std::string::npos && first != last && token.find('.', first + 1) == last);
    auto header = strict_json(unbase64url(token.substr(0, first)));
    auto payload = strict_json(unbase64url(token.substr(first + 1, last - first - 1)));
    unbase64url(token.substr(last + 1));
    require_jose(header.isObject() && payload.isObject());
    require_jose(!header.isMember("crit") && !header.isMember("b64"));
    return {std::move(header), std::move(payload), jwt::decode(token)};
}
inline std::string string_claim(const Json::Value& object, const char* key) {
    require_jose(object[key].isString() && !object[key].asString().empty());
    auto result = object[key].asString();
    require_jose(result.find('\0') == std::string::npos);
    return result;
}
inline Timestamp time_claim(const Json::Value& object, const char* key) {
    const auto& value = object[key];
    require_jose((value.type() == Json::intValue || value.type() == Json::uintValue) && value.isInt64());
    auto time = value.asInt64();
    // Bound arithmetic, including library NumericDate conversions.
    require_jose(time >= 0 && time <= 253402257600LL);
    return time;
}
}
