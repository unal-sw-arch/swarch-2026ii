#pragma once
#include "../auth/domain.h"
#include <json/json.h>
#include <optional>
#include <string>
#include <vector>
namespace operation {
// Closed set of operation event kinds approved by the P4-events contract.
const std::vector<std::string>& operation_event_kinds();
std::string rfc3339_utc(Timestamp occurred_at);
// Persistence-neutral envelope built after COMMIT. `fields` carries only the
// created identifier/geometry or the properties an effective PATCH changed;
// null is valid for deletions and employee changes.
Json::Value operation_event(int hall_id, long long layout_version,
    long long permissions_version, long long orders_version,
    const std::string& kind, std::optional<int> entity_id,
    const Json::Value& fields, Timestamp occurred_at);
}  // namespace operation
