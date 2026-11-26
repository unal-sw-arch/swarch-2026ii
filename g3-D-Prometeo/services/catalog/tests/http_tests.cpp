#include "features/catalog/http_controller.h"
#include "features/catalog/product_events.h"
#include "features/auth/crypto.h"
#include "fixtures.h"
#ifdef CATALOG_DROGON_SOURCE
#include "HttpRequestImpl.h"
#endif
#include <openssl/pem.h>
#include <iostream>
using namespace catalog;
class FakeRepository : public Repository {
public:
    int reads = 0, writes = 0, proofs = 0;
    bool accept = true, health = true, failure = false, emit_product = false;
    Ids emitted_halls{1,2};
    bool healthy() override { return health; }
    bool consume(const ValidatedProof&, Timestamp) override { ++proofs; return accept; }
    Json::Value snapshot(int id) override {
        ++reads;
        if (failure) throw std::runtime_error("SECRET MUST NOT ESCAPE");
        Json::Value body; body["menus"] = Json::Value(Json::arrayValue);
        if (id != 99) { Json::Value menu; menu["id"] = 1; body["menus"].append(menu); }
        return body;
    }
    Reply mutate(const std::string&, const std::string&, const Json::Value&) override {
        ++writes;
        Reply reply{200,{}};
        if (emit_product) {
            Json::Value product;
            product["id"] = 5; product["name"] = "Café"; product["value"] = Json::Int64(3500);
            product["active"] = true; product["menuId"] = 1; product["categoryId"] = 2;
            product["hallIds"] = ids_json(emitted_halls);
            reply.product_events.push_back(product);
        }
        return reply;
    }
};
class ThrowingTransport final : public ProductEventTransport {
public:
    void publish(const std::string&) override { throw std::runtime_error("broker down"); }
};
class CapturingTransport final : public ProductEventTransport {
public:
    std::vector<std::string> bodies;
    void publish(const std::string& body) override { bodies.push_back(body); }
};
int main() {
    try {
        fixture::Session session;
        Security security(session.public_key(), "test", "issuer", "https://example.test", [] { return 1700000000; }, 60);
        FakeRepository repo; WorkerPool workers(1,1);
        HttpController controller(security,repo,workers,[] { return 1700000000; });
        auto request = drogon::HttpRequest::newHttpRequest();
        request->setPath("/health");
        auto response = controller.handle(request);
        if (response->statusCode() != 200 || response->getJsonObject()->operator[]("database") != "ok") return 1;
        request->setPath("/api/v1/catalog");
        response = controller.handle(request);
        if (response->statusCode() != 401 || repo.reads || repo.writes || repo.proofs) return 1;
        request->addHeader("Authorization", "Bearer token");
        if (controller.handle(request)->statusCode() != 401) return 1;
        request->setPath("/api/v1/catalog/admin/menus"); request->setMethod(drogon::Post);
        if (controller.handle(request)->statusCode() != 401 || repo.writes) return 1;
        Security valid_security(session.public_key(),"test","issuer","https://example.test",[&] { return session.now; },60);
        HttpController valid_controller(valid_security,repo,workers,[&] { return session.now; });
        auto token = session.token();
        auto authenticated = [&](const std::string& path, drogon::HttpMethod method, const std::string& verb) {
            auto req = drogon::HttpRequest::newHttpRequest();
            req->setPath(path); req->setMethod(method);
            req->addHeader("Authorization","DPoP "+token);
            req->addHeader("DPoP",session.proof(token,verb,path));
            req->addHeader("Host","attacker.invalid");
            req->addHeader("Forwarded","proto=http;host=attacker.invalid");
            return req;
        };
        for (const auto& path : {"/api/v1/catalog","/api/v1/catalog/menus","/api/v1/catalog/menus/1"}) {
            auto req = authenticated(path,drogon::Get,"GET");
            if (valid_controller.handle(req)->statusCode() != 200) return 1;
        }
        auto req = authenticated("/api/v1/catalog/menus/99",drogon::Get,"GET");
        if (valid_controller.handle(req)->statusCode() != 404) return 1;
        req = authenticated("/api/v1/catalog",drogon::Get,"GET");
        repo.accept = false; auto reads = repo.reads;
        if (valid_controller.handle(req)->statusCode() != 401 || repo.reads != reads) return 1;
        repo.accept = true; repo.failure = true;
        auto failed = valid_controller.handle(req);
        if (failed->statusCode() != 500 || failed->body().find("SECRET") != std::string_view::npos) return 1;
        repo.failure = false;
        req = authenticated("/api/v1/catalog/admin/menus",drogon::Post,"POST");
        req->addHeader("Content-Type","application/json"); req->setBody("{");
        if (valid_controller.handle(req)->statusCode() != 400 || repo.writes) return 1;
        req->setBody(R"({"name":"Menu","hallAssignments":[]})");
        if (valid_controller.handle(req)->statusCode() != 200 || repo.writes != 1) return 1;
        // Un fallo de broker tras el COMMIT no cambia la respuesta HTTP.
        ThrowingTransport broker;
        ProductEventPublisher publisher(broker,[] { return 1700000000; });
        HttpController event_controller(valid_security,repo,workers,
            [&] { return session.now; },&publisher);
        repo.emit_product = true;
        auto event_req = authenticated("/api/v1/catalog/admin/menus",drogon::Post,"POST");
        event_req->addHeader("Content-Type","application/json");
        event_req->setBody(R"({"name":"Otro","hallAssignments":[]})");
        if (event_controller.handle(event_req)->statusCode() != 200 || repo.writes != 2) return 1;
        // PUT /halls/{id}/menus publica los productos afectados con sus nuevos
        // hallIds efectivos (el repositorio los devuelve tras el COMMIT).
        CapturingTransport capture;
        ProductEventPublisher hall_publisher(capture,[] { return 1700000000; });
        HttpController hall_controller(valid_security,repo,workers,
            [&] { return session.now; },&hall_publisher);
        repo.emitted_halls = {7,8};
        auto hall_req = authenticated("/api/v1/catalog/admin/halls/9/menus",drogon::Put,"PUT");
        hall_req->addHeader("Content-Type","application/json");
        hall_req->setBody(R"({"primaryMenuId":1,"secondaryMenus":[]})");
        if (hall_controller.handle(hall_req)->statusCode() != 200 || capture.bodies.size() != 1) return 1;
        auto hall_event = strict_json(capture.bodies[0]);
        if (hall_event["product"]["hallIds"].size() != 2 ||
            hall_event["product"]["hallIds"][0].asInt() != 7 ||
            hall_event["product"]["hallIds"][1].asInt() != 8) return 1;
        repo.emit_product = false;
#ifdef CATALOG_DROGON_SOURCE
        for (const auto& header : {"Authorization","DPoP"}) {
            auto raw = std::make_shared<drogon::HttpRequestImpl>(nullptr);
            raw->setMethod(drogon::Get); raw->setPath(std::string("/api/v1/catalog"));
            raw->addHeader("authorization","DPoP "+token);
            raw->addHeader("dpop",session.proof(token,"GET","/api/v1/catalog"));
            std::string line = std::string(header)+": "+
                (std::string(header) == "Authorization" ? "DPoP "+token : session.proof(token,"GET","/api/v1/catalog"));
            // Real pinned parser overload, not request's replacing map setter.
            raw->addHeader(line.data(),line.data()+line.find(':'),line.data()+line.size());
            auto proofs = repo.proofs;
            if (valid_controller.handle(raw)->statusCode() != 401 || repo.proofs != proofs) return 1;
        }
        auto raw = std::make_shared<drogon::HttpRequestImpl>(nullptr);
        const std::string encoded = "/api/v1/catalog/m%65nus";
        raw->setMethod(drogon::Get); raw->setPath(encoded.data(),encoded.data()+encoded.size());
        raw->addHeader("authorization","DPoP "+token);
        raw->addHeader("dpop",session.proof(token,"GET",encoded));
        if (valid_controller.handle(raw)->statusCode() != 200) return 1;
#endif
        std::cout << "http passed\n";
    } catch (const std::exception& e) { std::cerr << e.what() << '\n'; return 1; }
}
