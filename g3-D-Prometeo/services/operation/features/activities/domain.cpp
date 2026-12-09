#include "domain.h"
#include "../auth/domain.h"
#include <charconv>
namespace operation {
Json::Value activity_json(const Activity& activity) {
    Json::Value value;
    value["id"] = Json::Int64(activity.id);
    value["authorId"] = activity.author_id;
    value["author"] = activity.author_name;
    value["type"] = activity.type;
    value["modification"] = activity.modification;
    value["hallId"] = activity.hall_id ? Json::Value(*activity.hall_id)
                                       : Json::Value(Json::nullValue);
    value["createdAt"] = activity.created_at;
    return value;
}
Json::Value activities_json(const std::vector<Activity>& activities) {
    Json::Value body;
    body["activities"] = Json::Value(Json::arrayValue);
    for (const auto& activity : activities)
        body["activities"].append(activity_json(activity));
    return body;
}
int parse_activity_limit(const std::string& raw) {
    int limit = 0;
    auto [end, error] = std::from_chars(raw.data(), raw.data() + raw.size(), limit);
    if (raw.empty() || error != std::errc{} || end != raw.data() + raw.size() ||
        limit < 1 || limit > 100)
        throw AuthError(400, "VALIDATION_ERROR");
    return limit;
}
}  // namespace operation
