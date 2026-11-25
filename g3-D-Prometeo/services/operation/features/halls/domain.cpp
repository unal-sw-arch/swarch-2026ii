#include "domain.h"
#include <initializer_list>
namespace operation {
namespace {
bool visible_to(const ValidatedProof& principal, const Hall& hall) {
    if (principal.role == Role::Admin) return true;
    return hall.assigned && !hall.hidden;
}
void require_exact(const Json::Value& body, std::initializer_list<const char*> fields) {
    if (!body.isObject() || body.size() != fields.size()) throw AuthError(400, "INVALID_JSON");
    for (auto it = body.begin(); it != body.end(); ++it) {
        bool known = false;
        for (const auto* field : fields)
            if (it.name() == field) { known = true; break; }
        if (!known) throw AuthError(400, "INVALID_JSON");
    }
}
}  // namespace
bool can_list_hall(const ValidatedProof& principal, const Hall& hall) {
    return visible_to(principal, hall);
}
bool can_view_layout(const ValidatedProof& principal, const Hall& hall) {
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
Json::Value layout_json(const Layout& layout) {
    Json::Value body;
    body["hall"] = hall_json(layout.hall);
    body["tables"] = Json::Value(Json::arrayValue);
    for (const auto& table : layout.tables) {
        auto value = geometry(table.x, table.y, table.width, table.height, table.rotation);
        value["id"] = table.id;
        value["identifier"] = table.identifier;
        body["tables"].append(value);
    }
    body["walls"] = Json::Value(Json::arrayValue);
    for (const auto& wall : layout.walls) {
        auto value = geometry(wall.x, wall.y, wall.width, wall.height, wall.rotation);
        value["id"] = wall.id;
        body["walls"].append(value);
    }
    body["groups"] = Json::Value(Json::arrayValue);
    for (const auto& group : layout.groups) {
        Json::Value value;
        value["id"] = group.id;
        value["visibleIdentifier"] = group.visible_identifier;
        value["tableIds"] = Json::Value(Json::arrayValue);
        for (int table_id : group.table_ids) value["tableIds"].append(table_id);
        body["groups"].append(value);
    }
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
    require_exact(body, {"userId"});
    const auto& value = body["userId"];
    if ((value.type() != Json::intValue && value.type() != Json::uintValue) || !value.isInt64())
        throw AuthError(400, "INVALID_JSON");
    auto user_id = value.asInt64();
    if (user_id < 1 || user_id > 2147483647) throw AuthError(400, "INVALID_JSON");
    return static_cast<int>(user_id);
}
}  // namespace operation
