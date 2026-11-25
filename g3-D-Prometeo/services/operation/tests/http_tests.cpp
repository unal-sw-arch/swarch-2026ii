#include "features/halls/http_controller.h"
#include "features/auth/crypto.h"
#include "fixtures.h"
#include <iostream>
using namespace operation;
namespace {
class FakeRepository : public Repository {
public:
    int proofs = 0, reads = 0, layouts = 0, last_user = 0;
    bool accept = true, health = true, failure = false;
    std::vector<Hall> stored;
    std::optional<Layout> stored_layout;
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
};
drogon::HttpRequestPtr authenticated(const fixture::Session& session, const std::string& token,
    const std::string& path, drogon::HttpMethod method = drogon::Get, const std::string& verb = "GET") {
    auto request = drogon::HttpRequest::newHttpRequest();
    request->setPath(path);
    request->setMethod(method);
    request->addHeader("Authorization", "DPoP " + token);
    request->addHeader("DPoP", session.proof(token, verb, path));
    request->addHeader("Host", "attacker.invalid");
    request->addHeader("Forwarded", "proto=http;host=attacker.invalid");
    return request;
}
int status(const drogon::HttpResponsePtr& response) { return static_cast<int>(response->statusCode()); }
std::string code(const drogon::HttpResponsePtr& response) {
    return (*response->getJsonObject())["error"].asString();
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
        if (status(response) != 403 || code(response) != "HALL_FORBIDDEN") return 1;
        response = controller.handle(authenticated(session, admin_token, "/api/v1/operation/halls/2/layout"));
        if (status(response) != 200 || !(*response->getJsonObject())["hall"]["hidden"].asBool()) return 1;
        Layout other{repo.stored[2], {}, {}, {}};
        repo.stored_layout = other;
        response = controller.handle(authenticated(session, waiter_token, "/api/v1/operation/halls/3/layout"));
        if (status(response) != 403 || code(response) != "HALL_FORBIDDEN") return 1;
        response = controller.handle(authenticated(session, waiter_token, "/api/v1/operation/halls/9/layout"));
        if (status(response) != 404 || code(response) != "HALL_NOT_FOUND") return 1;
        response = controller.handle(authenticated(session, waiter_token, "/api/v1/operation/halls/zero/layout"));
        if (status(response) != 404 || code(response) != "HALL_NOT_FOUND") return 1;
        response = controller.handle(authenticated(session, waiter_token, "/api/v1/operation/other"));
        if (status(response) != 404 || code(response) != "NOT_FOUND") return 1;
        response = controller.handle(authenticated(session, waiter_token, "/api/v1/operation/halls",
            drogon::Post, "POST"));
        if (status(response) != 404) return 1;

        repo.accept = false;
        auto before = repo.reads;
        response = controller.handle(authenticated(session, waiter_token, "/api/v1/operation/halls"));
        if (status(response) != 401 || code(response) != "INVALID_DPOP_PROOF" || repo.reads != before) return 1;
        repo.accept = true;
        repo.failure = true;
        response = controller.handle(authenticated(session, waiter_token, "/api/v1/operation/halls"));
        if (status(response) != 500 || code(response) != "INTERNAL_ERROR") return 1;
        if (response->body().find("SECRET") != std::string_view::npos) return 1;
        std::cout << "http passed\n";
    } catch (const std::exception& e) { std::cerr << e.what() << '\n'; return 1; }
}
