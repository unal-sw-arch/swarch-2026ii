#include "domain.h"
namespace operation {
namespace {
bool visible_to(const ValidatedProof& principal, const Hall& hall) {
    if (principal.role == Role::Admin) return true;
    return hall.assigned && !hall.hidden;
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
}  // namespace operation
