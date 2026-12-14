#include "features/halls/domain.h"
#include "features/auth/crypto.h"
#include <iostream>
#include <limits>
using namespace operation;
namespace {
void check(bool ok) { if (!ok) throw std::runtime_error("check failed"); }
template <class F> void rejects(F action, int status, const std::string& code) {
    try { action(); } catch (const AuthError& error) {
        check(error.status == status && error.what() == code);
        return;
    }
    throw std::runtime_error("accepted invalid input");
}
ValidatedProof principal(Role role, int user_id = 7) {
    return {role, user_id, "Usuario #" + std::to_string(user_id), "jkt", "jti", 1700000061};
}
Hall hall(int id, bool hidden, bool assigned) {
    return {id, "Hall " + std::to_string(id), hidden, assigned};
}
}  // namespace
int main() {
    try {
        auto admin = principal(Role::Admin, 1), waiter = principal(Role::Waiter);
        auto visible = hall(1, false, true), hidden = hall(2, true, true), other = hall(3, false, false);
        check(can_list_hall(admin, visible) && can_list_hall(admin, hidden) && can_list_hall(admin, other));
        check(can_list_hall(waiter, visible));
        check(!can_list_hall(waiter, hidden));
        check(!can_list_hall(waiter, other));
        check(can_view_layout(admin, visible) && can_view_layout(admin, hidden) && can_view_layout(admin, other));
        check(can_view_layout(waiter, visible));
        check(!can_view_layout(waiter, hidden));
        check(!can_view_layout(waiter, other));
        // P4c: waiters edit layout only in assigned, non-hidden halls.
        check(can_edit_layout(admin, visible) && can_edit_layout(admin, hidden) &&
            can_edit_layout(admin, other));
        check(can_edit_layout(waiter, visible));
        check(!can_edit_layout(waiter, hidden));
        check(!can_edit_layout(waiter, other));
        auto summary = hall_json(hidden);
        check(summary["id"].asInt() == 2 && summary["name"] == "Hall 2" && summary["hidden"].asBool());
        Layout layout{visible,
            {{4, "T4", 1.5, 2, 80, 60, 0}, {5, "T5", 0, 0, 10, 20, 45}},
            {{6, 1, 2, 200, 100, 0}},
            {{7, "G1", {4, 5}}}};
        auto json = layout_json(layout);
        check(json["hall"]["hidden"].asBool() == false);
        check(json["tables"].size() == 2 && json["tables"][1]["identifier"] == "T5");
        check(json["tables"][0]["x"].asDouble() == 1.5 && json["tables"][0]["rotation"].asDouble() == 0);
        check(json["walls"].size() == 1 && json["walls"][0]["width"].asDouble() == 200);
        check(json["groups"].size() == 1 && json["groups"][0]["visibleIdentifier"] == "G1");
        check(json["groups"][0]["tableIds"].size() == 2 && json["groups"][0]["tableIds"][0].asInt() == 4);

        // Strict write bodies: exact fields, exact types and explicit codes.
        check(parse_create_hall(strict_json(R"({"name":"Comedor"})")) == "Comedor");
        check(parse_update_hall(strict_json(R"({"hidden":true})")));
        check(!parse_update_hall(strict_json(R"({"hidden":false})")));
        check(parse_assignment_user(strict_json(R"({"userId":7})")) == 7);
        for (const auto& body : {R"({})", R"({"name":7})", R"({"name":null})",
                 R"({"name":"Comedor","extra":1})"}) {
            rejects([&] { parse_create_hall(strict_json(body)); }, 400, "INVALID_JSON");
        }
        try {
            parse_create_hall(strict_json(R"({"name":"Comedor"}x)"));
            throw std::runtime_error("accepted trailing content");
        } catch (const std::invalid_argument&) {}
        rejects([] { parse_create_hall(strict_json(R"({"name":""})")); }, 400, "VALIDATION_ERROR");
        rejects([] { parse_create_hall(strict_json(R"({"name":"a\u0000b"})")); }, 400, "VALIDATION_ERROR");
        try {
            parse_create_hall(strict_json(R"({"name":"a","name":"b"})"));
            throw std::runtime_error("accepted duplicate key");
        } catch (const std::invalid_argument&) {}
        rejects([] { parse_update_hall(strict_json(R"({})")); }, 400, "INVALID_JSON");
        rejects([] { parse_update_hall(strict_json(R"({"hidden":"true"})")); }, 400, "INVALID_JSON");
        rejects([] { parse_update_hall(strict_json(R"({"hidden":true,"x":1})")); }, 400, "INVALID_JSON");
        rejects([] { parse_assignment_user(strict_json(R"({})")); }, 400, "INVALID_JSON");
        rejects([] { parse_assignment_user(strict_json(R"({"userId":0})")); }, 400, "INVALID_JSON");
        rejects([] { parse_assignment_user(strict_json(R"({"userId":-1})")); }, 400, "INVALID_JSON");
        rejects([] { parse_assignment_user(strict_json(R"({"userId":1.5})")); }, 400, "INVALID_JSON");
        rejects([] { parse_assignment_user(strict_json(R"({"userId":"7"})")); }, 400, "INVALID_JSON");
        rejects([] { parse_assignment_user(strict_json(R"({"userId":7,"x":1})")); }, 400, "INVALID_JSON");

        // P3-3b: layout structure bodies, geometry bounds and response shapes.
        auto created_table = parse_create_table(strict_json(
            R"({"identifier":"T4","x":1.5,"y":2,"width":80,"height":60})"));
        check(created_table.identifier == "T4" && created_table.x == 1.5 && created_table.y == 2);
        check(created_table.width == 80 && created_table.height == 60 && created_table.rotation == 0);
        auto rotated_table = parse_create_table(strict_json(
            R"({"identifier":"T5","x":0,"y":0,"width":10,"height":20,"rotation":359.5})"));
        check(rotated_table.rotation == 359.5);
        auto created_wall = parse_create_wall(strict_json(
            R"({"x":0,"y":0,"width":200,"height":100})"));
        check(created_wall.width == 200 && created_wall.rotation == 0);
        check(parse_create_group(strict_json(R"({"visibleIdentifier":"G1"})")) == "G1");
        check(parse_group_table(strict_json(R"({"tableId":9})")) == 9);
        for (const auto& body : {R"({})", R"({"identifier":"T"})",
                 R"({"identifier":7,"x":0,"y":0,"width":1,"height":1})",
                 R"({"identifier":"T","x":"0","y":0,"width":1,"height":1})",
                 R"({"identifier":"T","x":0,"y":0,"width":1,"height":1,"extra":1})"}) {
            rejects([&] { parse_create_table(strict_json(body)); }, 400, "INVALID_JSON");
        }
        rejects([] { parse_create_table(strict_json(
            R"({"identifier":"","x":0,"y":0,"width":1,"height":1})")); }, 400, "VALIDATION_ERROR");
        rejects([] { parse_create_table(strict_json(
            R"({"identifier":"a\u0000b","x":0,"y":0,"width":1,"height":1})")); },
            400, "VALIDATION_ERROR");
        for (const auto& body : {
                 R"({"identifier":"T","x":0,"y":0,"width":0,"height":1})",
                 R"({"identifier":"T","x":0,"y":0,"width":1,"height":0})",
                 R"({"identifier":"T","x":0,"y":0,"width":-1,"height":1})",
                 R"({"identifier":"T","x":0,"y":0,"width":1,"height":-1})",
                 R"({"identifier":"T","x":0,"y":0,"width":1,"height":1,"rotation":-0.1})",
                 R"({"identifier":"T","x":0,"y":0,"width":1,"height":1,"rotation":360})"}) {
            rejects([&] { parse_create_table(strict_json(body)); }, 400, "VALIDATION_ERROR");
        }
        Json::Value not_finite;
        not_finite["identifier"] = "T";
        not_finite["x"] = 0;
        not_finite["y"] = 0;
        not_finite["width"] = std::numeric_limits<double>::quiet_NaN();
        not_finite["height"] = 1;
        rejects([&] { parse_create_table(not_finite); }, 400, "VALIDATION_ERROR");
        not_finite["width"] = 1;
        not_finite["height"] = std::numeric_limits<double>::infinity();
        rejects([&] { parse_create_table(not_finite); }, 400, "VALIDATION_ERROR");
        not_finite["height"] = 1;
        not_finite["x"] = -std::numeric_limits<double>::infinity();
        rejects([&] { parse_create_table(not_finite); }, 400, "VALIDATION_ERROR");
        for (const auto& body : {R"({})", R"({"x":0})", R"({"x":0,"y":0,"width":"1","height":1})",
                 R"({"x":0,"y":0,"width":1,"height":1,"extra":1})"}) {
            rejects([&] { parse_create_wall(strict_json(body)); }, 400, "INVALID_JSON");
        }
        rejects([] { parse_create_wall(strict_json(
            R"({"x":0,"y":0,"width":1,"height":1,"rotation":360})")); },
            400, "VALIDATION_ERROR");
        for (const auto& body : {R"({})", R"({"visibleIdentifier":7})",
                 R"({"visibleIdentifier":"G1","extra":1})"}) {
            rejects([&] { parse_create_group(strict_json(body)); }, 400, "INVALID_JSON");
        }
        rejects([] { parse_create_group(strict_json(R"({"visibleIdentifier":""})")); },
            400, "VALIDATION_ERROR");
        rejects([] { parse_create_group(strict_json(R"({"visibleIdentifier":"a\u0000b"})")); },
            400, "VALIDATION_ERROR");
        for (const auto& body : {R"({})", R"({"tableId":0})", R"({"tableId":-1})",
                 R"({"tableId":1.5})", R"({"tableId":"7"})", R"({"tableId":7,"extra":1})"}) {
            rejects([&] { parse_group_table(strict_json(body)); }, 400, "INVALID_JSON");
        }
        Table table{4, "T4", 1.5, 2, 80, 60, 45};
        auto table_body = table_json(table);
        check(table_body["id"].asInt() == 4 && table_body["identifier"] == "T4");
        check(table_body["x"].asDouble() == 1.5 && table_body["rotation"].asDouble() == 45);
        check(!table_body.isMember("layout_version") && !table_body.isMember("permissions_version"));
        Wall wall{6, 1, 2, 200, 100, 30};
        auto wall_body = wall_json(wall);
        check(wall_body["id"].asInt() == 6 && wall_body["width"].asDouble() == 200);
        check(wall_body["rotation"].asDouble() == 30 && !wall_body.isMember("identifier"));
        Group group{7, "G1", {4, 5}};
        auto group_body = group_json(group);
        check(group_body["id"].asInt() == 7 && group_body["visibleIdentifier"] == "G1");
        check(group_body["tableIds"].size() == 2 && group_body["tableIds"][1].asInt() == 5);
        Group empty{8, "G2", {}};
        check(group_json(empty)["tableIds"].isArray() && group_json(empty)["tableIds"].empty());

        // P3-5: assignments are a bare, ordered list of user ids; no identity
        // data is available to this service.
        auto assigned = employee_ids_json({3, 9, 12});
        check(assigned["userIds"].isArray() && assigned["userIds"].size() == 3);
        check(assigned["userIds"][0].asInt() == 3 &&
            assigned["userIds"][1].asInt() == 9 &&
            assigned["userIds"][2].asInt() == 12);
        check(!assigned.isMember("names") && !assigned.isMember("employees"));
        auto unassigned = employee_ids_json({});
        check(unassigned["userIds"].isArray() && unassigned["userIds"].empty());

        // P4a: partial geometry commands accept the sent subset plus an
        // optional informational version, without trusting field names later.
        auto one_field = parse_geometry_patch(strict_json(R"({"x":1.5})"));
        check(one_field.x == 1.5 && !one_field.y && !one_field.width &&
            !one_field.height && !one_field.rotation && !one_field.version);
        check(one_field.has_geometry());
        auto full_patch = parse_geometry_patch(strict_json(
            R"({"x":0,"y":1,"width":2,"height":3,"rotation":359.5,"version":7})"));
        check(full_patch.x == 0 && full_patch.y == 1 && full_patch.width == 2 &&
            full_patch.height == 3 && full_patch.rotation == 359.5 &&
            full_patch.version == 7);
        auto partial_with_version = parse_geometry_patch(
            strict_json(R"({"version":3,"y":2})"));
        check(partial_with_version.version == 3 && partial_with_version.y == 2);
        rejects([] { parse_geometry_patch(strict_json(R"({})")); },
            400, "VALIDATION_ERROR");
        rejects([] { parse_geometry_patch(strict_json(R"({"version":1})")); },
            400, "VALIDATION_ERROR");
        for (const auto& body : {R"({"x":"1"})", R"({"x":1,"extra":2})",
                 R"({"version":"1","x":1})", R"({"version":0,"x":1})",
                 R"({"version":-1,"x":1})", R"({"version":1.5,"x":1})",
                 R"({"rotation":null})"}) {
            rejects([&] { parse_geometry_patch(strict_json(body)); },
                400, "INVALID_JSON");
        }
        for (const auto& body : {
                 R"({"width":0})", R"({"width":-1})", R"({"height":0})",
                 R"({"height":-1})", R"({"rotation":-0.1})", R"({"rotation":360})"}) {
            rejects([&] { parse_geometry_patch(strict_json(body)); },
                400, "VALIDATION_ERROR");
        }
        Json::Value not_finite_patch;
        not_finite_patch["x"] = std::numeric_limits<double>::quiet_NaN();
        rejects([&] { parse_geometry_patch(not_finite_patch); },
            400, "VALIDATION_ERROR");
        not_finite_patch = Json::Value();
        not_finite_patch["height"] = std::numeric_limits<double>::infinity();
        rejects([&] { parse_geometry_patch(not_finite_patch); },
            400, "VALIDATION_ERROR");
        Table updated_table{4, "T4", 1.5, 2, 80, 60, 45};
        auto table_command = table_update_json(updated_table, 12);
        check(table_command["table"]["id"].asInt() == 4 &&
            table_command["table"]["identifier"] == "T4");
        check(table_command["table"]["x"].asDouble() == 1.5 &&
            table_command["table"]["rotation"].asDouble() == 45);
        check(table_command["layoutVersion"].asInt() == 12);
        check(!table_command["table"].isMember("layoutVersion"));
        Wall updated_wall{6, 1, 2, 200, 100, 30};
        auto wall_command = wall_update_json(updated_wall, 13);
        check(wall_command["wall"]["id"].asInt() == 6 &&
            wall_command["wall"]["width"].asDouble() == 200);
        check(!wall_command["wall"].isMember("identifier"));
        check(wall_command["layoutVersion"].asInt() == 13);
        std::cout << "domain passed\n";
    } catch (const std::exception& error) { std::cerr << error.what() << '\n'; return 1; }
}
