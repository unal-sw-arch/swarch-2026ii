#include "domain.h"
#include <cmath>
#include <initializer_list>
namespace operation {
namespace {
bool visible_to(const ValidatedProof& principal, const Hall& hall) {
    if (principal.role == Role::Admin) return true;
    return hall.assigned && !hall.hidden;
}
void require_fields(const Json::Value& body, std::initializer_list<const char*> required,
                    std::initializer_list<const char*> optional = {}) {
    if (!body.isObject()) throw AuthError(400, "INVALID_JSON");
    for (auto it = body.begin(); it != body.end(); ++it) {
        bool known = false;
        for (const auto* field : required)
            if (it.name() == field) { known = true; break; }
        for (const auto* field : optional)
            if (it.name() == field) { known = true; break; }
        if (!known) throw AuthError(400, "INVALID_JSON");
    }
    for (const auto* field : required)
        if (!body.isMember(field)) throw AuthError(400, "INVALID_JSON");
}
void require_exact(const Json::Value& body, std::initializer_list<const char*> fields) {
    require_fields(body, fields);
    if (body.size() != fields.size()) throw AuthError(400, "INVALID_JSON");
}
double numeric(const Json::Value& value) {
    if (!value.isNumeric()) throw AuthError(400, "INVALID_JSON");
    double parsed = value.asDouble();
    if (!std::isfinite(parsed)) throw AuthError(400, "VALIDATION_ERROR");
    return parsed;
}
std::string identifier(const Json::Value& value) {
    if (!value.isString()) throw AuthError(400, "INVALID_JSON");
    auto text = value.asString();
    if (text.empty() || text.find('\0') != std::string::npos)
        throw AuthError(400, "VALIDATION_ERROR");
    return text;
}
int positive_int_field(const Json::Value& body, const char* field) {
    require_exact(body, {field});
    const auto& value = body[field];
    if ((value.type() != Json::intValue && value.type() != Json::uintValue) || !value.isInt64())
        throw AuthError(400, "INVALID_JSON");
    auto number = value.asInt64();
    if (number < 1 || number > 2147483647) throw AuthError(400, "INVALID_JSON");
    return static_cast<int>(number);
}
}  // namespace
bool can_list_hall(const ValidatedProof& principal, const Hall& hall) {
    return visible_to(principal, hall);
}
bool can_view_layout(const ValidatedProof& principal, const Hall& hall) {
    return visible_to(principal, hall);
}
bool can_edit_layout(const ValidatedProof& principal, const Hall& hall) {
    return visible_to(principal, hall);
}
Json::Value hall_json(const Hall& hall) {
    Json::Value value;
    value["id"] = hall.id;
    value["name"] = hall.name;
    value["hidden"] = hall.hidden;
    return value;
}
namespace {
Json::Value geometry(double x, double y, double width, double height, double rotation) {
    Json::Value value;
    value["x"] = x;
    value["y"] = y;
    value["width"] = width;
    value["height"] = height;
    value["rotation"] = rotation;
    return value;
}
}  // namespace
Json::Value table_json(const Table& table) {
    auto value = geometry(table.x, table.y, table.width, table.height, table.rotation);
    value["id"] = table.id;
    value["identifier"] = table.identifier;
    return value;
}
Json::Value wall_json(const Wall& wall) {
    auto value = geometry(wall.x, wall.y, wall.width, wall.height, wall.rotation);
    value["id"] = wall.id;
    return value;
}
Json::Value table_update_json(const Table& table, long long layout_version) {
    Json::Value value;
    value["table"] = table_json(table);
    value["layoutVersion"] = Json::Value(static_cast<Json::Int64>(layout_version));
    return value;
}
Json::Value wall_update_json(const Wall& wall, long long layout_version) {
    Json::Value value;
    value["wall"] = wall_json(wall);
    value["layoutVersion"] = Json::Value(static_cast<Json::Int64>(layout_version));
    return value;
}
Json::Value group_json(const Group& group) {
    Json::Value value;
    value["id"] = group.id;
    value["visibleIdentifier"] = group.visible_identifier;
    value["tableIds"] = Json::Value(Json::arrayValue);
    for (int table_id : group.table_ids) value["tableIds"].append(table_id);
    return value;
}
Json::Value employee_ids_json(const std::vector<int>& user_ids) {
    Json::Value body;
    body["userIds"] = Json::Value(Json::arrayValue);
    for (int user_id : user_ids) body["userIds"].append(user_id);
    return body;
}
Json::Value employee_assignments_json(const std::vector<UserAssignments>& employees) {
    Json::Value body;
    body["employees"] = Json::Value(Json::arrayValue);
    for (const auto& employee : employees) {
        Json::Value row;
        row["userId"] = employee.user_id;
        row["hallIds"] = Json::Value(Json::arrayValue);
        for (int hall_id : employee.hall_ids) row["hallIds"].append(hall_id);
        body["employees"].append(row);
    }
    return body;
}
Json::Value layout_json(const Layout& layout) {
    Json::Value body;
    body["layoutVersion"] = Json::Int64(layout.layout_version);
    body["permissionsVersion"] = Json::Int64(layout.permissions_version);
    body["ordersVersion"] = Json::Int64(layout.orders_version);
    body["hall"] = hall_json(layout.hall);
    body["tables"] = Json::Value(Json::arrayValue);
    for (const auto& table : layout.tables) body["tables"].append(table_json(table));
    body["walls"] = Json::Value(Json::arrayValue);
    for (const auto& wall : layout.walls) body["walls"].append(wall_json(wall));
    body["groups"] = Json::Value(Json::arrayValue);
    for (const auto& group : layout.groups) body["groups"].append(group_json(group));
    return body;
}
Json::Value versions_json(const HallVersions& versions) {
    Json::Value body;
    body["hallId"] = versions.hall.id;
    body["layoutVersion"] = Json::Int64(versions.layout_version);
    body["permissionsVersion"] = Json::Int64(versions.permissions_version);
    body["ordersVersion"] = Json::Int64(versions.orders_version);
    return body;
}
std::string parse_create_hall(const Json::Value& body) {
    require_exact(body, {"name"});
    const auto& value = body["name"];
    if (!value.isString()) throw AuthError(400, "INVALID_JSON");
    auto name = value.asString();
    if (name.empty() || name.find('\0') != std::string::npos)
        throw AuthError(400, "VALIDATION_ERROR");
    return name;
}
bool parse_update_hall(const Json::Value& body) {
    require_exact(body, {"hidden"});
    const auto& value = body["hidden"];
    if (!value.isBool()) throw AuthError(400, "INVALID_JSON");
    return value.asBool();
}
int parse_assignment_user(const Json::Value& body) {
    return positive_int_field(body, "userId");
}
namespace {
WallDraft parse_geometry(const Json::Value& body) {
    WallDraft draft{numeric(body["x"]), numeric(body["y"]), numeric(body["width"]),
        numeric(body["height"]), body.isMember("rotation") ? numeric(body["rotation"]) : 0.0};
    if (draft.width <= 0 || draft.height <= 0 || draft.rotation < 0 || draft.rotation >= 360)
        throw AuthError(400, "VALIDATION_ERROR");
    return draft;
}
}  // namespace
TableDraft parse_create_table(const Json::Value& body) {
    require_fields(body, {"identifier", "x", "y", "width", "height"}, {"rotation"});
    auto draft = parse_geometry(body);
    return {identifier(body["identifier"]), draft.x, draft.y, draft.width,
        draft.height, draft.rotation};
}
WallDraft parse_create_wall(const Json::Value& body) {
    require_fields(body, {"x", "y", "width", "height"}, {"rotation"});
    return parse_geometry(body);
}
std::string parse_create_group(const Json::Value& body) {
    require_exact(body, {"visibleIdentifier"});
    return identifier(body["visibleIdentifier"]);
}
int parse_group_table(const Json::Value& body) {
    return positive_int_field(body, "tableId");
}
GeometryPatch parse_geometry_patch(const Json::Value& body) {
    require_fields(body, {}, {"x", "y", "width", "height", "rotation", "version"});
    GeometryPatch patch;
    if (body.isMember("x")) patch.x = numeric(body["x"]);
    if (body.isMember("y")) patch.y = numeric(body["y"]);
    if (body.isMember("width")) patch.width = numeric(body["width"]);
    if (body.isMember("height")) patch.height = numeric(body["height"]);
    if (body.isMember("rotation")) patch.rotation = numeric(body["rotation"]);
    if (body.isMember("version")) {
        const auto& value = body["version"];
        if ((value.type() != Json::intValue && value.type() != Json::uintValue) ||
            !value.isInt64())
            throw AuthError(400, "INVALID_JSON");
        auto version = value.asInt64();
        if (version < 1 || version > 2147483647) throw AuthError(400, "INVALID_JSON");
        patch.version = static_cast<int>(version);
    }
    if (patch.width && *patch.width <= 0) throw AuthError(400, "VALIDATION_ERROR");
    if (patch.height && *patch.height <= 0) throw AuthError(400, "VALIDATION_ERROR");
    if (patch.rotation && (*patch.rotation < 0 || *patch.rotation >= 360))
        throw AuthError(400, "VALIDATION_ERROR");
    if (!patch.has_geometry()) throw AuthError(400, "VALIDATION_ERROR");
    return patch;
}
}  // namespace operation
