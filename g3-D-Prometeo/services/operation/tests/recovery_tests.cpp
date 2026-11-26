#include "features/halls/http_controller.h"
#include "features/orders/postgres.h"
#include "fixtures.h"
#include <cstdlib>
#include <future>
#include <iostream>
#include <latch>

using namespace operation;
namespace {
void check(bool ok, const char* reason) {
    if (!ok) throw std::runtime_error(reason);
}
class NoEvents final : public EventPublisher {
public:
    void publish(const Json::Value&) override {}
};
}

int main() {
    const auto* url = std::getenv("OPERATION_TEST_DATABASE_URL");
    if (!url) {
        std::cout << "SKIP: isolated TLS PostgreSQL not configured\n";
        return 77;
    }
    try {
        fixture::Session session;
        PostgresRepository repository(url);
        PostgresOrders orders(url);
        const auto hall = repository.create_hall("recovery-" + sha256url(session.public_key()));
        repository.assign_employee(hall.id, 7);
        const auto table = repository.create_table(hall.id, {"T1", 1, 2, 80, 60, 0});
        const auto before = *repository.versions(7, hall.id);
        Security security(session.public_key(), "test", "issuer",
            "https://example.test", [&] { return session.now; }, 60);
        WorkerPool pool(1, 1);
        NoEvents events;
        HttpController controller(security, repository, orders, pool,
            [&] { return session.now; }, events);
        const auto admin = session.token();
        const auto waiter = session.token("waiter", "operational", 7);
        int nonce = 0;
        auto request = [&](const std::string& token, const std::string& suffix,
            drogon::HttpMethod method = drogon::Get, const std::string& body = "") {
            auto req = drogon::HttpRequest::newHttpRequest();
            const auto path = "/api/v1/operation/halls/" + std::to_string(hall.id) + suffix;
            req->setPath(path);
            req->setMethod(method);
            req->addHeader("Authorization", "DPoP " + token);
            req->addHeader("DPoP", session.proof(token,
                method == drogon::Get ? "GET" : "PATCH", path,
                "recovery-" + std::to_string(++nonce)));
            if (method == drogon::Patch) {
                req->addHeader("Content-Type", "application/json");
                req->setBody(body);
            }
            return req;
        };

        // Pause a real repository read after hall+versions are read. PATCH and
        // permission updates commit before the remaining collections are read.
        // No sleep/polling and no serialization of the concurrent writer.
        std::latch pinned(1), release(1);
        PostgresRepository reader(url, [&] {
            pinned.count_down();
            release.wait();
        });
        auto snapshot = std::async(std::launch::async, [&] { return reader.layout(7, hall.id); });
        pinned.wait();
        auto patch = controller.handle(request(waiter, "/tables/" + std::to_string(table.id),
            drogon::Patch, R"({"x":42,"version":1})"));
        auto hidden = controller.handle(request(admin, "", drogon::Patch, R"({"hidden":true})"));
        release.count_down();
        auto old = snapshot.get();
        check(patch->statusCode() == drogon::k200OK, "concurrent HTTP geometry PATCH");
        check(hidden->statusCode() == drogon::k200OK, "concurrent HTTP permission PATCH");
        check(old && old->tables.size() == 1 && old->tables[0].x == 1,
            "snapshot mixed old versions with new geometry");
        check(!old->hall.hidden && old->hall.assigned &&
            old->layout_version == before.layout_version &&
            old->permissions_version == before.permissions_version,
            "snapshot must preserve old hall, permissions and versions together");
        const auto current = *repository.layout(7, hall.id);
        check(current.tables[0].x == 42 && current.hall.hidden &&
            current.layout_version == before.layout_version + 1 &&
            current.permissions_version == before.permissions_version + 1,
            "next snapshot sees committed geometry, permissions and versions");
        auto get = request(admin, "/versions");
        auto versions = controller.handle(get);
        check(versions->statusCode() == drogon::k200OK &&
            versions->getJsonObject()->size() == 4 &&
            (*versions->getJsonObject())["hallId"] == hall.id &&
            (*versions->getJsonObject())["layoutVersion"].asInt64() == current.layout_version &&
            (*versions->getJsonObject())["permissionsVersion"].asInt64() == current.permissions_version &&
            (*versions->getJsonObject())["ordersVersion"].asInt64() == current.orders_version,
            "admin versions includes hidden hall and exact current versions");
        check(controller.handle(get)->statusCode() == drogon::k401Unauthorized,
            "versions shares persistent DPoP replay protection");
        auto forbidden = controller.handle(request(waiter, "/versions"));
        check(forbidden->statusCode() == drogon::k403Forbidden &&
            (*forbidden->getJsonObject())["error"] == "HALL_FORBIDDEN",
            "hidden waiter versions denied");
        repository.update_hall_hidden(hall.id, false);
        check(controller.handle(request(waiter, "/versions"))->statusCode() == drogon::k200OK,
            "assigned visible waiter versions authorized");
        repository.remove_employee(hall.id, 7);
        check(controller.handle(request(waiter, "/versions"))->statusCode() == drogon::k403Forbidden,
            "unassigned waiter versions denied");
        auto missing = drogon::HttpRequest::newHttpRequest();
        const auto path = "/api/v1/operation/halls/2147483647/versions";
        missing->setPath(path);
        missing->addHeader("Authorization", "DPoP " + waiter);
        missing->addHeader("DPoP", session.proof(waiter, "GET", path, "missing-hall"));
        check(controller.handle(missing)->statusCode() == drogon::k404NotFound,
            "missing hall remains 404 for waiter");
        std::cout << "recovery PostgreSQL snapshot/HTTP versions passed\n";
    } catch (const std::exception& error) {
        std::cerr << error.what() << '\n';
        return 1;
    }
}
