#include "features/halls/http_controller.h"
#include "features/auth/crypto.h"
#include "fixtures.h"
#include <iostream>
#include <set>
#include <utility>
using namespace operation;
namespace {
class FakeRepository : public Repository {
public:
    int proofs = 0, reads = 0, layouts = 0, creates = 0, updates = 0, assigns = 0, removes = 0;
    int last_user = 0;
    bool accept = true, health = true, failure = false;
    std::vector<Hall> stored;
    std::optional<Layout> stored_layout;
    std::set<std::pair<int, int>> assignments;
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
    Hall create_hall(const std::string& name) override {
        ++creates;
        for (const auto& hall : stored)
            if (hall.name == name) throw AuthError(409, "HALL_EXISTS");
        Hall hall{next_id++, name, false, false};
        stored.push_back(hall);
        return hall;
    }
    std::optional<Hall> update_hall_hidden(int hall_id, bool hidden) override {
        for (auto& hall : stored) {
            if (hall.id != hall_id) continue;
            ++updates;
            hall.hidden = hidden;
            return hall;
        }
        return std::nullopt;
    }
    void assign_employee(int hall_id, int user_id) override {
        for (const auto& hall : stored)
            if (hall.id == hall_id) {
                ++assigns;
                assignments.insert({hall_id, user_id});
                return;
            }
        throw AuthError(404, "HALL_NOT_FOUND");
    }
    void remove_employee(int hall_id, int user_id) override {
        for (const auto& hall : stored)
            if (hall.id == hall_id) {
                ++removes;
                assignments.erase({hall_id, user_id});
                return;
            }
        throw AuthError(404, "HALL_NOT_FOUND");
    }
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
        throw std::runtime_error("unexpected error response");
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
        WorkerPool workers(1, 1);
        Security security(session.public_key(), "test", "issuer", "https://example.test",
            [&] { return session.now; }, 60);
        HttpController controller(security, repo, workers, [&] { return session.now; });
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
        repo.stored_layout = visible;
        response = controller.handle(authenticated(session, waiter_token, "/api/v1/operation/halls/1/layout"));
        if (status(response) != 200 || (*response->getJsonObject())["hall"]["id"].asInt() != 1) return 1;
        if ((*response->getJsonObject())["tables"].size() != 1) return 1;
        Layout hidden{repo.stored[1], {}, {}, {}};
        repo.stored_layout = hidden;
        response = controller.handle(authenticated(session, waiter_token, "/api/v1/operation/halls/2/layout"));
        expect_error(response, 403, "HALL_FORBIDDEN");
        response = controller.handle(authenticated(session, admin_token, "/api/v1/operation/halls/2/layout"));
        if (status(response) != 200 || !(*response->getJsonObject())["hall"]["hidden"].asBool()) return 1;
        Layout other{repo.stored[2], {}, {}, {}};
        repo.stored_layout = other;
        response = controller.handle(authenticated(session, waiter_token, "/api/v1/operation/halls/3/layout"));
        expect_error(response, 403, "HALL_FORBIDDEN");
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
        response = controller.handle(authenticated(session, admin_token, "/api/v1/operation/halls/1",
            drogon::Patch, "PATCH", R"({"hidden":false})"));
        if (status(response) != 200 || (*response->getJsonObject())["hidden"].asBool()) return 1;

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
        response = controller.handle(authenticated(session, admin_token, "/api/v1/operation/halls/1/employees",
            drogon::Post, "POST", R"({"userId":7})"));
        expect_empty(response, 204);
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
        response = controller.handle(authenticated(session, admin_token, "/api/v1/operation/halls/1/employees/7",
            drogon::Delete, "DELETE"));
        expect_empty(response, 204);
        if (repo.removes != 2 || repo.assignments.count({1, 7})) return 1;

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
