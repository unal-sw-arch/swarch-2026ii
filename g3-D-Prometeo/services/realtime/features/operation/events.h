#pragma once
#include <json/json.h>
#include <optional>
#include <string>

namespace realtime {
// Operation event envelope consumed from `prometeo.operation.events`.
// Hall events (created/shown/hidden) carry a null entityId in the producer.
struct OperationEvent {
    int hall_id = 0;
    int layout_version = 0;
    int permissions_version = 0;
    int orders_version = 0;
    std::string kind;
    std::optional<int> entity_id;
    Json::Value fields;
    std::string occurred_at;
};

// Throws std::invalid_argument unless the body is the exact eight-field
// envelope with a closed kind and well-typed values.
OperationEvent parse_operation_event(const std::string& body);
std::string event_message(const OperationEvent& event);

// `hall.hidden` always removes the subscription; `employee.removed` removes it
// only for the affected user. `employee.assigned` and `hall.shown` never add a
// subscription.
bool event_forbids_subscription(const OperationEvent& event, int user_id);
}
