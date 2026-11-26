#include "features/auth/http_controller.h"
#include "features/auth/crypto.h"
#include "features/sessions/session_service.h"
#include "test_keys.h"
#include <iostream>
#include <map>
#include <set>
#include <vector>
#ifdef IDENTITY_DROGON_SOURCE
#include "HttpRequestImpl.h"
#endif
using namespace identity;
namespace {
struct Memory : UserRepository, ReplayRepository, SessionRepository {
    StoredUser user{{1, "admin", "admin", Role::admin}, test::password_hash("admin")};
    std::set<std::string> used;
    std::map<std::string, StoredSession> rows;
    bool fail_create = false;
    bool fail_load = false;
    std::optional<StoredUser> find(const std::string& username) override {
        return username == "admin" ? std::optional(user) : std::nullopt;
    }
    bool consume(const ValidatedProof& proof, Timestamp) override {
        return used.insert(proof.jkt + ":" + proof.jti).second;
    }
    bool create(const Session& session) override {
        if (fail_create) throw AuthError(503, "DATABASE_UNAVAILABLE");
        if (rows.contains(session.sid)) return false;
        rows[session.sid] = {session.sid, session.user.id, session.client, session.jkt,
            session.issued_at, session.expires_at, std::nullopt};
        return true;
    }
    std::optional<StoredSession> load(const std::string& sid) override {
        if (fail_load) throw AuthError(503, "DATABASE_UNAVAILABLE");
        auto found = rows.find(sid);
        if (found == rows.end()) return std::nullopt;
        return found->second;
    }
    void revoke(const std::string& sid, Timestamp revoked_at) override {
        auto& row = rows.at(sid);
        if (!row.revoked_at) row.revoked_at = revoked_at;
    }
};
struct Publisher : RevocationPublisher {
    std::vector<Json::Value> events;
    bool fail = false;
    void publish(const Json::Value& event) override {
        if (fail) throw std::runtime_error("publisher unavailable");
        events.push_back(event);
    }
};
void check(bool value, const char* message) { if (!value) throw std::runtime_error(message); }
void expect(const drogon::HttpResponsePtr& response, int status, const std::string& code = "") {
    if (response->statusCode() != status)
        throw std::runtime_error("HTTP expected " + std::to_string(status) +
            ", got " + std::to_string(response->statusCode()));
    check(response->getHeader("cache-control") == "no-store", "no-store");
    if (!code.empty()) {
        auto json = strict_json(std::string(response->body()));
        check(json.size() == 1 && json["error"] == code, "redacted contract error");
        check(response->getHeader("www-authenticate").starts_with("DPoP"), "DPoP challenge");
    }
}
}
int main() {
    try {
        Timestamp now = 1800000000;
        Clock clock = [&] { return now; };
        auto rsa = test::private_key(true), ec = test::private_key();
        AccessTokens tokens(rsa, "test", "prometeo", clock);
        DpopVerifier dpop(clock, 60);
        Memory repository;
        SessionService sessions(repository, clock);
        Publisher publisher;
        AuthService service(tokens, dpop, repository, repository, sessions, clock,
            "https://localhost:8443", publisher);
        WorkerPool pool;
        bool healthy = true;
        HttpController controller(service, tokens, pool, [&] { return healthy; });
        auto request = drogon::HttpRequest::newHttpRequest();
        request->setMethod(drogon::Post);
        request->setPath("/api/v1/auth/login");
        request->addHeader("content-type", "application/json");
        request->setBody("{invalid");
        expect(controller.handle(request), 400, "INVALID_JSON");
        request->setBody(R"({"username":"admin","password":"admin","client":"web"})");
        expect(controller.handle(request), 422, "VALIDATION_ERROR");
        request->setBody(R"({"username":"admin","password":"admin","client":"admin"})");
        request->addHeader("content-type", "application/jsonp");
        expect(controller.handle(request), 400, "INVALID_JSON");
        request->addHeader("content-type", "Application/JSON; charset=utf-8");
        expect(controller.handle(request), 401, "INVALID_DPOP_PROOF");
        request->addHeader("dpop", test::proof(ec, test::proof_claims(now)));
        request->addHeader("forwarded", "host=attacker;proto=http");
        request->addHeader("x-forwarded-host", "attacker");
        auto response = controller.handle(request);
        expect(response, 200);
        auto login = strict_json(std::string(response->body()));
        check(login["token_type"] == "DPoP" && login["user"]["id"].isInt(), "login shape");
        check(repository.rows.size() == 1, "login persists active session");
        auto token = login["token"].asString();
        auto session = drogon::HttpRequest::newHttpRequest();
        session->setPath("/api/v1/auth/session");
        session->addHeader("authorization", "DPoP " + token);
        session->addHeader("x-prometeo-client", "admin");
        auto claims = test::proof_claims(now, "session", "GET", "https://localhost:8443/api/v1/auth/session");
        claims["ath"] = sha256url(token);
        session->addHeader("dpop", test::proof(ec, claims));
        auto restored = controller.handle(session);
        expect(restored, 200);
        check(strict_json(std::string(restored->body()))["expiresAt"] == login["expiresAt"], "fixed expiration");
        expect(controller.handle(session), 401, "DPOP_REPLAY");
        session->setMethod(drogon::Head);
        expect(controller.handle(session), 401, "INVALID_DPOP_PROOF");
        session->setPath("/api/v1/auth/logout");
        session->setMethod(drogon::Post);
        claims = test::proof_claims(now, "logout", "POST", "https://localhost:8443/api/v1/auth/logout");
        claims["ath"] = sha256url(token);
        session->addHeader("dpop", test::proof(ec, claims));
        auto logout = controller.handle(session);
        expect(logout, 204);
        check(logout->body().empty(), "logout body");
        check(repository.rows.begin()->second.revoked_at == now, "logout revokes only presented sid");
        check(publisher.events.size() == 1, "effective logout publishes one revocation event");
        const auto& revocation = publisher.events.front();
        check(revocation.size() == 4 && revocation["sid"].isString() &&
              revocation["sid"].asString().size() == 43, "revocation sid");
        check(revocation["userId"].asInt() == 1 && revocation["client"] == "admin" &&
              revocation["revokedAt"] == iso8601(now), "revocation envelope");
        auto second_logout = drogon::HttpRequest::newHttpRequest();
        second_logout->setMethod(drogon::Post);
        second_logout->setPath("/api/v1/auth/logout");
        second_logout->addHeader("authorization", "DPoP " + token);
        second_logout->addHeader("x-prometeo-client", "admin");
        claims = test::proof_claims(now, "second-logout", "POST",
            "https://localhost:8443/api/v1/auth/logout");
        claims["ath"] = sha256url(token);
        second_logout->addHeader("dpop", test::proof(ec, claims));
        expect(controller.handle(second_logout), 401, "INVALID_SESSION");
        check(publisher.events.size() == 1, "repeated logout publishes no revocation event");
        auto revoked = drogon::HttpRequest::newHttpRequest();
        revoked->setPath("/api/v1/auth/session");
        revoked->addHeader("authorization", "DPoP " + token);
        revoked->addHeader("x-prometeo-client", "admin");
        claims = test::proof_claims(now, "after-logout", "GET",
            "https://localhost:8443/api/v1/auth/session");
        claims["ath"] = sha256url(token);
        revoked->addHeader("dpop", test::proof(ec, claims));
        expect(controller.handle(revoked), 401, "INVALID_SESSION");
        auto second_login_request = drogon::HttpRequest::newHttpRequest();
        second_login_request->setMethod(drogon::Post);
        second_login_request->setPath("/api/v1/auth/login");
        second_login_request->addHeader("content-type", "application/json");
        second_login_request->setBody(
            R"({"username":"admin","password":"admin","client":"admin"})");
        second_login_request->addHeader("dpop",
            test::proof(ec, test::proof_claims(now, "second-login")));
        auto second_login = controller.handle(second_login_request);
        expect(second_login, 200);
        auto second_token = strict_json(std::string(second_login->body()))["token"].asString();
        publisher.fail = true;
        auto unavailable_logout = drogon::HttpRequest::newHttpRequest();
        unavailable_logout->setMethod(drogon::Post);
        unavailable_logout->setPath("/api/v1/auth/logout");
        unavailable_logout->addHeader("authorization", "DPoP " + second_token);
        unavailable_logout->addHeader("x-prometeo-client", "admin");
        claims = test::proof_claims(now, "unavailable-publication", "POST",
            "https://localhost:8443/api/v1/auth/logout");
        claims["ath"] = sha256url(second_token);
        unavailable_logout->addHeader("dpop", test::proof(ec, claims));
        expect(controller.handle(unavailable_logout), 204);
        publisher.fail = false;
        check(publisher.events.size() == 1, "failed publication adds no event");
        check(repository.rows.size() == 2 && repository.rows.begin()->second.revoked_at
              && std::next(repository.rows.begin())->second.revoked_at,
            "publication failure still revokes the presented session");
        repository.fail_load = true;
        claims = test::proof_claims(now, "database-load", "GET",
            "https://localhost:8443/api/v1/auth/session");
        claims["ath"] = sha256url(token);
        revoked->addHeader("dpop", test::proof(ec, claims));
        expect(controller.handle(revoked), 503, "DATABASE_UNAVAILABLE");
        repository.fail_load = false;
        repository.fail_create = true;
        auto failing_login = drogon::HttpRequest::newHttpRequest();
        failing_login->setMethod(drogon::Post);
        failing_login->setPath("/api/v1/auth/login");
        failing_login->addHeader("content-type", "application/json");
        failing_login->setBody(R"({"username":"admin","password":"admin","client":"admin"})");
        failing_login->addHeader("dpop", test::proof(ec, test::proof_claims(now, "database-create")));
        expect(controller.handle(failing_login), 503, "DATABASE_UNAVAILABLE");
        repository.fail_create = false;
#ifdef IDENTITY_DROGON_SOURCE
        // Real pinned Drogon request parser: don't lose duplicate security headers.
        auto raw = std::make_shared<drogon::HttpRequestImpl>(nullptr);
        raw->setMethod(drogon::Post);
        raw->setPath(std::string("/api/v1/auth/login"));
        raw->addHeader("content-type", "application/json");
        raw->setBody(R"({"username":"admin","password":"admin","client":"admin"})");
        auto raw_claims = test::proof_claims(now, "duplicate");
        std::string line = "DPoP: " + test::proof(ec, raw_claims);
        raw->addHeader(line.data(), line.data() + line.find(':'), line.data() + line.size());
        raw->addHeader(line.data(), line.data() + line.find(':'), line.data() + line.size());
        expect(controller.handle(raw), 401, "INVALID_DPOP_PROOF");
        raw->removeHeader("dpop");
        const std::string encoded_path = "/api/v1/auth/%6cogin";
        raw->setPath(std::string{});
        raw->setPath(encoded_path.data(), encoded_path.data() + encoded_path.size());
        check(raw->path() == "/api/v1/auth/login", "Drogon URL decoding");
        raw_claims = test::proof_claims(now, "encoded-login", "POST",
            "https://localhost:8443" + encoded_path);
        raw->addHeader("dpop", test::proof(ec, raw_claims));
        expect(controller.handle(raw), 200);
#endif
        request->setPath("/api/v1/auth/register");
        expect(controller.handle(request), 404);
        request->setMethod(drogon::Get);
        request->setPath("/health");
        expect(controller.handle(request), 200);
        healthy = false;
        expect(controller.handle(request), 503, "DATABASE_UNAVAILABLE");
        std::cout << "PASS HTTP login/session/logout/errors/health/no-register\n";
    } catch (const std::exception& e) { std::cerr << "FAIL " << e.what() << '\n'; return 1; }
}
