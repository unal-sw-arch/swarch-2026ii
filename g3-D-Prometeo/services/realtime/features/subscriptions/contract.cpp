#include "contract.h"
#include "features/auth/crypto.h"
#include <algorithm>
#include <limits>
#include <stdexcept>

namespace realtime {
namespace {
void require(bool value) {
    if (!value) throw std::invalid_argument("invalid permission contract");
}

bool routable_correlation(const std::string& value) {
    return !value.empty() && value.size() <= 200 &&
        std::all_of(value.begin(), value.end(), [](unsigned char c) {
            return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') ||
                (c >= '0' && c <= '9') || c == '-' || c == '_';
        });
}

int integer_field(const Json::Value& body, const char* name, int minimum) {
    const auto& value = body[name];
    require((value.type() == Json::intValue || value.type() == Json::uintValue) &&
        value.isInt64());
    auto number = value.asInt64();
    require(number >= minimum && number <= std::numeric_limits<int>::max());
    return static_cast<int>(number);
}

bool boolean_field(const Json::Value& body, const char* name) {
    require(body[name].isBool());
    return body[name].asBool();
}

std::string string_field(const Json::Value& body, const char* name) {
    require(body[name].isString());
    auto value = body[name].asString();
    require(!value.empty() && value.find('\0') == std::string::npos);
    return value;
}
}

std::string make_permission_query(int user_id, int hall_id,
    const std::string& correlation_id) {
    require(user_id > 0 && hall_id > 0);
    require(routable_correlation(correlation_id));
    Json::Value body(Json::objectValue);
    body["correlation_id"] = correlation_id;
    body["userId"] = user_id;
    body["hallId"] = hall_id;
    return json_compact(body);
}

HallPermission parse_permission_reply(const std::string& body,
    const std::string& expected_correlation, int expected_hall_id) {
    auto json = strict_json(body);
    require(json.isObject() && json.size() == 7);
    auto correlation = string_field(json, "correlation_id");
    require(correlation == expected_correlation);
    auto status = string_field(json, "status");
    require(status == "AUTHORIZED" || status == "DENIED" || status == "UNAVAILABLE");
    auto hall_id = integer_field(json, "hallId", 0);
    require(hall_id == expected_hall_id);
    return HallPermission{correlation, status, hall_id,
        boolean_field(json, "assigned"), boolean_field(json, "hidden"),
        integer_field(json, "layoutVersion", 0),
        integer_field(json, "permissionsVersion", 0)};
}
}
