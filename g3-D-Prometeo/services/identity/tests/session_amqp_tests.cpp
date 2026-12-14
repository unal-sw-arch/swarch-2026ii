#include "features/sessions/amqp_transport.h"
#include "config.h"
#include <iostream>
#include <map>
#include <vector>
using namespace identity;
namespace {
void check(bool value, const char* reason) {
    if (!value) throw std::runtime_error(reason);
}
const std::string sid(43, 'A');
struct Channel : SessionAmqpChannel {
    std::vector<std::string> calls;
    Json::Value response;
    std::string correlation, routing;
    bool fail = false;
    void publish_confirmed(const std::string& key, const std::string& id,
                           const Json::Value& body) override {
        calls.push_back("publish");
        routing = key; correlation = id; response = body;
        if (fail) throw std::runtime_error("publish timeout");
        calls.push_back("confirm");
    }
    void acknowledge(std::uint64_t tag) override {
        check(tag == 42, "delivery tag"); calls.push_back("ack");
    }
};
std::string request(const std::string& id = "rpc-1") {
    return "{\"sid\":\"" + sid + "\",\"correlation_id\":\"" + id + "\"}";
}
void adapter_contract() {
    int queries = 0;
    std::optional<SessionSnapshot> row = SessionSnapshot{
        {sid, 7, Client::operational, "secret-jkt", 100, 200, std::nullopt}, "waiter"};
    bool unavailable = false;
    SessionAmqpAdapter adapter([&](const std::string& value) {
        check(value == sid, "sid lookup"); ++queries;
        if (unavailable) throw AuthError(503, "DATABASE_UNAVAILABLE");
        return row;
    }, [] { return 150; });
    auto query = [&](const std::string& body, const std::string& id = "rpc-1") {
        Channel channel;
        adapter.process({body, id, 42}, channel);
        return channel;
    };
    auto active = query(request());
    check(active.response["status"] == "ACTIVE", "active");
    check(active.response["user_id"] == 7 && active.response["username"] == "waiter", "user");
    check(active.response["client"] == "operational" && active.response["expires_at"] == 200, "session");
    check(active.response["correlation_id"] == "rpc-1" && active.correlation == "rpc-1", "correlation");
    check(active.routing == "prometeo.p2b.session.rpc-1", "routing");
    check(active.calls == std::vector<std::string>{"publish", "confirm", "ack"}, "ack after confirm");
    check(!active.response.isMember("sid") && !active.response.isMember("jkt") &&
          !active.response.isMember("token"), "no secrets in response");
    row->session.client = Client::admin;
    check(query(request()).response["client"] == "admin", "admin client");
    row->session.client = Client::operational;
    row->username = "";
    check(query(request()).response["status"] == "UNAVAILABLE", "invalid backing user");
    row->username = "waiter";
    row->session.revoked_at = 140;
    check(query(request()).response["status"] == "INVALID_SESSION", "revoked");
    row->session.revoked_at.reset();
    row->session.expires_at = 150;
    check(query(request()).response["status"] == "INVALID_SESSION", "expiry boundary");
    row->session.expires_at = 200; row->session.issued_at = 151;
    check(query(request()).response["status"] == "INVALID_SESSION", "future");
    row.reset();
    check(query(request()).response["status"] == "INVALID_SESSION", "missing");
    unavailable = true;
    auto failed = query(request());
    check(failed.response["status"] == "UNAVAILABLE" && failed.response.size() == 2, "DB failure");
    int before = queries;
    for (const auto& body : std::vector<std::string>{
            "", "[]", "{", "{}", request() + "{}", "{\"sid\":1,\"correlation_id\":\"rpc-1\"}",
            "{\"sid\":\"bad\",\"correlation_id\":\"rpc-1\"}", request("other"),
            "{\"sid\":\"" + std::string(43, 'B') + "\",\"correlation_id\":\"rpc-1\"}",
            "{\"sid\":\"" + sid + "\",\"correlation_id\":1}",
            "{\"sid\":\"" + sid + "\",\"correlation_id\":\"rpc-1\",}",
            "{\"sid\":\"" + sid + "\",\"correlation_id\":\"rpc-1\",\"token\":\"secret\"}",
            "{\"sid\":\"" + sid + "\",\"correlation_id\":\"rpc-1\",\"correlation_id\":\"rpc-1\"}"}) {
        check(query(body).response["status"] == "INVALID_REQUEST", "bad request");
    }
    check(queries == before, "invalid request never queries storage");
    auto unroutable = query(request(), "bad.*");
    check(unroutable.calls == std::vector<std::string>{"ack"}, "poison correlation dropped");
    for (const auto& id : {std::string{}, std::string(256, 'a'), std::string("bad\nid")})
        check(query(request(), id).calls == std::vector<std::string>{"ack"}, "unroutable id");
    Channel timeout; timeout.fail = true;
    try { adapter.process({request(), "rpc-1", 42}, timeout); }
    catch (const std::runtime_error&) {}
    check(timeout.calls == std::vector<std::string>{"publish"}, "timeout leaves unacked, no retry");
}
void optional_configuration() {
    std::map<std::string, std::string> values{
        {"IDENTITY_DATABASE_URL", "host=postgres dbname=identity sslmode=verify-full sslrootcert=/ca"},
        {"IDENTITY_TLS_CERT_FILE", "/cert"}, {"IDENTITY_TLS_KEY_FILE", "/key"},
        {"JWT_PRIVATE_KEY_FILE", "/jwt"}, {"JWT_KEY_ID", "key"}, {"JWT_ISSUER", "issuer"},
        {"PUBLIC_API_ORIGIN", "https://localhost"}};
    auto env = [&](const std::string& name) { return values[name]; };
    check(!load_config(env).rabbitmq, "AMQP disabled without explicit config");
    values["IDENTITY_RABBITMQ_URL"] = "amqps://rabbitmq:5671/prometeo-p2b-lab";
    try { load_config(env); throw std::runtime_error("partial config accepted"); }
    catch (const std::invalid_argument&) {}
    values["IDENTITY_RABBITMQ_USER"] = "identity";
    values["IDENTITY_RABBITMQ_PASSWORD"] = "secret";
    values["IDENTITY_RABBITMQ_TLS_CA"] = "/ca";
    check(load_config(env).rabbitmq.has_value(), "complete explicit config");
    for (const auto& url : {"amqp://rabbitmq/vhost", "amqps://rabbitmq:0/vhost",
            "amqps://rabbitmq:65536/vhost", "amqps://rabbitmq/vhost?tls_verify=false",
            "amqps://wrong:secret@rabbitmq/vhost"}) {
        values["IDENTITY_RABBITMQ_URL"] = url;
        try { load_config(env); throw std::runtime_error("invalid AMQP config accepted"); }
        catch (const std::invalid_argument&) {}
    }
    values["IDENTITY_RABBITMQ_URL"] = "amqps://identity:secret@rabbitmq/vhost";
    check(load_config(env).rabbitmq.has_value(), "matching URL credentials");
    values["IDENTITY_RABBITMQ_PASSWORD"] = std::string("secret\0other", 12);
    try { load_config(env); throw std::runtime_error("NUL credential accepted"); }
    catch (const std::invalid_argument&) {}
}
}
int main() {
    try {
        adapter_contract(); optional_configuration();
        std::cout << "PASS session AMQP contract, failures, confirm/ack and config (no broker)\n";
    } catch (const std::exception& e) {
        std::cerr << "FAIL " << e.what() << '\n'; return 1;
    }
}
