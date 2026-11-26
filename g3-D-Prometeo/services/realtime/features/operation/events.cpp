#include "events.h"
#include "features/auth/crypto.h"
#include <algorithm>
#include <array>
#include <limits>
#include <regex>
#include <stdexcept>

namespace realtime {
namespace {
void require(bool value) {
    if (!value) throw std::invalid_argument("invalid operation event");
}

int integer_field(const Json::Value& body, const char* name, int minimum) {
    const auto& value = body[name];
    require((value.type() == Json::intValue || value.type() == Json::uintValue) &&
        value.isInt64());
    auto number = value.asInt64();
    require(number >= minimum && number <= std::numeric_limits<int>::max());
    return static_cast<int>(number);
}

std::string string_field(const Json::Value& body, const char* name) {
    require(body[name].isString());
    auto value = body[name].asString();
    require(!value.empty() && value.find('\0') == std::string::npos);
    return value;
}

bool known_kind(const std::string& kind) {
    static const std::array<const char*, 27> kinds{
        "hall.created", "hall.hidden", "hall.shown", "employee.assigned",
        "employee.removed", "table.created", "table.updated", "table.deleted",
        "wall.created", "wall.updated", "wall.deleted", "group.created",
        "group.deleted", "group.member_added", "group.member_removed",
        "order.created", "order.item_added", "order.item_updated",
        "order.item_removed", "order.delivered", "order.transferred",
        "order.payment_added", "order.closed",
        "order.accounts_changed", "order.account_paid",
        "order.delivery_undone", "order.updated"};
    return std::any_of(kinds.begin(), kinds.end(),
        [&kind](const char* candidate) { return kind == candidate; });
}
}

OperationEvent parse_operation_event(const std::string& body) {
    auto json = strict_json(body);
    require(json.isObject() && json.size() == 8);
    OperationEvent event;
    event.hall_id = integer_field(json, "hallId", 1);
    event.layout_version = integer_field(json, "layoutVersion", 0);
    event.permissions_version = integer_field(json, "permissionsVersion", 0);
    // Every event, layout included, carries the hall's current positive
    // ordersVersion so clients can order order.* deliveries.
    event.orders_version = integer_field(json, "ordersVersion", 1);
    event.kind = string_field(json, "kind");
    require(known_kind(event.kind));
    require(json.isMember("entityId"));
    const bool hall_event = event.kind == "hall.created" ||
        event.kind == "hall.shown" || event.kind == "hall.hidden";
    if (json["entityId"].isNull())
        require(hall_event);
    else
        event.entity_id = integer_field(json, "entityId", 1);
    require(json.isMember("fields") &&
        (json["fields"].isNull() || json["fields"].isObject()));
    event.fields = json["fields"];
    event.occurred_at = string_field(json, "occurredAt");
    static const std::regex timestamp(
        R"(^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$)");
    require(std::regex_match(event.occurred_at, timestamp));
    return event;
}

std::string event_message(const OperationEvent& event) {
    Json::Value envelope(Json::objectValue);
    envelope["hallId"] = event.hall_id;
    envelope["layoutVersion"] = event.layout_version;
    envelope["permissionsVersion"] = event.permissions_version;
    envelope["ordersVersion"] = event.orders_version;
    envelope["kind"] = event.kind;
    envelope["entityId"] = event.entity_id
        ? Json::Value(*event.entity_id) : Json::Value(Json::nullValue);
    envelope["fields"] = event.fields;
    envelope["occurredAt"] = event.occurred_at;
    Json::Value message(Json::objectValue);
    message["type"] = "event";
    message["event"] = envelope;
    return json_compact(message);
}

bool event_forbids_subscription(const OperationEvent& event, int user_id) {
    if (event.kind == "hall.hidden") return true;
    return event.kind == "employee.removed" && event.entity_id &&
        *event.entity_id == user_id;
}
}
