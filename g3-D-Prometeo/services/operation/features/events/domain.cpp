#include "domain.h"
#include <algorithm>
#include <array>
#include <ctime>
namespace operation {
namespace {
const std::array<const char*, 27> kinds{
    "hall.created", "hall.hidden", "hall.shown",
    "employee.assigned", "employee.removed",
    "table.created", "table.updated", "table.deleted",
    "wall.created", "wall.updated", "wall.deleted",
    "group.created", "group.deleted",
    "group.member_added", "group.member_removed",
    "order.created", "order.item_added", "order.item_updated",
    "order.item_removed", "order.delivered", "order.transferred",
    "order.payment_added", "order.closed",
    "order.accounts_changed", "order.account_paid",
    "order.delivery_undone", "order.updated"};
bool supported(const std::string& kind) {
    return std::any_of(kinds.begin(), kinds.end(),
        [&](const char* candidate) { return kind == candidate; });
}
}  // namespace
const std::vector<std::string>& operation_event_kinds() {
    static const std::vector<std::string> values(kinds.begin(), kinds.end());
    return values;
}
std::string rfc3339_utc(Timestamp occurred_at) {
    std::time_t seconds = static_cast<std::time_t>(occurred_at);
    std::tm utc{};
    if (gmtime_r(&seconds, &utc) == nullptr) throw std::invalid_argument("invalid occurredAt");
    std::array<char, 21> buffer{};
    if (std::strftime(buffer.data(), buffer.size(), "%Y-%m-%dT%H:%M:%SZ", &utc) == 0)
        throw std::invalid_argument("invalid occurredAt");
    return buffer.data();
}
Json::Value operation_event(int hall_id, long long layout_version,
    long long permissions_version, long long orders_version,
    const std::string& kind, std::optional<int> entity_id,
    const Json::Value& fields, Timestamp occurred_at) {
    if (!supported(kind)) throw std::invalid_argument("unknown operation event kind");
    Json::Value event(Json::objectValue);
    event["hallId"] = hall_id;
    event["layoutVersion"] = Json::Value(static_cast<Json::Int64>(layout_version));
    event["permissionsVersion"] = Json::Value(static_cast<Json::Int64>(permissions_version));
    event["ordersVersion"] = Json::Value(static_cast<Json::Int64>(orders_version));
    event["kind"] = kind;
    event["entityId"] = entity_id ? Json::Value(*entity_id) : Json::Value(Json::nullValue);
    event["fields"] = fields;
    event["occurredAt"] = rfc3339_utc(occurred_at);
    return event;
}
}  // namespace operation
