#include "features/halls/http_controller.h"
#include "features/auth/crypto.h"
#include "fixtures.h"
#include <algorithm>
#include <iostream>
#include <iterator>
#include <map>
#include <set>
#include <utility>
using namespace operation;
namespace {
class FakeRepository : public Repository {
public:
    int proofs = 0, reads = 0, layouts = 0, creates = 0, updates = 0, assigns = 0, removes = 0;
    int table_creates = 0, table_deletes = 0, wall_creates = 0, wall_deletes = 0;
    int group_creates = 0, group_deletes = 0, links = 0, unlinks = 0;
    int table_updates = 0, wall_updates = 0, table_effective = 0, wall_effective = 0;
    int hall_lookups = 0, employee_reads = 0, assignment_reads = 0;
    int last_user = 0;
    std::map<int, long long> layout_versions;
    bool accept = true, health = true, failure = false, fail_activity = false;
    long long next_activity_id = 1;
    std::vector<Activity> activity_store;
    std::vector<Hall> stored;
    std::optional<Layout> stored_layout;
    std::set<std::pair<int, int>> assignments;
    std::vector<Table> table_store;
    std::vector<Wall> wall_store;
    std::vector<Group> group_store;
    std::map<int, int> table_hall, wall_hall, group_hall, table_group;
    int next_id = 10;
    bool healthy() override { return health; }
    bool consume(const ValidatedProof&, Timestamp) override { ++proofs; return accept; }
    std::vector<Hall> halls(int user_id) override {
        ++reads; last_user = user_id;
        if (failure) throw std::runtime_error("SECRET MUST NOT ESCAPE");
        return stored;
    }
    std::optional<Layout> layout(int user_id, int hall_id) override {
        ++layouts; last_user = user_id;
        if (failure) throw std::runtime_error("SECRET MUST NOT ESCAPE");
        if (!stored_layout || stored_layout->hall.id != hall_id) return std::nullopt;
        return stored_layout;
    }
    std::optional<HallVersions> versions(int user_id, int hall_id) override {
        auto snapshot = layout(user_id, hall_id);
        if (!snapshot) return std::nullopt;
        return HallVersions{snapshot->hall, snapshot->layout_version,
            snapshot->permissions_version};
    }
    std::optional<Hall> hall_for_user(int user_id, int hall_id) override {
        ++hall_lookups; last_user = user_id;
        for (auto hall : stored)
            if (hall.id == hall_id) {
                hall.assigned = assignments.count({hall_id, user_id}) != 0;
                return hall;
            }
        return std::nullopt;
    }
    HallChange create_hall(const std::string& name) override {
        ++creates;
        for (const auto& hall : stored)
            if (hall.name == name) throw AuthError(409, "HALL_EXISTS");
        Hall hall{next_id++, name, false, false};
        stored.push_back(hall);
        return HallChange{hall, layout_version(hall.id), 1};
    }
    std::optional<HallChange> update_hall_hidden(int hall_id, bool hidden) override {
        for (auto& hall : stored) {
            if (hall.id != hall_id) continue;
            ++updates;
            bool effective = hall.hidden != hidden;
            hall.hidden = hidden;
            return HallChange{hall, layout_version(hall_id), 1, effective};
        }
        return std::nullopt;
    }
    EmployeeChange assign_employee(int hall_id, int user_id) override {
        for (const auto& hall : stored)
            if (hall.id == hall_id) {
                ++assigns;
                bool effective = assignments.insert({hall_id, user_id}).second;
                return EmployeeChange{effective, layout_version(hall_id), 1};
            }
        throw AuthError(404, "HALL_NOT_FOUND");
    }
    EmployeeChange remove_employee(int hall_id, int user_id) override {
        for (const auto& hall : stored)
            if (hall.id == hall_id) {
                ++removes;
                bool effective = assignments.erase({hall_id, user_id}) == 1;
                return EmployeeChange{effective, layout_version(hall_id), 1};
            }
        throw AuthError(404, "HALL_NOT_FOUND");
    }
    std::optional<std::vector<int>> employee_ids(int hall_id) override {
        ++employee_reads;
        if (failure) throw std::runtime_error("SECRET MUST NOT ESCAPE");
        if (!has_hall(hall_id)) return std::nullopt;
        std::vector<int> ids;
        for (const auto& assignment : assignments)
            if (assignment.first == hall_id) ids.push_back(assignment.second);
        std::sort(ids.begin(), ids.end());
        return ids;
    }
    bool has_hall(int hall_id) const {
        return std::any_of(stored.begin(), stored.end(),
            [&](const Hall& hall) { return hall.id == hall_id; });
    }
    std::vector<UserAssignments> employee_assignments() override {
        ++assignment_reads;
        if (failure) throw std::runtime_error("SECRET MUST NOT ESCAPE");
        std::map<int, std::vector<int>> grouped;
        for (const auto& assignment : assignments)
            grouped[assignment.second].push_back(assignment.first);
        std::vector<UserAssignments> employees;
        for (auto& [user_id, hall_ids] : grouped) {
            std::sort(hall_ids.begin(), hall_ids.end());
            employees.push_back({user_id, std::move(hall_ids)});
        }
        return employees;
    }
    TableChange create_table(int hall_id, const TableDraft& draft) override {
        if (!has_hall(hall_id)) throw AuthError(404, "HALL_NOT_FOUND");
        for (const auto& table : table_store)
            if (table_hall[table.id] == hall_id && table.identifier == draft.identifier)
                throw AuthError(409, "TABLE_EXISTS");
        Table table{next_id++, draft.identifier, draft.x, draft.y, draft.width,
            draft.height, draft.rotation};
        table_store.push_back(table);
        table_hall[table.id] = hall_id;
        ++table_creates;
        return TableChange{table, layout_version(hall_id), 1};
    }
    EntityChange delete_table(int hall_id, int table_id) override {
        auto found = std::find_if(table_store.begin(), table_store.end(),
            [&](const Table& table) { return table.id == table_id; });
        if (found == table_store.end() || table_hall[table_id] != hall_id)
            throw AuthError(404, "TABLE_NOT_FOUND");
        if (table_group.count(table_id)) throw AuthError(409, "RESOURCE_IN_USE");
        table_store.erase(found);
        table_hall.erase(table_id);
        ++table_deletes;
        return EntityChange{table_id, layout_version(hall_id), 1, true};
    }
    WallChange create_wall(int hall_id, const WallDraft& draft) override {
        if (!has_hall(hall_id)) throw AuthError(404, "HALL_NOT_FOUND");
        Wall wall{next_id++, draft.x, draft.y, draft.width, draft.height, draft.rotation};
        wall_store.push_back(wall);
        wall_hall[wall.id] = hall_id;
        ++wall_creates;
        return WallChange{wall, layout_version(hall_id), 1};
    }
    EntityChange delete_wall(int hall_id, int wall_id) override {
        auto found = std::find_if(wall_store.begin(), wall_store.end(),
            [&](const Wall& wall) { return wall.id == wall_id; });
        if (found == wall_store.end() || wall_hall[wall_id] != hall_id)
            throw AuthError(404, "WALL_NOT_FOUND");
        wall_store.erase(found);
        wall_hall.erase(wall_id);
        ++wall_deletes;
        return EntityChange{wall_id, layout_version(hall_id), 1, true};
    }
    GroupChange create_group(int hall_id, const std::string& visible_identifier) override {
        if (!has_hall(hall_id)) throw AuthError(404, "HALL_NOT_FOUND");
        for (const auto& group : group_store)
            if (group_hall[group.id] == hall_id &&
                group.visible_identifier == visible_identifier)
                throw AuthError(409, "GROUP_EXISTS");
        Group group{next_id++, visible_identifier, {}};
        group_store.push_back(group);
        group_hall[group.id] = hall_id;
        ++group_creates;
        return GroupChange{group, layout_version(hall_id), 1};
    }
    EntityChange delete_group(int hall_id, int group_id) override {
        auto found = std::find_if(group_store.begin(), group_store.end(),
            [&](const Group& group) { return group.id == group_id; });
        if (found == group_store.end() || group_hall[group_id] != hall_id)
            throw AuthError(404, "GROUP_NOT_FOUND");
        for (auto it = table_group.begin(); it != table_group.end();)
            it = it->second == group_id ? table_group.erase(it) : std::next(it);
        group_store.erase(found);
        group_hall.erase(group_id);
        ++group_deletes;
        return EntityChange{group_id, layout_version(hall_id), 1, true};
    }
    EntityChange add_table_to_group(int hall_id, int group_id, int table_id) override {
        if (!group_hall.count(group_id) || group_hall[group_id] != hall_id)
            throw AuthError(404, "GROUP_NOT_FOUND");
        if (!table_hall.count(table_id) || table_hall[table_id] != hall_id)
            throw AuthError(404, "TABLE_NOT_FOUND");
        auto existing = table_group.find(table_id);
        if (existing != table_group.end()) {
            if (existing->second == group_id)
                return EntityChange{group_id, layout_version(hall_id), 1, false};
            throw AuthError(409, "RESOURCE_IN_USE");
        }
        table_group[table_id] = group_id;
        ++links;
        return EntityChange{group_id, layout_version(hall_id), 1, true};
    }
    EntityChange remove_table_from_group(int hall_id, int group_id, int table_id) override {
        if (!group_hall.count(group_id) || group_hall[group_id] != hall_id)
            throw AuthError(404, "GROUP_NOT_FOUND");
        auto existing = table_group.find(table_id);
        bool effective = existing != table_group.end() && existing->second == group_id;
        if (effective) {
            table_group.erase(existing);
            ++unlinks;
        }
        return EntityChange{group_id, layout_version(hall_id), 1, effective};
    }
    long long layout_version(int hall_id) const {
        auto found = layout_versions.find(hall_id);
        return found == layout_versions.end() ? 1 : found->second;
    }
    std::optional<TableUpdate> update_table_geometry(int hall_id, int table_id,
        const GeometryPatch& patch) override {
        if (!has_hall(hall_id)) throw AuthError(404, "HALL_NOT_FOUND");
        auto found = std::find_if(table_store.begin(), table_store.end(),
            [&](const Table& table) { return table.id == table_id; });
        if (found == table_store.end() || table_hall[table_id] != hall_id) return std::nullopt;
        ++table_updates;
        Table previous = *found;
        Table next = *found;
        bool changed = false;
        if (patch.x) { changed = changed || next.x != *patch.x; next.x = *patch.x; }
        if (patch.y) { changed = changed || next.y != *patch.y; next.y = *patch.y; }
        if (patch.width) { changed = changed || next.width != *patch.width; next.width = *patch.width; }
        if (patch.height) { changed = changed || next.height != *patch.height; next.height = *patch.height; }
        if (patch.rotation) {
            changed = changed || next.rotation != *patch.rotation;
            next.rotation = *patch.rotation;
        }
        if (changed) {
            *found = next;
            ++table_effective;
            layout_versions[hall_id] = layout_version(hall_id) + 1;
        }
        std::vector<std::string> changed_fields;
        if (patch.x && next.x != previous.x) changed_fields.push_back("x");
        if (patch.y && next.y != previous.y) changed_fields.push_back("y");
        if (patch.width && next.width != previous.width) changed_fields.push_back("width");
        if (patch.height && next.height != previous.height) changed_fields.push_back("height");
        if (patch.rotation && next.rotation != previous.rotation)
            changed_fields.push_back("rotation");
        return TableUpdate{next, layout_version(hall_id), 1, changed, changed_fields};
    }
    std::optional<WallUpdate> update_wall_geometry(int hall_id, int wall_id,
        const GeometryPatch& patch) override {
        if (!has_hall(hall_id)) throw AuthError(404, "HALL_NOT_FOUND");
        auto found = std::find_if(wall_store.begin(), wall_store.end(),
            [&](const Wall& wall) { return wall.id == wall_id; });
        if (found == wall_store.end() || wall_hall[wall_id] != hall_id) return std::nullopt;
        ++wall_updates;
        Wall previous = *found;
        Wall next = *found;
        bool changed = false;
        if (patch.x) { changed = changed || next.x != *patch.x; next.x = *patch.x; }
        if (patch.y) { changed = changed || next.y != *patch.y; next.y = *patch.y; }
        if (patch.width) { changed = changed || next.width != *patch.width; next.width = *patch.width; }
        if (patch.height) { changed = changed || next.height != *patch.height; next.height = *patch.height; }
        if (patch.rotation) {
            changed = changed || next.rotation != *patch.rotation;
            next.rotation = *patch.rotation;
        }
        if (changed) {
            *found = next;
            ++wall_effective;
            layout_versions[hall_id] = layout_version(hall_id) + 1;
        }
        std::vector<std::string> changed_fields;
        if (patch.x && next.x != previous.x) changed_fields.push_back("x");
        if (patch.y && next.y != previous.y) changed_fields.push_back("y");
        if (patch.width && next.width != previous.width) changed_fields.push_back("width");
        if (patch.height && next.height != previous.height) changed_fields.push_back("height");
        if (patch.rotation && next.rotation != previous.rotation)
            changed_fields.push_back("rotation");
        return WallUpdate{next, layout_version(hall_id), 1, changed, changed_fields};
    }
    void record_activity(const Activity& activity) override {
        if (fail_activity) throw std::runtime_error("ACTIVITY SECRET MUST NOT ESCAPE");
        Activity stored = activity;
        stored.id = next_activity_id++;
        stored.created_at = "2026-11-26T12:00:00Z";
        activity_store.push_back(stored);
    }
    std::vector<Activity> activities(int limit) override {
        std::vector<Activity> rows(activity_store.rbegin(), activity_store.rend());
        if (static_cast<int>(rows.size()) > limit)
            rows.resize(static_cast<std::size_t>(limit));
        return rows;
    }
};
class NullOrders final : public OrdersRepository {
public:
    std::optional<OrdersSnapshot> orders_snapshot(int, int) override { return std::nullopt; }
    std::optional<HallProducts> products_for_hall(int, int) override { return std::nullopt; }
    std::optional<OrderWithHall> order_with_hall(int, int) override { return std::nullopt; }
    std::optional<OrderHistory> order_history(int, int, std::optional<OrderStatus>, int,
        std::optional<std::string>, std::optional<std::string>,
        std::optional<std::string>) override {
        return std::nullopt;
    }
    std::optional<OrderHistorySummary> order_history_summary(int) override {
        return std::nullopt;
    }
    OrderChange create_table_order(int, int, int) override { throw AuthError(503, "DATABASE_UNAVAILABLE"); }
    OrderChange create_external_order(int, const std::optional<std::string>&, int) override {
        throw AuthError(503, "DATABASE_UNAVAILABLE");
    }
    OrderChange add_item(int, int, int) override { throw AuthError(503, "DATABASE_UNAVAILABLE"); }
    OrderChange update_item_quantity(int, int, int) override { throw AuthError(503, "DATABASE_UNAVAILABLE"); }
    OrderChange remove_item(int, int) override { throw AuthError(503, "DATABASE_UNAVAILABLE"); }
    OrderChange deliver(int, int, int) override { throw AuthError(503, "DATABASE_UNAVAILABLE"); }
    OrderChange deliver_all(int) override { throw AuthError(503, "DATABASE_UNAVAILABLE"); }
    OrderChange transfer(int, int) override { throw AuthError(503, "DATABASE_UNAVAILABLE"); }
    OrderChange pay(int, const PaymentCommand&, int) override {
        throw AuthError(503, "DATABASE_UNAVAILABLE");
    }
    OrderChange close(int, int, const CloseCommand&) override {
        throw AuthError(503, "DATABASE_UNAVAILABLE");
    }
    OrderChange create_account(int, const CreateAccountCommand&, int) override {
        throw AuthError(503, "DATABASE_UNAVAILABLE");
    }
    OrderChange delete_account(int, int, int) override {
        throw AuthError(503, "DATABASE_UNAVAILABLE");
    }
    OrderChange pay_account(int, int, const AccountPaymentCommand&, int) override {
        throw AuthError(503, "DATABASE_UNAVAILABLE");
    }
};
class FakePublisher final : public EventPublisher {
public:
    std::vector<Json::Value> events;
    bool fail = false;
    void publish(const Json::Value& event) override {
        if (fail) throw std::runtime_error("PUBLISH SECRET MUST NOT ESCAPE");
        events.push_back(event);
    }
    const Json::Value& last() const { return events.back(); }
};
drogon::HttpRequestPtr authenticated(const fixture::Session& session, const std::string& token,
    const std::string& path, drogon::HttpMethod method = drogon::Get, const std::string& verb = "GET",
    const std::string& body = {}, const std::string& content_type = "application/json") {
    auto request = drogon::HttpRequest::newHttpRequest();
    request->setPath(path);
    request->setMethod(method);
    request->addHeader("Authorization", "DPoP " + token);
    request->addHeader("DPoP", session.proof(token, verb, path));
    request->addHeader("Host", "attacker.invalid");
    request->addHeader("Forwarded", "proto=http;host=attacker.invalid");
    if (!body.empty() || method == drogon::Post || method == drogon::Patch) {
        request->addHeader("Content-Type", content_type);
        request->setBody(body);
    }
    return request;
}
int status(const drogon::HttpResponsePtr& response) { return static_cast<int>(response->statusCode()); }
std::string code(const drogon::HttpResponsePtr& response) {
    return (*response->getJsonObject())["error"].asString();
}
void expect_error(const drogon::HttpResponsePtr& response, int expected, const std::string& error) {
    if (status(response) != expected || code(response) != error)
        throw std::runtime_error("unexpected error response: status=" +
            std::to_string(status(response)) + " code=" + code(response));
    if (response->getHeader("cache-control") != "no-store")
        throw std::runtime_error("missing no-store");
}
void expect_empty(const drogon::HttpResponsePtr& response, int expected) {
    if (status(response) != expected || !response->body().empty())
        throw std::runtime_error("unexpected empty response");
    if (response->getHeader("cache-control") != "no-store")
        throw std::runtime_error("missing no-store");
}
}  // namespace
int main() {
    try {
        fixture::Session session;
        FakeRepository repo;
        NullOrders orders;
        FakePublisher publisher;
        WorkerPool workers(1, 1);
        Security security(session.public_key(), "test", "issuer", "https://example.test",
            [&] { return session.now; }, 60);
        HttpController controller(security, repo, orders, workers,
            [&] { return session.now; }, publisher);
        auto request = drogon::HttpRequest::newHttpRequest();
        request->setPath("/health");
        auto response = controller.handle(request);
        if (status(response) != 200 || (*response->getJsonObject())["database"] != "ok") return 1;
        if (response->getHeader("cache-control") != "no-store") return 1;
        repo.health = false;
        if (status(controller.handle(request)) != 503 || code(controller.handle(request)) != "DATABASE_UNAVAILABLE") return 1;
        repo.health = true;
        request->setPath("/api/v1/operation/halls");
        response = controller.handle(request);
        if (status(response) != 401 || code(response) != "INVALID_SESSION") return 1;
        if (response->getHeader("www-authenticate") != "DPoP" || repo.proofs) return 1;
        request->addHeader("Authorization", "Bearer token");
        if (status(controller.handle(request)) != 401) return 1;

        auto admin_token = session.token();
        auto waiter_token = session.token("waiter", "operational", 7);
        repo.stored = {{1, "Comedor", false, true}, {2, "Reservado", true, true}, {3, "Terraza", false, false}};
        response = controller.handle(authenticated(session, admin_token, "/api/v1/operation/halls"));
        if (status(response) != 200 || repo.last_user != 1) return 1;
        auto admin_halls = *response->getJsonObject();
        if (admin_halls["halls"].size() != 3 || !admin_halls["halls"][1]["hidden"].asBool()) return 1;
        response = controller.handle(authenticated(session, waiter_token, "/api/v1/operation/halls"));
        if (status(response) != 200 || repo.last_user != 7) return 1;
        auto waiter_halls = *response->getJsonObject();
        if (waiter_halls["halls"].size() != 1 || waiter_halls["halls"][0]["id"].asInt() != 1) return 1;
        if (waiter_halls["halls"][0].isMember("hidden") == false) return 1;

        Layout visible{repo.stored[0], {{10, "T1", 0, 0, 80, 80, 0}}, {{11, 0, 0, 200, 100, 0}}, {{12, "G1", {10}}}};
        visible.layout_version = 12;
        visible.permissions_version = 4;
        repo.stored_layout = visible;
        response = controller.handle(authenticated(session, waiter_token, "/api/v1/operation/halls/1/layout"));
        if (status(response) != 200 || (*response->getJsonObject())["hall"]["id"].asInt() != 1) return 1;
        if ((*response->getJsonObject())["tables"].size() != 1) return 1;
        if ((*response->getJsonObject())["layoutVersion"].asInt64() != 12 ||
            (*response->getJsonObject())["permissionsVersion"].asInt64() != 4)
            throw std::runtime_error("layout lacks consistent versions");
        response = controller.handle(authenticated(session, waiter_token, "/api/v1/operation/halls/1/versions"));
        if (status(response) != 200 || response->getJsonObject()->size() != 4 ||
            (*response->getJsonObject())["hallId"] != 1 ||
            (*response->getJsonObject())["layoutVersion"].asInt64() != 12 ||
            (*response->getJsonObject())["permissionsVersion"].asInt64() != 4 ||
            (*response->getJsonObject())["ordersVersion"].asInt64() != 1)
            throw std::runtime_error("versions read contract");
        Layout hidden{repo.stored[1], {}, {}, {}};
        repo.stored_layout = hidden;
        response = controller.handle(authenticated(session, waiter_token, "/api/v1/operation/halls/2/layout"));
        expect_error(response, 403, "HALL_FORBIDDEN");
        response = controller.handle(authenticated(session, admin_token, "/api/v1/operation/halls/2/layout"));
        if (status(response) != 200 || !(*response->getJsonObject())["hall"]["hidden"].asBool()) return 1;
        response = controller.handle(authenticated(session, waiter_token, "/api/v1/operation/halls/2/versions"));
        expect_error(response, 403, "HALL_FORBIDDEN");
        response = controller.handle(authenticated(session, admin_token, "/api/v1/operation/halls/2/versions"));
        if (status(response) != 200) throw std::runtime_error("admin versions hidden");
        Layout other{repo.stored[2], {}, {}, {}};
        repo.stored_layout = other;
        response = controller.handle(authenticated(session, waiter_token, "/api/v1/operation/halls/3/layout"));
        expect_error(response, 403, "HALL_FORBIDDEN");
        response = controller.handle(authenticated(session, waiter_token, "/api/v1/operation/halls/3/versions"));
        expect_error(response, 403, "HALL_FORBIDDEN");
        response = controller.handle(authenticated(session, waiter_token, "/api/v1/operation/halls/9/versions"));
        expect_error(response, 404, "HALL_NOT_FOUND");
        response = controller.handle(authenticated(session, admin_token, "/api/v1/operation/halls/zero/versions"));
        expect_error(response, 404, "HALL_NOT_FOUND");
        response = controller.handle(authenticated(session, waiter_token, "/api/v1/operation/halls/9/layout"));
        expect_error(response, 404, "HALL_NOT_FOUND");
        response = controller.handle(authenticated(session, waiter_token, "/api/v1/operation/halls/zero/layout"));
        expect_error(response, 404, "HALL_NOT_FOUND");
        response = controller.handle(authenticated(session, waiter_token, "/api/v1/operation/other"));
        expect_error(response, 404, "NOT_FOUND");

        // Writes are admin-only, but a later rejection still consumes the proof.
        auto proofs = repo.proofs;
        response = controller.handle(authenticated(session, waiter_token, "/api/v1/operation/halls",
            drogon::Post, "POST", R"({"name":"Nueva"})"));
        expect_error(response, 403, "ADMIN_REQUIRED");
        if (repo.proofs != proofs + 1 || repo.creates) return 1;
        response = controller.handle(authenticated(session, waiter_token, "/api/v1/operation/halls/1",
            drogon::Patch, "PATCH", R"({"hidden":true})"));
        expect_error(response, 403, "ADMIN_REQUIRED");
        response = controller.handle(authenticated(session, waiter_token, "/api/v1/operation/halls/1/employees",
            drogon::Post, "POST", R"({"userId":7})"));
        expect_error(response, 403, "ADMIN_REQUIRED");
        response = controller.handle(authenticated(session, waiter_token, "/api/v1/operation/halls/1/employees/7",
            drogon::Delete, "DELETE"));
        expect_error(response, 403, "ADMIN_REQUIRED");
        response = controller.handle(authenticated(session, waiter_token, "/api/v1/operation/other",
            drogon::Post, "POST", R"({})"));
        expect_error(response, 404, "NOT_FOUND");

        // Create: strict body, empty/NUL validation and real uniqueness.
        for (const auto& body : {R"({})", R"({"name":7})", R"({"name":null})",
                 R"({"name":"Nueva","extra":1})", R"({"name":"A","name":"B"})"}) {
            response = controller.handle(authenticated(session, admin_token, "/api/v1/operation/halls",
                drogon::Post, "POST", body));
            expect_error(response, 400, "INVALID_JSON");
        }
        response = controller.handle(authenticated(session, admin_token, "/api/v1/operation/halls",
            drogon::Post, "POST", "{"));
        expect_error(response, 400, "INVALID_JSON");
        response = controller.handle(authenticated(session, admin_token, "/api/v1/operation/halls",
            drogon::Post, "POST", R"({"name":"Nueva"})", "text/plain"));
        expect_error(response, 400, "INVALID_JSON");
        response = controller.handle(authenticated(session, admin_token, "/api/v1/operation/halls",
            drogon::Post, "POST", R"({"name":""})"));
        expect_error(response, 400, "VALIDATION_ERROR");
        response = controller.handle(authenticated(session, admin_token, "/api/v1/operation/halls",
            drogon::Post, "POST", R"({"name":"a\u0000b"})"));
        expect_error(response, 400, "VALIDATION_ERROR");
        if (repo.creates) return 1;
        proofs = repo.proofs;
        response = controller.handle(authenticated(session, admin_token, "/api/v1/operation/halls",
            drogon::Post, "POST", R"({"name":"Nueva"})"));
        if (status(response) != 201 || repo.proofs != proofs + 1 || repo.creates != 1) return 1;
        auto created = *response->getJsonObject();
        if (created["id"].asInt() != 10 || created["name"] != "Nueva" || created["hidden"].asBool()) return 1;
        if (created.isMember("layout_version") || created.isMember("permissions_version")) return 1;
        if (response->getHeader("cache-control") != "no-store") return 1;
        if (publisher.events.size() != 1) return 1;
        {
            const auto& event = publisher.last();
            if (event["hallId"].asInt() != created["id"].asInt() ||
                event["kind"] != "hall.created" || !event["entityId"].isNull() ||
                event["fields"]["name"] != "Nueva" ||
                event["layoutVersion"].asInt() != 1 ||
                event["permissionsVersion"].asInt() != 1 ||
                !event["occurredAt"].isString()) return 1;
        }
        response = controller.handle(authenticated(session, admin_token, "/api/v1/operation/halls",
            drogon::Post, "POST", R"({"name":"Nueva"})"));
        expect_error(response, 409, "HALL_EXISTS");

        // Patch: 404 for missing/malformed ids, strict body, idempotent value.
        response = controller.handle(authenticated(session, admin_token, "/api/v1/operation/halls/zero",
            drogon::Patch, "PATCH", R"({"hidden":true})"));
        expect_error(response, 404, "HALL_NOT_FOUND");
        response = controller.handle(authenticated(session, admin_token, "/api/v1/operation/halls/999",
            drogon::Patch, "PATCH", R"({"hidden":true})"));
        expect_error(response, 404, "HALL_NOT_FOUND");
        for (const auto& body : {R"({})", R"({"hidden":"true"})", R"({"hidden":null})",
                 R"({"hidden":true,"extra":1})"}) {
            response = controller.handle(authenticated(session, admin_token, "/api/v1/operation/halls/1",
                drogon::Patch, "PATCH", body));
            expect_error(response, 400, "INVALID_JSON");
        }
        response = controller.handle(authenticated(session, admin_token, "/api/v1/operation/halls/1",
            drogon::Patch, "PATCH", R"({"hidden":true})"));
        if (status(response) != 200 || !(*response->getJsonObject())["hidden"].asBool()) return 1;
        if ((*response->getJsonObject())["id"].asInt() != 1 || repo.updates != 1) return 1;
        if (publisher.events.size() != 2 || publisher.last()["kind"] != "hall.hidden" ||
            !publisher.last()["fields"]["hidden"].asBool()) return 1;
        response = controller.handle(authenticated(session, admin_token, "/api/v1/operation/halls/1",
            drogon::Patch, "PATCH", R"({"hidden":false})"));
        if (status(response) != 200 || (*response->getJsonObject())["hidden"].asBool()) return 1;
        if (publisher.events.size() != 3 || publisher.last()["kind"] != "hall.shown") return 1;
        response = controller.handle(authenticated(session, admin_token, "/api/v1/operation/halls/1",
            drogon::Patch, "PATCH", R"({"hidden":false})"));
        if (status(response) != 200 || publisher.events.size() != 3) return 1;

        // Assignment: 204 even when repeated, 404 for missing/malformed hall.
        response = controller.handle(authenticated(session, admin_token, "/api/v1/operation/halls/zero/employees",
            drogon::Post, "POST", R"({"userId":7})"));
        expect_error(response, 404, "HALL_NOT_FOUND");
        response = controller.handle(authenticated(session, admin_token, "/api/v1/operation/halls/999/employees",
            drogon::Post, "POST", R"({"userId":7})"));
        expect_error(response, 404, "HALL_NOT_FOUND");
        for (const auto& body : {R"({})", R"({"userId":0})", R"({"userId":-1})",
                 R"({"userId":1.5})", R"({"userId":"7"})", R"({"userId":7,"extra":1})"}) {
            response = controller.handle(authenticated(session, admin_token, "/api/v1/operation/halls/1/employees",
                drogon::Post, "POST", body));
            expect_error(response, 400, "INVALID_JSON");
        }
        response = controller.handle(authenticated(session, admin_token, "/api/v1/operation/halls/1/employees",
            drogon::Post, "POST", R"({"userId":7})"));
        expect_empty(response, 204);
        auto events_after_assign = publisher.events.size();
        if (publisher.last()["kind"] != "employee.assigned" ||
            publisher.last()["entityId"].asInt() != 7 ||
            !publisher.last()["fields"].isNull()) return 1;
        response = controller.handle(authenticated(session, admin_token, "/api/v1/operation/halls/1/employees",
            drogon::Post, "POST", R"({"userId":7})"));
        expect_empty(response, 204);
        if (publisher.events.size() != events_after_assign) return 1;
        if (repo.assigns != 2 || repo.assignments.count({1, 7}) != 1) return 1;

        // Removal: idempotent 204, malformed/missing ids are 404.
        response = controller.handle(authenticated(session, admin_token, "/api/v1/operation/halls/zero/employees/7",
            drogon::Delete, "DELETE"));
        expect_error(response, 404, "HALL_NOT_FOUND");
        response = controller.handle(authenticated(session, admin_token, "/api/v1/operation/halls/1/employees/zero",
            drogon::Delete, "DELETE"));
        expect_error(response, 404, "HALL_NOT_FOUND");
        response = controller.handle(authenticated(session, admin_token, "/api/v1/operation/halls/999/employees/7",
            drogon::Delete, "DELETE"));
        expect_error(response, 404, "HALL_NOT_FOUND");
        response = controller.handle(authenticated(session, admin_token, "/api/v1/operation/halls/1/employees/7",
            drogon::Delete, "DELETE"));
        expect_empty(response, 204);
        auto events_after_remove = publisher.events.size();
        if (publisher.last()["kind"] != "employee.removed" ||
            publisher.last()["entityId"].asInt() != 7) return 1;
        response = controller.handle(authenticated(session, admin_token, "/api/v1/operation/halls/1/employees/7",
            drogon::Delete, "DELETE"));
        expect_empty(response, 204);
        if (publisher.events.size() != events_after_remove) return 1;
        if (repo.removes != 2 || repo.assignments.count({1, 7})) return 1;

        // P3-5: assignments are readable by administrators only. The response
        // is a bare, ascending list scoped to the hall.
        auto employee_reads_before = repo.employee_reads;
        response = controller.handle(authenticated(session, waiter_token,
            "/api/v1/operation/halls/1/employees"));
        expect_error(response, 403, "ADMIN_REQUIRED");
        if (repo.employee_reads != employee_reads_before) return 1;
        response = controller.handle(authenticated(session, admin_token,
            "/api/v1/operation/halls/zero/employees"));
        expect_error(response, 404, "HALL_NOT_FOUND");
        if (repo.employee_reads != employee_reads_before) return 1;
        response = controller.handle(authenticated(session, admin_token,
            "/api/v1/operation/halls/999/employees"));
        expect_error(response, 404, "HALL_NOT_FOUND");
        if (repo.employee_reads != employee_reads_before + 1) return 1;
        response = controller.handle(authenticated(session, admin_token,
            "/api/v1/operation/halls/1/employees"));
        if (status(response) != 200 ||
            !(*response->getJsonObject())["userIds"].isArray() ||
            !(*response->getJsonObject())["userIds"].empty()) return 1;
        if (response->getHeader("cache-control") != "no-store") return 1;
        response = controller.handle(authenticated(session, admin_token,
            "/api/v1/operation/halls/1/employees", drogon::Post, "POST", R"({"userId":9})"));
        expect_empty(response, 204);
        response = controller.handle(authenticated(session, admin_token,
            "/api/v1/operation/halls/1/employees", drogon::Post, "POST", R"({"userId":3})"));
        expect_empty(response, 204);
        response = controller.handle(authenticated(session, admin_token,
            "/api/v1/operation/halls/2/employees", drogon::Post, "POST", R"({"userId":1})"));
        expect_empty(response, 204);
        response = controller.handle(authenticated(session, admin_token,
            "/api/v1/operation/halls/1/employees"));
        if (status(response) != 200) return 1;
        auto listed_assignments = *response->getJsonObject();
        if (listed_assignments["userIds"].size() != 2 ||
            listed_assignments["userIds"][0].asInt() != 3 ||
            listed_assignments["userIds"][1].asInt() != 9) return 1;
        if (listed_assignments.isMember("names") ||
            listed_assignments.isMember("employees")) return 1;
        if (response->getHeader("cache-control") != "no-store") return 1;
        response = controller.handle(authenticated(session, admin_token,
            "/api/v1/operation/halls/2/employees"));
        if (status(response) != 200 ||
            (*response->getJsonObject())["userIds"].size() != 1 ||
            (*response->getJsonObject())["userIds"][0].asInt() != 1) return 1;

        // P8: global read-only assignment projection, admin only.
        auto assignment_reads_before = repo.assignment_reads;
        response = controller.handle(authenticated(session, waiter_token,
            "/api/v1/operation/employees"));
        expect_error(response, 403, "ADMIN_REQUIRED");
        if (repo.assignment_reads != assignment_reads_before) return 1;
        response = controller.handle(authenticated(session, admin_token,
            "/api/v1/operation/employees"));
        if (status(response) != 200) return 1;
        if (repo.assignment_reads != assignment_reads_before + 1) return 1;
        auto projected = *response->getJsonObject();
        if (projected.size() != 1 || !projected["employees"].isArray() ||
            projected["employees"].size() != 3) return 1;
        if (projected["employees"][0]["userId"].asInt() != 1 ||
            projected["employees"][0]["hallIds"].size() != 1 ||
            projected["employees"][0]["hallIds"][0].asInt() != 2) return 1;
        if (projected["employees"][1]["userId"].asInt() != 3 ||
            projected["employees"][1]["hallIds"][0].asInt() != 1) return 1;
        if (projected["employees"][2]["userId"].asInt() != 9 ||
            projected["employees"][2]["hallIds"][0].asInt() != 1) return 1;
        if (projected["employees"][0].isMember("fullName") ||
            projected["employees"][0].isMember("username")) return 1;
        if (response->getHeader("cache-control") != "no-store") return 1;
        response = controller.handle(authenticated(session, admin_token,
            "/api/v1/operation/employees/1"));
        expect_error(response, 404, "NOT_FOUND");

        // P3-3b: all layout structure writes are admin-only. The proof is
        // consumed before the role check, and no repository mutation occurs.
        auto table_creates = repo.table_creates, table_deletes = repo.table_deletes;
        auto wall_creates = repo.wall_creates, wall_deletes = repo.wall_deletes;
        auto group_creates = repo.group_creates, group_deletes = repo.group_deletes;
        auto links = repo.links, unlinks = repo.unlinks;
        auto proofs_before = repo.proofs;
        auto waiter_writes = 0;
        response = controller.handle(authenticated(session, waiter_token, "/api/v1/operation/halls/1/tables",
            drogon::Post, "POST", R"({"identifier":"T1","x":0,"y":0,"width":1,"height":1})"));
        expect_error(response, 403, "ADMIN_REQUIRED"); ++waiter_writes;
        response = controller.handle(authenticated(session, waiter_token, "/api/v1/operation/halls/1/tables/1",
            drogon::Delete, "DELETE"));
        expect_error(response, 403, "ADMIN_REQUIRED"); ++waiter_writes;
        response = controller.handle(authenticated(session, waiter_token, "/api/v1/operation/halls/1/walls",
            drogon::Post, "POST", R"({"x":0,"y":0,"width":1,"height":1})"));
        expect_error(response, 403, "ADMIN_REQUIRED"); ++waiter_writes;
        response = controller.handle(authenticated(session, waiter_token, "/api/v1/operation/halls/1/walls/1",
            drogon::Delete, "DELETE"));
        expect_error(response, 403, "ADMIN_REQUIRED"); ++waiter_writes;
        response = controller.handle(authenticated(session, waiter_token, "/api/v1/operation/halls/1/groups",
            drogon::Post, "POST", R"({"visibleIdentifier":"G1"})"));
        expect_error(response, 403, "ADMIN_REQUIRED"); ++waiter_writes;
        response = controller.handle(authenticated(session, waiter_token, "/api/v1/operation/halls/1/groups/1",
            drogon::Delete, "DELETE"));
        expect_error(response, 403, "ADMIN_REQUIRED"); ++waiter_writes;
        response = controller.handle(authenticated(session, waiter_token,
            "/api/v1/operation/halls/1/groups/1/tables", drogon::Post, "POST", R"({"tableId":1})"));
        expect_error(response, 403, "ADMIN_REQUIRED"); ++waiter_writes;
        response = controller.handle(authenticated(session, waiter_token,
            "/api/v1/operation/halls/1/groups/1/tables/1", drogon::Delete, "DELETE"));
        expect_error(response, 403, "ADMIN_REQUIRED"); ++waiter_writes;
        if (repo.proofs != proofs_before + waiter_writes) return 1;
        if (repo.table_creates != table_creates || repo.table_deletes != table_deletes ||
            repo.wall_creates != wall_creates || repo.wall_deletes != wall_deletes ||
            repo.group_creates != group_creates || repo.group_deletes != group_deletes ||
            repo.links != links || repo.unlinks != unlinks) return 1;

        // Tables: strict body, real per-hall uniqueness and 201 shape.
        for (const auto& body : {R"({})", R"({"identifier":"T1"})",
                 R"({"identifier":7,"x":0,"y":0,"width":1,"height":1})",
                 R"({"identifier":"T1","x":"0","y":0,"width":1,"height":1})",
                 R"({"identifier":"T1","x":0,"y":0,"width":1,"height":1,"extra":1})"}) {
            response = controller.handle(authenticated(session, admin_token,
                "/api/v1/operation/halls/1/tables", drogon::Post, "POST", body));
            expect_error(response, 400, "INVALID_JSON");
        }
        for (const auto& body : {
                 R"({"identifier":"","x":0,"y":0,"width":1,"height":1})",
                 R"({"identifier":"a\u0000b","x":0,"y":0,"width":1,"height":1})",
                 R"({"identifier":"T1","x":0,"y":0,"width":0,"height":1})",
                 R"({"identifier":"T1","x":0,"y":0,"width":1,"height":0})",
                 R"({"identifier":"T1","x":0,"y":0,"width":1,"height":1,"rotation":360})"}) {
            response = controller.handle(authenticated(session, admin_token,
                "/api/v1/operation/halls/1/tables", drogon::Post, "POST", body));
            expect_error(response, 400, "VALIDATION_ERROR");
        }
        response = controller.handle(authenticated(session, admin_token, "/api/v1/operation/halls/1/tables",
            drogon::Post, "POST", R"({"identifier":"T1","x":0,"y":0,"width":1,"height":1})", "text/plain"));
        expect_error(response, 400, "INVALID_JSON");
        response = controller.handle(authenticated(session, admin_token, "/api/v1/operation/halls/999/tables",
            drogon::Post, "POST", R"({"identifier":"T1","x":0,"y":0,"width":1,"height":1})"));
        expect_error(response, 404, "HALL_NOT_FOUND");
        response = controller.handle(authenticated(session, admin_token, "/api/v1/operation/halls/zero/tables",
            drogon::Post, "POST", R"({"identifier":"T1","x":0,"y":0,"width":1,"height":1})"));
        expect_error(response, 404, "HALL_NOT_FOUND");
        if (repo.table_creates != table_creates) return 1;
        response = controller.handle(authenticated(session, admin_token, "/api/v1/operation/halls/1/tables",
            drogon::Post, "POST", R"({"identifier":"T1","x":1.5,"y":2,"width":80,"height":60})"));
        if (status(response) != 201 || repo.table_creates != table_creates + 1) return 1;
        auto table_one = *response->getJsonObject();
        if (table_one["identifier"] != "T1" || table_one["x"].asDouble() != 1.5 ||
            table_one["y"].asDouble() != 2 || table_one["width"].asDouble() != 80 ||
            table_one["height"].asDouble() != 60 || table_one["rotation"].asDouble() != 0) return 1;
        if (table_one.isMember("layout_version") || table_one.isMember("permissions_version")) return 1;
        if (publisher.last()["kind"] != "table.created" ||
            publisher.last()["entityId"].asInt() != table_one["id"].asInt() ||
            publisher.last()["fields"]["identifier"] != "T1" ||
            publisher.last()["fields"].isMember("id") ||
            publisher.last()["fields"]["x"].asDouble() != 1.5) return 1;
        response = controller.handle(authenticated(session, admin_token, "/api/v1/operation/halls/1/tables",
            drogon::Post, "POST", R"({"identifier":"T1","x":0,"y":0,"width":1,"height":1})"));
        expect_error(response, 409, "TABLE_EXISTS");
        response = controller.handle(authenticated(session, admin_token, "/api/v1/operation/halls/1/tables",
            drogon::Post, "POST", R"({"identifier":"T2","x":0,"y":0,"width":10,"height":20,"rotation":45})"));
        if (status(response) != 201 || (*response->getJsonObject())["rotation"].asDouble() != 45) return 1;
        auto table_two = *response->getJsonObject();
        response = controller.handle(authenticated(session, admin_token, "/api/v1/operation/halls/2/tables",
            drogon::Post, "POST", R"({"identifier":"T1","x":0,"y":0,"width":1,"height":1})"));
        if (status(response) != 201) return 1;
        auto table_other_hall = *response->getJsonObject();

        // Walls: strict geometry and scoped deletion.
        for (const auto& body : {R"({})", R"({"x":0,"y":0,"width":1,"height":1,"extra":1})",
                 R"({"x":0,"y":0,"width":"1","height":1})"}) {
            response = controller.handle(authenticated(session, admin_token,
                "/api/v1/operation/halls/1/walls", drogon::Post, "POST", body));
            expect_error(response, 400, "INVALID_JSON");
        }
        response = controller.handle(authenticated(session, admin_token, "/api/v1/operation/halls/1/walls",
            drogon::Post, "POST", R"({"x":0,"y":0,"width":1,"height":1,"rotation":360})"));
        expect_error(response, 400, "VALIDATION_ERROR");
        response = controller.handle(authenticated(session, admin_token, "/api/v1/operation/halls/999/walls",
            drogon::Post, "POST", R"({"x":0,"y":0,"width":1,"height":1})"));
        expect_error(response, 404, "HALL_NOT_FOUND");
        response = controller.handle(authenticated(session, admin_token, "/api/v1/operation/halls/1/walls",
            drogon::Post, "POST", R"({"x":0,"y":0,"width":200,"height":100})"));
        if (status(response) != 201) return 1;
        auto wall_one = *response->getJsonObject();
        if (wall_one["width"].asDouble() != 200 || wall_one["rotation"].asDouble() != 0) return 1;
        if (wall_one.isMember("identifier") || wall_one.isMember("layout_version")) return 1;
        auto wall_id = wall_one["id"].asInt();

        // Groups: unique visible identifier per hall and empty member list.
        for (const auto& body : {R"({})", R"({"visibleIdentifier":7})",
                 R"({"visibleIdentifier":"G1","extra":1})"}) {
            response = controller.handle(authenticated(session, admin_token,
                "/api/v1/operation/halls/1/groups", drogon::Post, "POST", body));
            expect_error(response, 400, "INVALID_JSON");
        }
        for (const auto& body : {R"({"visibleIdentifier":""})", R"({"visibleIdentifier":"a\u0000b"})"}) {
            response = controller.handle(authenticated(session, admin_token,
                "/api/v1/operation/halls/1/groups", drogon::Post, "POST", body));
            expect_error(response, 400, "VALIDATION_ERROR");
        }
        response = controller.handle(authenticated(session, admin_token, "/api/v1/operation/halls/999/groups",
            drogon::Post, "POST", R"({"visibleIdentifier":"G1"})"));
        expect_error(response, 404, "HALL_NOT_FOUND");
        response = controller.handle(authenticated(session, admin_token, "/api/v1/operation/halls/1/groups",
            drogon::Post, "POST", R"({"visibleIdentifier":"G1"})"));
        if (status(response) != 201) return 1;
        auto group_one = *response->getJsonObject();
        if (group_one["visibleIdentifier"] != "G1" || !group_one["tableIds"].isArray() ||
            !group_one["tableIds"].empty()) return 1;
        if (group_one.isMember("layout_version")) return 1;
        response = controller.handle(authenticated(session, admin_token, "/api/v1/operation/halls/1/groups",
            drogon::Post, "POST", R"({"visibleIdentifier":"G1"})"));
        expect_error(response, 409, "GROUP_EXISTS");
        response = controller.handle(authenticated(session, admin_token, "/api/v1/operation/halls/1/groups",
            drogon::Post, "POST", R"({"visibleIdentifier":"G2"})"));
        if (status(response) != 201) return 1;
        auto group_two = *response->getJsonObject();
        response = controller.handle(authenticated(session, admin_token, "/api/v1/operation/halls/2/groups",
            drogon::Post, "POST", R"({"visibleIdentifier":"G1"})"));
        if (status(response) != 201) return 1;
        auto group_other_hall = *response->getJsonObject();

        // Link a table: strict body, scoping, idempotency and 409 on conflict.
        for (const auto& body : {R"({})", R"({"tableId":0})", R"({"tableId":-1})",
                 R"({"tableId":1.5})", R"({"tableId":"1"})", R"({"tableId":1,"extra":1})"}) {
            response = controller.handle(authenticated(session, admin_token,
                "/api/v1/operation/halls/1/groups/" + std::to_string(group_one["id"].asInt()) +
                "/tables", drogon::Post, "POST", body));
            expect_error(response, 400, "INVALID_JSON");
        }
        auto group_one_path = "/api/v1/operation/halls/1/groups/" +
            std::to_string(group_one["id"].asInt()) + "/tables";
        response = controller.handle(authenticated(session, admin_token,
            "/api/v1/operation/halls/1/groups/999/tables", drogon::Post, "POST",
            R"({"tableId":1})"));
        expect_error(response, 404, "GROUP_NOT_FOUND");
        response = controller.handle(authenticated(session, admin_token,
            "/api/v1/operation/halls/1/groups/zero/tables", drogon::Post, "POST",
            R"({"tableId":1})"));
        expect_error(response, 404, "GROUP_NOT_FOUND");
        response = controller.handle(authenticated(session, admin_token, group_one_path,
            drogon::Post, "POST", R"({"tableId":999})"));
        expect_error(response, 404, "TABLE_NOT_FOUND");
        response = controller.handle(authenticated(session, admin_token, group_one_path,
            drogon::Post, "POST", "{\"tableId\":" +
            std::to_string(table_other_hall["id"].asInt()) + "}"));
        expect_error(response, 404, "TABLE_NOT_FOUND");
        auto links_before = repo.links;
        response = controller.handle(authenticated(session, admin_token, group_one_path,
            drogon::Post, "POST", "{\"tableId\":" + std::to_string(table_one["id"].asInt()) + "}"));
        expect_empty(response, 204);
        if (repo.links != links_before + 1) return 1;
        response = controller.handle(authenticated(session, admin_token, group_one_path,
            drogon::Post, "POST", "{\"tableId\":" + std::to_string(table_one["id"].asInt()) + "}"));
        expect_empty(response, 204);
        if (repo.links != links_before + 1) return 1;
        auto group_two_path = "/api/v1/operation/halls/1/groups/" +
            std::to_string(group_two["id"].asInt()) + "/tables";
        response = controller.handle(authenticated(session, admin_token, group_two_path,
            drogon::Post, "POST", "{\"tableId\":" + std::to_string(table_two["id"].asInt()) + "}"));
        expect_empty(response, 204);
        response = controller.handle(authenticated(session, admin_token, group_one_path,
            drogon::Post, "POST", "{\"tableId\":" + std::to_string(table_two["id"].asInt()) + "}"));
        expect_error(response, 409, "RESOURCE_IN_USE");

        // Deleting a linked table must not drop the link implicitly.
        response = controller.handle(authenticated(session, admin_token,
            "/api/v1/operation/halls/1/tables/" + std::to_string(table_one["id"].asInt()),
            drogon::Delete, "DELETE"));
        expect_error(response, 409, "RESOURCE_IN_USE");
        response = controller.handle(authenticated(session, admin_token,
            "/api/v1/operation/halls/1/tables/" + std::to_string(table_two["id"].asInt()),
            drogon::Delete, "DELETE"));
        expect_error(response, 409, "RESOURCE_IN_USE");

        // Unlink is idempotent; scoped group errors take precedence.
        auto unlinks_before = repo.unlinks;
        response = controller.handle(authenticated(session, admin_token,
            group_one_path + "/" + std::to_string(table_one["id"].asInt()), drogon::Delete, "DELETE"));
        expect_empty(response, 204);
        if (repo.unlinks != unlinks_before + 1) return 1;
        response = controller.handle(authenticated(session, admin_token,
            group_one_path + "/" + std::to_string(table_one["id"].asInt()), drogon::Delete, "DELETE"));
        expect_empty(response, 204);
        if (repo.unlinks != unlinks_before + 1) return 1;
        response = controller.handle(authenticated(session, admin_token,
            group_one_path + "/zero", drogon::Delete, "DELETE"));
        expect_empty(response, 204);
        response = controller.handle(authenticated(session, admin_token,
            "/api/v1/operation/halls/1/groups/999/tables/" + std::to_string(table_one["id"].asInt()),
            drogon::Delete, "DELETE"));
        expect_error(response, 404, "GROUP_NOT_FOUND");

        response = controller.handle(authenticated(session, admin_token,
            "/api/v1/operation/halls/1/tables/" + std::to_string(table_one["id"].asInt()),
            drogon::Delete, "DELETE"));
        expect_empty(response, 204);
        response = controller.handle(authenticated(session, admin_token,
            "/api/v1/operation/halls/1/tables/" + std::to_string(table_one["id"].asInt()),
            drogon::Delete, "DELETE"));
        expect_error(response, 404, "TABLE_NOT_FOUND");
        response = controller.handle(authenticated(session, admin_token, "/api/v1/operation/halls/2/tables/" +
            std::to_string(table_two["id"].asInt()), drogon::Delete, "DELETE"));
        expect_error(response, 404, "TABLE_NOT_FOUND");
        response = controller.handle(authenticated(session, admin_token, "/api/v1/operation/halls/1/tables/zero",
            drogon::Delete, "DELETE"));
        expect_error(response, 404, "TABLE_NOT_FOUND");
        response = controller.handle(authenticated(session, admin_token,
            "/api/v1/operation/halls/1/tables/" + std::to_string(table_other_hall["id"].asInt()),
            drogon::Delete, "DELETE"));
        expect_error(response, 404, "TABLE_NOT_FOUND");

        // Group deletion removes its links in the repository before the group.
        response = controller.handle(authenticated(session, admin_token, "/api/v1/operation/halls/1/groups/" +
            std::to_string(group_two["id"].asInt()), drogon::Delete, "DELETE"));
        expect_empty(response, 204);
        if (repo.table_group.count(table_two["id"].asInt())) return 1;
        response = controller.handle(authenticated(session, admin_token, "/api/v1/operation/halls/1/groups/" +
            std::to_string(group_two["id"].asInt()), drogon::Delete, "DELETE"));
        expect_error(response, 404, "GROUP_NOT_FOUND");
        response = controller.handle(authenticated(session, admin_token, "/api/v1/operation/halls/1/groups/" +
            std::to_string(group_other_hall["id"].asInt()), drogon::Delete, "DELETE"));
        expect_error(response, 404, "GROUP_NOT_FOUND");
        response = controller.handle(authenticated(session, admin_token, "/api/v1/operation/halls/1/groups/zero",
            drogon::Delete, "DELETE"));
        expect_error(response, 404, "GROUP_NOT_FOUND");
        response = controller.handle(authenticated(session, admin_token,
            "/api/v1/operation/halls/1/tables/" + std::to_string(table_two["id"].asInt()),
            drogon::Delete, "DELETE"));
        expect_empty(response, 204);

        // Wall deletion is scoped and not idempotent on a missing wall.
        response = controller.handle(authenticated(session, admin_token,
            "/api/v1/operation/halls/2/walls/" + std::to_string(wall_id), drogon::Delete, "DELETE"));
        expect_error(response, 404, "WALL_NOT_FOUND");
        response = controller.handle(authenticated(session, admin_token,
            "/api/v1/operation/halls/1/walls/zero", drogon::Delete, "DELETE"));
        expect_error(response, 404, "WALL_NOT_FOUND");
        response = controller.handle(authenticated(session, admin_token,
            "/api/v1/operation/halls/1/walls/" + std::to_string(wall_id), drogon::Delete, "DELETE"));
        expect_empty(response, 204);
        response = controller.handle(authenticated(session, admin_token,
            "/api/v1/operation/halls/1/walls/" + std::to_string(wall_id), drogon::Delete, "DELETE"));
        expect_error(response, 404, "WALL_NOT_FOUND");

        // P4a: partial geometry commands keep unsent fields, share the hall
        // version and treat a client version as informative only.
        response = controller.handle(authenticated(session, admin_token, "/api/v1/operation/halls/1/tables",
            drogon::Post, "POST", R"({"identifier":"P4T","x":1,"y":2,"width":10,"height":20})"));
        if (status(response) != 201) return 1;
        auto p4_table = *response->getJsonObject();
        response = controller.handle(authenticated(session, admin_token, "/api/v1/operation/halls/1/walls",
            drogon::Post, "POST", R"({"x":0,"y":0,"width":100,"height":50})"));
        if (status(response) != 201) return 1;
        auto p4_wall = *response->getJsonObject();
        response = controller.handle(authenticated(session, admin_token, "/api/v1/operation/halls/2/tables",
            drogon::Post, "POST", R"({"identifier":"P4O","x":1,"y":1,"width":1,"height":1})"));
        if (status(response) != 201) return 1;
        auto p4_other_table = *response->getJsonObject();
        auto p4_table_path = "/api/v1/operation/halls/1/tables/" +
            std::to_string(p4_table["id"].asInt());
        auto p4_wall_path = "/api/v1/operation/halls/1/walls/" +
            std::to_string(p4_wall["id"].asInt());
        auto p4_proofs = repo.proofs;
        response = controller.handle(authenticated(session, waiter_token, p4_table_path,
            drogon::Patch, "PATCH", R"({"x":5})"));
        expect_error(response, 403, "HALL_FORBIDDEN");
        response = controller.handle(authenticated(session, waiter_token, p4_wall_path,
            drogon::Patch, "PATCH", R"({"x":5})"));
        expect_error(response, 403, "HALL_FORBIDDEN");
        if (repo.proofs != p4_proofs + 2 || repo.table_updates || repo.wall_updates) return 1;
        for (const auto& body : {R"({})", R"({"version":9})"}) {
            response = controller.handle(authenticated(session, admin_token, p4_table_path,
                drogon::Patch, "PATCH", body));
            expect_error(response, 400, "VALIDATION_ERROR");
        }
        for (const auto& body : {R"({"x":"5"})", R"({"x":5,"extra":1})",
                 R"({"x":5,"version":0})", R"({"x":5,"version":1.5})"}) {
            response = controller.handle(authenticated(session, admin_token, p4_table_path,
                drogon::Patch, "PATCH", body));
            expect_error(response, 400, "INVALID_JSON");
        }
        for (const auto& body : {R"({"width":0})", R"({"height":-1})",
                 R"({"rotation":-1})", R"({"rotation":360})"}) {
            response = controller.handle(authenticated(session, admin_token, p4_wall_path,
                drogon::Patch, "PATCH", body));
            expect_error(response, 400, "VALIDATION_ERROR");
        }
        for (const auto& missing : {
                 "/api/v1/operation/halls/999/tables/" + std::to_string(p4_table["id"].asInt()),
                 "/api/v1/operation/halls/zero/tables/" + std::to_string(p4_table["id"].asInt())}) {
            response = controller.handle(authenticated(session, admin_token, missing,
                drogon::Patch, "PATCH", R"({"x":5})"));
            expect_error(response, 404, "HALL_NOT_FOUND");
        }
        for (const auto& missing : std::vector<std::string>{
                 "/api/v1/operation/halls/1/tables/zero",
                 "/api/v1/operation/halls/1/tables/999",
                 "/api/v1/operation/halls/1/tables/" +
                     std::to_string(p4_other_table["id"].asInt())}) {
            response = controller.handle(authenticated(session, admin_token, missing,
                drogon::Patch, "PATCH", R"({"x":5})"));
            expect_error(response, 404, "TABLE_NOT_FOUND");
        }
        response = controller.handle(authenticated(session, admin_token,
            "/api/v1/operation/halls/999/walls/" + std::to_string(p4_wall["id"].asInt()),
            drogon::Patch, "PATCH", R"({"x":5})"));
        expect_error(response, 404, "HALL_NOT_FOUND");
        for (const auto& missing : std::vector<std::string>{
                 "/api/v1/operation/halls/1/walls/zero",
                 "/api/v1/operation/halls/1/walls/999"}) {
            response = controller.handle(authenticated(session, admin_token, missing,
                drogon::Patch, "PATCH", R"({"x":5})"));
            expect_error(response, 404, "WALL_NOT_FOUND");
        }
        if (repo.table_updates || repo.wall_updates) return 1;

        response = controller.handle(authenticated(session, admin_token, p4_table_path,
            drogon::Patch, "PATCH", R"({"x":5})"));
        if (status(response) != 200) return 1;
        auto table_patch = *response->getJsonObject();
        if (table_patch["table"]["id"].asInt() != p4_table["id"].asInt() ||
            table_patch["table"]["identifier"] != "P4T") return 1;
        if (table_patch["table"]["x"].asDouble() != 5 ||
            table_patch["table"]["y"].asDouble() != 2 ||
            table_patch["table"]["width"].asDouble() != 10 ||
            table_patch["table"]["height"].asDouble() != 20 ||
            table_patch["table"]["rotation"].asDouble() != 0) return 1;
        if (table_patch["layoutVersion"].asInt() != 2) return 1;
        if (table_patch["table"].isMember("layoutVersion")) return 1;
        if (response->getHeader("cache-control") != "no-store") return 1;
        if (publisher.last()["kind"] != "table.updated" ||
            publisher.last()["entityId"].asInt() != table_patch["table"]["id"].asInt() ||
            publisher.last()["fields"].size() != 1 ||
            publisher.last()["fields"]["x"].asDouble() != 5) return 1;

        response = controller.handle(authenticated(session, admin_token, p4_table_path,
            drogon::Patch, "PATCH", R"({"y":7,"rotation":90,"version":1})"));
        table_patch = *response->getJsonObject();
        if (status(response) != 200 || table_patch["layoutVersion"].asInt() != 3) return 1;
        if (table_patch["table"]["x"].asDouble() != 5 ||
            table_patch["table"]["y"].asDouble() != 7 ||
            table_patch["table"]["rotation"].asDouble() != 90) return 1;
        if (publisher.last()["fields"].size() != 2 ||
            publisher.last()["fields"]["y"].asDouble() != 7 ||
            publisher.last()["fields"]["rotation"].asDouble() != 90) return 1;
        auto p4_effective = repo.table_effective;
        auto p4_events = publisher.events.size();
        response = controller.handle(authenticated(session, admin_token, p4_table_path,
            drogon::Patch, "PATCH", R"({"x":5})"));
        table_patch = *response->getJsonObject();
        if (status(response) != 200 || table_patch["layoutVersion"].asInt() != 3) return 1;
        if (repo.table_effective != p4_effective ||
            publisher.events.size() != p4_events) return 1;

        response = controller.handle(authenticated(session, admin_token, p4_wall_path,
            drogon::Patch, "PATCH", R"({"rotation":45,"version":1})"));
        if (status(response) != 200) return 1;
        auto wall_patch = *response->getJsonObject();
        if (wall_patch["wall"]["id"].asInt() != p4_wall["id"].asInt() ||
            wall_patch["wall"]["x"].asDouble() != 0 ||
            wall_patch["wall"]["y"].asDouble() != 0 ||
            wall_patch["wall"]["width"].asDouble() != 100 ||
            wall_patch["wall"]["height"].asDouble() != 50 ||
            wall_patch["wall"]["rotation"].asDouble() != 45) return 1;
        if (wall_patch["layoutVersion"].asInt() != 4 ||
            wall_patch["wall"].isMember("identifier")) return 1;

        response = controller.handle(authenticated(session, admin_token,
            "/api/v1/operation/halls/2/tables/" +
                std::to_string(p4_other_table["id"].asInt()),
            drogon::Patch, "PATCH", R"({"width":99})"));
        auto other_patch = *response->getJsonObject();
        if (status(response) != 200 || other_patch["layoutVersion"].asInt() != 2 ||
            other_patch["table"]["width"].asDouble() != 99 ||
            other_patch["table"]["height"].asDouble() != 1) return 1;

        // P4c: an assigned waiter edits geometry only in an assigned, visible
        // hall. Unassigned or hidden halls answer HALL_FORBIDDEN, not
        // ADMIN_REQUIRED, and every structural write stays admin-only.
        auto p4c_table_updates = repo.table_updates, p4c_wall_updates = repo.wall_updates;
        auto p4c_proofs = repo.proofs;
        response = controller.handle(authenticated(session, waiter_token, p4_table_path,
            drogon::Patch, "PATCH", R"({"x":8})"));
        expect_error(response, 403, "HALL_FORBIDDEN");
        response = controller.handle(authenticated(session, waiter_token, p4_wall_path,
            drogon::Patch, "PATCH", R"({"x":8})"));
        expect_error(response, 403, "HALL_FORBIDDEN");
        if (repo.proofs != p4c_proofs + 2 ||
            repo.table_updates != p4c_table_updates || repo.wall_updates != p4c_wall_updates)
            return 1;

        response = controller.handle(authenticated(session, admin_token,
            "/api/v1/operation/halls/1/employees", drogon::Post, "POST", R"({"userId":7})"));
        expect_empty(response, 204);
        auto p4c_visible_before = repo.layout_version(1);
        response = controller.handle(authenticated(session, waiter_token, p4_table_path,
            drogon::Patch, "PATCH", R"({"x":8})"));
        if (status(response) != 200) return 1;
        auto waiter_table_patch = *response->getJsonObject();
        if (waiter_table_patch["table"]["x"].asDouble() != 8 ||
            waiter_table_patch["table"]["y"].asDouble() != 7 ||
            waiter_table_patch["layoutVersion"].asInt() != p4c_visible_before + 1) return 1;
        auto p4c_after_table = repo.layout_version(1);
        response = controller.handle(authenticated(session, waiter_token, p4_wall_path,
            drogon::Patch, "PATCH", R"({"rotation":15})"));
        if (status(response) != 200) return 1;
        auto waiter_wall_patch = *response->getJsonObject();
        if (waiter_wall_patch["wall"]["rotation"].asDouble() != 15 ||
            waiter_wall_patch["layoutVersion"].asInt() != p4c_after_table + 1) return 1;

        auto p4c_table_creates = repo.table_creates;
        response = controller.handle(authenticated(session, waiter_token,
            "/api/v1/operation/halls/1/tables", drogon::Post, "POST",
            R"({"identifier":"W","x":0,"y":0,"width":1,"height":1})"));
        expect_error(response, 403, "ADMIN_REQUIRED");
        response = controller.handle(authenticated(session, waiter_token,
            "/api/v1/operation/halls/1/tables/" + std::to_string(p4_table["id"].asInt()),
            drogon::Delete, "DELETE"));
        expect_error(response, 403, "ADMIN_REQUIRED");
        response = controller.handle(authenticated(session, waiter_token,
            "/api/v1/operation/halls/1/walls/" + std::to_string(p4_wall["id"].asInt()),
            drogon::Delete, "DELETE"));
        expect_error(response, 403, "ADMIN_REQUIRED");
        if (repo.table_creates != p4c_table_creates) return 1;

        // A hidden assigned hall is forbidden to the waiter but remains
        // editable by an administrator.
        response = controller.handle(authenticated(session, admin_token,
            "/api/v1/operation/halls/1", drogon::Patch, "PATCH", R"({"hidden":true})"));
        if (status(response) != 200) return 1;
        auto p4c_hidden_updates = repo.table_updates;
        response = controller.handle(authenticated(session, waiter_token, p4_table_path,
            drogon::Patch, "PATCH", R"({"x":9})"));
        expect_error(response, 403, "HALL_FORBIDDEN");
        if (repo.table_updates != p4c_hidden_updates) return 1;
        response = controller.handle(authenticated(session, admin_token, p4_table_path,
            drogon::Patch, "PATCH", R"({"x":9})"));
        if (status(response) != 200 ||
            (*response->getJsonObject())["table"]["x"].asDouble() != 9) return 1;
        response = controller.handle(authenticated(session, admin_token,
            "/api/v1/operation/halls/1", drogon::Patch, "PATCH", R"({"hidden":false})"));
        if (status(response) != 200) return 1;

        // Visible but unassigned: the waiter is forbidden.
        response = controller.handle(authenticated(session, admin_token,
            "/api/v1/operation/halls/3/tables", drogon::Post, "POST",
            R"({"identifier":"U","x":0,"y":0,"width":1,"height":1})"));
        if (status(response) != 201) return 1;
        auto unassigned_table = *response->getJsonObject();
        response = controller.handle(authenticated(session, waiter_token,
            "/api/v1/operation/halls/3/tables/" +
                std::to_string(unassigned_table["id"].asInt()),
            drogon::Patch, "PATCH", R"({"x":2})"));
        expect_error(response, 403, "HALL_FORBIDDEN");

        // Missing hall is 404 for the waiter; a missing entity inside an
        // assigned hall keeps the entity-specific 404.
        response = controller.handle(authenticated(session, waiter_token,
            "/api/v1/operation/halls/999/tables/" + std::to_string(p4_table["id"].asInt()),
            drogon::Patch, "PATCH", R"({"x":2})"));
        expect_error(response, 404, "HALL_NOT_FOUND");
        response = controller.handle(authenticated(session, waiter_token,
            "/api/v1/operation/halls/1/tables/999", drogon::Patch, "PATCH", R"({"x":2})"));
        expect_error(response, 404, "TABLE_NOT_FOUND");
        response = controller.handle(authenticated(session, waiter_token,
            "/api/v1/operation/halls/1/walls/zero", drogon::Patch, "PATCH", R"({"x":2})"));
        expect_error(response, 404, "WALL_NOT_FOUND");

        // Administrative activity log: admin-only read, newest first, JSON
        // shape, limits and the author copied from the token claims.
        auto author_token = session.token("admin", "admin", 1, "Ana Pérez", "ana");
        auto activity_before = repo.activity_store.size();
        response = controller.handle(authenticated(session, author_token,
            "/api/v1/operation/halls", drogon::Post, "POST", R"({"name":"ConAutor"})"));
        if (status(response) != 201) return 1;
        auto authored_hall = (*response->getJsonObject())["id"].asInt();
        if (repo.activity_store.size() != activity_before + 1) return 1;
        const auto& authored = repo.activity_store.back();
        if (authored.author_id != 1 || authored.author_name != "Ana Pérez" ||
            authored.type != "Salones" || authored.hall_id != authored_hall ||
            authored.modification.find("ConAutor") == std::string::npos) return 1;

        response = controller.handle(authenticated(session, author_token,
            "/api/v1/operation/activities"));
        if (status(response) != 200) return 1;
        auto activities_body = *response->getJsonObject();
        auto& activities = activities_body["activities"];
        if (!activities.isArray() ||
            activities.size() != static_cast<Json::ArrayIndex>(repo.activity_store.size()))
            return 1;
        if (activities[0]["id"].asInt64() != authored.id ||
            activities[0]["authorId"].asInt() != 1 ||
            activities[0]["author"] != "Ana Pérez" ||
            activities[0]["type"] != "Salones" ||
            activities[0]["hallId"].asInt() != authored_hall ||
            activities[0]["createdAt"] != "2026-11-26T12:00:00Z") return 1;
        for (const auto* key : {"id", "authorId", "author", "type", "modification",
                 "hallId", "createdAt"})
            if (!activities[0].isMember(key)) return 1;
        if (response->getHeader("cache-control") != "no-store") return 1;

        auto limited_request = authenticated(session, author_token,
            "/api/v1/operation/activities");
        limited_request->setQueryParameter("limit", "1");
        response = controller.handle(limited_request);
        if (status(response) != 200 ||
            (*response->getJsonObject())["activities"].size() != 1 ||
            (*response->getJsonObject())["activities"][0]["id"].asInt64() != authored.id)
            return 1;
        for (const auto* bad : {"0", "101", "abc"}) {
            auto invalid_request = authenticated(session, author_token,
                "/api/v1/operation/activities");
            invalid_request->setQueryParameter("limit", bad);
            expect_error(controller.handle(invalid_request), 400, "VALIDATION_ERROR");
        }
        response = controller.handle(authenticated(session, waiter_token,
            "/api/v1/operation/activities"));
        expect_error(response, 403, "ADMIN_REQUIRED");

        // A no-op stores nothing; a failing activity insert does not change
        // the already committed mutation response or its state.
        auto noop_before = repo.activity_store.size();
        response = controller.handle(authenticated(session, admin_token,
            "/api/v1/operation/halls/1", drogon::Patch, "PATCH", R"({"hidden":false})"));
        if (status(response) != 200 || repo.activity_store.size() != noop_before) return 1;
        repo.fail_activity = true;
        response = controller.handle(authenticated(session, admin_token,
            "/api/v1/operation/halls/1", drogon::Patch, "PATCH", R"({"hidden":true})"));
        if (status(response) != 200 || !(*response->getJsonObject())["hidden"].asBool() ||
            repo.activity_store.size() != noop_before) return 1;
        repo.fail_activity = false;
        response = controller.handle(authenticated(session, admin_token,
            "/api/v1/operation/halls/1", drogon::Patch, "PATCH", R"({"hidden":false})"));
        if (status(response) != 200 || repo.activity_store.size() != noop_before + 1) return 1;

        // A failing publisher is isolated from the committed response and is
        // never retried; the HTTP client still sees success.
        publisher.fail = true;
        auto events_before_failure = publisher.events.size();
        response = controller.handle(authenticated(session, admin_token,
            "/api/v1/operation/halls/1", drogon::Patch, "PATCH", R"({"hidden":true})"));
        if (status(response) != 200 || !(*response->getJsonObject())["hidden"].asBool() ||
            publisher.events.size() != events_before_failure) return 1;
        publisher.fail = false;
        response = controller.handle(authenticated(session, admin_token,
            "/api/v1/operation/halls/1", drogon::Patch, "PATCH", R"({"hidden":false})"));
        if (status(response) != 200) return 1;

        repo.accept = false;
        proofs = repo.proofs;
        response = controller.handle(authenticated(session, waiter_token, "/api/v1/operation/halls"));
        expect_error(response, 401, "INVALID_DPOP_PROOF");
        if (repo.proofs != proofs + 1) return 1;
        repo.accept = true;
        repo.failure = true;
        response = controller.handle(authenticated(session, waiter_token, "/api/v1/operation/halls"));
        expect_error(response, 500, "INTERNAL_ERROR");
        if (response->body().find("SECRET") != std::string_view::npos) return 1;
        std::cout << "http passed\n";
    } catch (const std::exception& e) { std::cerr << e.what() << '\n'; return 1; }
}
