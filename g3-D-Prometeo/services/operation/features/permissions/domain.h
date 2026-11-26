#pragma once
#include <json/json.h>
#include <optional>
#include <string>
namespace operation {
// P5b-contract request body: exactly
// {"correlation_id":"...","userId":>0,"hallId":>0}. The AMQP property must
// carry the same correlation value.
struct PermissionRequest {
    std::string correlation_id;
    int user_id;
    int hall_id;
};
// 1..200 ASCII [A-Za-z0-9_-] characters. Only these values are echoed into a
// reply routing key; anything else is acknowledged without a reply.
bool routable_correlation(const std::string& value);
std::optional<PermissionRequest> parse_permission_request(
    const std::string& body, const std::string& property_correlation);
std::string permission_reply_routing(const std::string& correlation_id);

// Read-only permission state for one (userId, hallId). `assigned` is exactly
// membership in employee_halls; operation stores no identity roles.
struct PermissionSnapshot {
    bool assigned;
    bool hidden;
    long long layout_version;
    long long permissions_version;
};
enum class PermissionStatus { Authorized, Denied, Unavailable };
struct PermissionReply {
    std::string correlation_id;
    PermissionStatus status;
    int hall_id;
    bool assigned;
    bool hidden;
    long long layout_version;
    long long permissions_version;
};
// A snapshot authorizes only an assigned user. Hiding is reported, not denied
// here: the waiter/hidden business decision belongs to realtime. An
// administrator may subscribe regardless of assignment because realtime knows
// the role, while operation's database has no users or roles.
PermissionReply snapshot_reply(
    const std::string& correlation_id, int hall_id, const PermissionSnapshot& snapshot);
// A missing hall is a business denial, never an AMQP 404.
PermissionReply missing_hall_reply(const std::string& correlation_id, int hall_id);
// Invalid request, database failure or validation failure.
PermissionReply unavailable_reply(const std::string& correlation_id, int hall_id);
Json::Value permission_reply_json(const PermissionReply& reply);
}  // namespace operation
