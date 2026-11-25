#include "features/halls/domain.h"
#include "features/auth/crypto.h"
#include <iostream>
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
    return {role, user_id, "jkt", "jti", 1700000061};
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
        std::cout << "domain passed\n";
    } catch (const std::exception& error) { std::cerr << error.what() << '\n'; return 1; }
}
