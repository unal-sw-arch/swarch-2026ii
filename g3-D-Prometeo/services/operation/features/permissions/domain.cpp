#include "domain.h"
#include "features/auth/crypto.h"
#include <algorithm>
namespace operation {
namespace {
const std::string reply_prefix = "prometeo.operation.permissions.";
bool positive_int(const Json::Value& value) {
    return value.isInt() && value.asInt() > 0;
}
Json::Value reply_base(const PermissionReply& reply) {
    Json::Value result(Json::objectValue);
    result["correlation_id"] = reply.correlation_id;
    result["status"] = reply.status == PermissionStatus::Authorized ? "AUTHORIZED"
        : reply.status == PermissionStatus::Denied ? "DENIED" : "UNAVAILABLE";
    result["hallId"] = reply.hall_id;
    result["assigned"] = reply.assigned;
    result["hidden"] = reply.hidden;
    result["layoutVersion"] = Json::Int64(reply.layout_version);
    result["permissionsVersion"] = Json::Int64(reply.permissions_version);
    return result;
}
}  // namespace
bool routable_correlation(const std::string& value) {
    return !value.empty() && value.size() <= 200 &&
        std::all_of(value.begin(), value.end(), [](unsigned char c) {
            return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') ||
                (c >= '0' && c <= '9') || c == '-' || c == '_';
        });
}
std::optional<PermissionRequest> parse_permission_request(
    const std::string& body, const std::string& property_correlation) {
    try {
        auto json = strict_json(body);
        if (!json.isObject() || json.size() != 3 ||
            !json["correlation_id"].isString() ||
            json["correlation_id"].asString() != property_correlation ||
            !routable_correlation(property_correlation) ||
            !positive_int(json["userId"]) || !positive_int(json["hallId"]))
            return std::nullopt;
        return PermissionRequest{property_correlation, json["userId"].asInt(),
                                 json["hallId"].asInt()};
    } catch (const std::exception&) {
        return std::nullopt;
    }
}
std::string permission_reply_routing(const std::string& correlation_id) {
    return reply_prefix + correlation_id;
}
PermissionReply snapshot_reply(
    const std::string& correlation_id, int hall_id, const PermissionSnapshot& snapshot) {
    return PermissionReply{correlation_id,
        snapshot.assigned ? PermissionStatus::Authorized : PermissionStatus::Denied,
        hall_id, snapshot.assigned, snapshot.hidden,
        snapshot.layout_version, snapshot.permissions_version};
}
PermissionReply missing_hall_reply(const std::string& correlation_id, int hall_id) {
    return PermissionReply{correlation_id, PermissionStatus::Denied, hall_id,
        false, false, 0, 0};
}
PermissionReply unavailable_reply(const std::string& correlation_id, int hall_id) {
    return PermissionReply{correlation_id, PermissionStatus::Unavailable, hall_id,
        false, false, 0, 0};
}
Json::Value permission_reply_json(const PermissionReply& reply) {
    return reply_base(reply);
}
}  // namespace operation
