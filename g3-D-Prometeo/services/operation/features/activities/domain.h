#pragma once
#include <json/json.h>
#include <optional>
#include <string>
#include <vector>
namespace operation {
// One row of the administrative activity log. Identity lives in another
// database, so the author name is copied when the activity is recorded.
struct Activity {
    long long id;
    int author_id;
    std::string author_name;
    std::optional<int> hall_id;
    std::string type;
    std::string modification;
    std::string created_at;
};

Json::Value activity_json(const Activity& activity);
Json::Value activities_json(const std::vector<Activity>& activities);
// Query `limit` for GET /activities: integer 1..100. The caller applies the
// default of 100 when the parameter is absent.
int parse_activity_limit(const std::string& raw);
}  // namespace operation
