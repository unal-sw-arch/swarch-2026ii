#include "features/permissions/amqp_consumer.h"
#include "features/permissions/domain.h"
#include <iostream>
#include <stdexcept>
#include <vector>
using namespace operation;
namespace {
void check(bool value, const char* reason) {
    if (!value) throw std::runtime_error(reason);
}
std::string request(int user = 7, int hall = 3, const std::string& id = "rpc-1") {
    return "{\"correlation_id\":\"" + id + "\",\"userId\":" + std::to_string(user) +
        ",\"hallId\":" + std::to_string(hall) + "}";
}
struct Channel : PermissionAmqpChannel {
    std::vector<std::string> calls;
    std::string routing, correlation;
    Json::Value response;
    bool fail = false;
    void publish_confirmed(const std::string& key, const std::string& id,
                           const Json::Value& body) override {
        calls.push_back("publish");
        routing = key;
        correlation = id;
        response = body;
        if (fail) throw std::runtime_error("publish timeout");
        calls.push_back("confirm");
    }
    void acknowledge(std::uint64_t tag) override {
        check(tag == 42, "delivery tag");
        calls.push_back("ack");
    }
};
void parsing() {
    auto parsed = parse_permission_request(request(7, 3), "rpc-1");
    check(parsed && parsed->correlation_id == "rpc-1" && parsed->user_id == 7 &&
          parsed->hall_id == 3, "valid request");
    for (const auto& body : std::vector<std::string>{
            "", "[]", "{", "{}", request(0, 3), request(7, 0), request(-1, 3),
            request(7, 3) + "{}", "{\"correlation_id\":\"rpc-1\",\"userId\":7}",
            "{\"correlation_id\":\"rpc-1\",\"userId\":7,\"hallId\":3,\"x\":1}",
            "{\"correlation_id\":\"rpc-1\",\"userId\":\"7\",\"hallId\":3}",
            "{\"correlation_id\":\"rpc-1\",\"userId\":true,\"hallId\":3}",
            "{\"correlation_id\":\"rpc-1\",\"userId\":7,\"hallId\":3.5}",
            "{\"correlation_id\":\"rpc-1\",\"userId\":7,\"hallId\":3,}",
            "{\"correlation_id\":\"rpc-1\",\"correlation_id\":\"rpc-1\",\"userId\":7,"
            "\"hallId\":3}"}) {
        check(!parse_permission_request(body, "rpc-1"), "invalid request rejected");
    }
    check(!parse_permission_request(request(7, 3), "other"), "property mismatch");
    check(!parse_permission_request(request(7, 3, "bad.*"), "bad.*"), "unroutable body");
    for (const auto& id : {std::string{}, std::string(201, 'a'), std::string("bad\nid"),
            std::string("bad/id"), std::string("bad.id")})
        check(!routable_correlation(id), "unroutable correlation");
    check(routable_correlation(std::string(200, 'A')), "200 chars allowed");
    check(permission_reply_routing("rpc-1") == "prometeo.operation.permissions.rpc-1",
          "reply routing");
}
void serialization() {
    auto json = permission_reply_json(
        snapshot_reply("rpc-1", 3, PermissionSnapshot{true, true, 9, 4}));
    check(json.size() == 7, "exact reply fields");
    check(json["correlation_id"].asString() == "rpc-1", "reply correlation");
    check(json["status"].asString() == "AUTHORIZED", "assigned authorized");
    check(json["hallId"].asInt() == 3, "reply hall");
    check(json["assigned"].asBool() && json["hidden"].asBool(), "assignment and hidden");
    check(json["layoutVersion"].asInt64() == 9 && json["permissionsVersion"].asInt64() == 4,
          "versions");
    auto denied = permission_reply_json(
        snapshot_reply("rpc-1", 3, PermissionSnapshot{false, false, 9, 4}));
    check(denied["status"].asString() == "DENIED", "unassigned denied");
    auto missing = permission_reply_json(missing_hall_reply("rpc-1", 3));
    check(missing["status"].asString() == "DENIED" && !missing["hidden"].asBool() &&
          missing["layoutVersion"].asInt64() == 0 &&
          missing["permissionsVersion"].asInt64() == 0, "missing hall denied");
    auto unavailable = permission_reply_json(unavailable_reply("rpc-1", 3));
    check(unavailable["status"].asString() == "UNAVAILABLE" &&
          !unavailable["assigned"].asBool() && !unavailable["hidden"].asBool() &&
          unavailable["layoutVersion"].asInt64() == 0 &&
          unavailable["permissionsVersion"].asInt64() == 0, "unavailable zeroed");
}
void adapter_decisions() {
    std::optional<PermissionSnapshot> row = PermissionSnapshot{true, false, 9, 4};
    bool unavailable = false;
    int queries = 0;
    PermissionAmqpAdapter adapter([&](int user, int hall) {
        check(user == 7 && hall == 3, "lookup key");
        ++queries;
        if (unavailable) throw AuthError(503, "DATABASE_UNAVAILABLE");
        return row;
    });
    auto query = [&](const std::string& body, const std::string& id = "rpc-1") {
        Channel channel;
        adapter.process({body, id, 42}, channel);
        return channel;
    };
    auto assigned = query(request());
    check(assigned.response["status"] == "AUTHORIZED", "assigned authorized");
    check(assigned.response["assigned"] == true && assigned.response["hidden"] == false,
          "assigned flags");
    check(assigned.response["layoutVersion"] == 9 &&
          assigned.response["permissionsVersion"] == 4, "assigned versions");
    check(assigned.routing == "prometeo.operation.permissions.rpc-1" &&
          assigned.correlation == "rpc-1", "routing and property");
    check(assigned.calls == std::vector<std::string>{"publish", "confirm", "ack"},
          "ack after confirm");
    row = PermissionSnapshot{false, false, 9, 4};
    auto denied = query(request());
    check(denied.response["status"] == "DENIED" && denied.response["assigned"] == false,
          "waiter without assignment denied");
    row = PermissionSnapshot{true, true, 10, 5};
    auto hidden = query(request());
    check(hidden.response["status"] == "AUTHORIZED" &&
          hidden.response["hidden"] == true, "hidden reported not denied");
    row = PermissionSnapshot{false, true, 10, 5};
    auto hidden_unassigned = query(request());
    check(hidden_unassigned.response["status"] == "DENIED" &&
          hidden_unassigned.response["hidden"] == true, "hidden unassigned");
    row.reset();
    auto missing = query(request());
    check(missing.response["status"] == "DENIED" &&
          missing.response["hidden"] == false &&
          missing.response["layoutVersion"] == 0, "missing hall denied");
    unavailable = true;
    auto failed = query(request());
    check(failed.response["status"] == "UNAVAILABLE" &&
          failed.response["layoutVersion"] == 0, "database failure unavailable");
    check(failed.response.size() == 7, "unavailable exact shape");
    unavailable = false;
    int before = queries;
    for (const auto& body : std::vector<std::string>{
            "", "[]", "{}", request(0, 3), request(7, 0),
            "{\"correlation_id\":\"other\",\"userId\":7,\"hallId\":3}",
            request(7, 3) + "{}", "{\"correlation_id\":\"rpc-1\",\"userId\":7,"
            "\"hallId\":3,\"x\":1}"}) {
        auto invalid = query(body);
        check(invalid.response["status"] == "UNAVAILABLE" &&
              invalid.response["layoutVersion"] == 0 &&
              invalid.response["correlation_id"] == "rpc-1", "invalid request unavailable");
    }
    check(queries == before, "invalid request never queries storage");
    for (const auto& id : {std::string{}, std::string(201, 'a'), std::string("bad.*"),
            std::string("bad\nid")}) {
        Channel channel;
        adapter.process({request(7, 3, "rpc-1"), id, 42}, channel);
        check(channel.calls == std::vector<std::string>{"ack"}, "poison correlation dropped");
    }
    Channel timeout;
    timeout.fail = true;
    bool threw = false;
    try { adapter.process({request(), "rpc-1", 42}, timeout); }
    catch (const std::runtime_error&) { threw = true; }
    check(threw && timeout.calls == std::vector<std::string>{"publish"},
          "publish failure leaves unacked, no retry");
}
}  // namespace
int main() {
    try {
        parsing();
        serialization();
        adapter_decisions();
        std::cout << "PASS permissions request/reply, decisions and fake consumer\n";
    } catch (const std::exception& error) {
        std::cerr << "FAIL " << error.what() << '\n';
        return 1;
    }
}
