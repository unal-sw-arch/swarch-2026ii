#include "messages.h"
#include "features/auth/crypto.h"
#include <limits>
#include <stdexcept>

namespace realtime {
namespace {
bool positive_int(const Json::Value& value) {
    return (value.type() == Json::intValue || value.type() == Json::uintValue) &&
        value.isInt64() && value.asInt64() > 0 &&
        value.asInt64() <= std::numeric_limits<int>::max();
}
}

ClientMessage parse_client_message(const std::string& body) {
    try {
        auto json = strict_json(body);
        if (!json.isObject() || !json["type"].isString())
            return {ClientMessageType::invalid, 0, "INVALID_MESSAGE"};
        const auto type = json["type"].asString();
        if (type == "ping") {
            if (json.size() != 1) return {ClientMessageType::invalid, 0, "INVALID_MESSAGE"};
            return {ClientMessageType::ping, 0, ""};
        }
        if (type == "subscribe" || type == "unsubscribe") {
            if (json.size() != 2 || !json.isMember("hallId") || !positive_int(json["hallId"]))
                return {ClientMessageType::invalid, 0, "INVALID_MESSAGE"};
            const auto kind = type == "subscribe" ? ClientMessageType::subscribe
                                                  : ClientMessageType::unsubscribe;
            return {kind, static_cast<int>(json["hallId"].asInt64()), ""};
        }
        return {ClientMessageType::unknown, 0, "UNKNOWN_TYPE"};
    } catch (const std::exception&) {
        return {ClientMessageType::invalid, 0, "INVALID_MESSAGE"};
    }
}
}
