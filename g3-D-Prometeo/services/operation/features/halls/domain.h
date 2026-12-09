#pragma once
#include "../auth/domain.h"
#include <json/json.h>
#include <optional>
#include <string>
#include <vector>
namespace operation {
struct Hall {
    int id;
    std::string name;
    bool hidden;
    bool assigned;  // Present in employee_halls for the authenticated user.
    long long orders_version = 1;
};
struct Table {
    int id;
    std::string identifier;
    double x, y, width, height, rotation;
};
struct Wall {
    int id;
    double x, y, width, height, rotation;
};
struct Group {
    int id;
    std::string visible_identifier;
    std::vector<int> table_ids;
};
// Persistence-neutral drafts: the database owns ids and hall membership.
struct TableDraft {
    std::string identifier;
    double x, y, width, height, rotation;
};
struct WallDraft {
    double x, y, width, height, rotation;
};
struct Layout {
    Hall hall;
    std::vector<Table> tables;
    std::vector<Wall> walls;
    std::vector<Group> groups;
    long long layout_version = 1;
    long long permissions_version = 1;
    long long orders_version = 1;
};
struct HallVersions {
    Hall hall;
    long long layout_version;
    long long permissions_version;
    long long orders_version = 1;
};
// Read-only administrative projection of employee_halls grouped by user.
struct UserAssignments {
    int user_id;
    std::vector<int> hall_ids;
};
Json::Value versions_json(const HallVersions& versions);
// Partial geometry command: only the sent fields change. The optional client
// version is informational; the hall's own layout_version is authoritative.
struct GeometryPatch {
    std::optional<double> x, y, width, height, rotation;
    std::optional<int> version;
    bool has_geometry() const {
        return x || y || width || height || rotation;
    }
};
// Pure authorization rules. Administrators keep every hall and see hidden ones;
// waiters see only assigned, non-hidden halls.
bool can_list_hall(const ValidatedProof& principal, const Hall& hall);
bool can_view_layout(const ValidatedProof& principal, const Hall& hall);
// Geometry edits: administrators always; waiters only in assigned, visible
// halls. The rule is pure so the transport can decide before any write.
bool can_edit_layout(const ValidatedProof& principal, const Hall& hall);
Json::Value hall_json(const Hall& hall);
Json::Value layout_json(const Layout& layout);
Json::Value table_json(const Table& table);
Json::Value wall_json(const Wall& wall);
Json::Value group_json(const Group& group);
Json::Value table_update_json(const Table& table, long long layout_version);
Json::Value wall_update_json(const Wall& wall, long long layout_version);
// Bare, ordered user ids assigned to a hall. No identity fields are available.
Json::Value employee_ids_json(const std::vector<int>& user_ids);
// Users with at least one hall assignment, ordered by userId; hallIds ascending.
Json::Value employee_assignments_json(const std::vector<UserAssignments>& employees);
// Strict write bodies. They reject extra/missing/wrongly typed fields with
// INVALID_JSON, and semantic name/geometry errors with VALIDATION_ERROR.
std::string parse_create_hall(const Json::Value& body);
bool parse_update_hall(const Json::Value& body);
int parse_assignment_user(const Json::Value& body);
TableDraft parse_create_table(const Json::Value& body);
WallDraft parse_create_wall(const Json::Value& body);
std::string parse_create_group(const Json::Value& body);
int parse_group_table(const Json::Value& body);
GeometryPatch parse_geometry_patch(const Json::Value& body);
}  // namespace operation
