#include "features/identity/session_contract.h"
#include "features/auth/crypto.h"
#include <algorithm>
#include <iostream>

using namespace realtime;

namespace {
void check(bool ok, const char* message) {
    if (!ok) throw std::runtime_error(message);
}
void reject(const std::string& body, const std::string& correlation) {
    try {
        (void)parse_session_reply(body, correlation);
    } catch (const std::invalid_argument&) {
        return;
    }
    throw std::runtime_error("malformed reply must be rejected");
}
}

int main() {
    try {
        const std::string sid(43, 'A');
        const std::string correlation = "rpc_1";
        auto query = strict_json(make_session_query(sid, correlation));
        check(query.isObject() && query.size() == 2 && query["sid"] == sid &&
              query["correlation_id"] == correlation, "request shape");

        auto active = parse_session_reply(
            R"({"correlation_id":"rpc_1","status":"ACTIVE","user_id":7,"username":"waiter","client":"operational","expires_at":200})",
            correlation);
        check(active.status == "ACTIVE" && active.session &&
              active.session->user_id == 7 && active.session->username == "waiter" &&
              active.session->client == "operational" && active.session->expires_at == 200,
              "active reply");

        auto invalid = parse_session_reply(
            R"({"correlation_id":"rpc_1","status":"INVALID_SESSION"})", correlation);
        check(invalid.status == "INVALID_SESSION" && !invalid.session, "invalid session reply");

        reject(R"({"correlation_id":"rpc_2","status":"INVALID_SESSION"})", correlation);
        reject(R"({"correlation_id":"rpc_1","status":"UNKNOWN"})", correlation);
        reject(R"({"correlation_id":"rpc_1","status":"ACTIVE","user_id":7,"username":"waiter","client":"operational"})", correlation);
        reject(R"({"correlation_id":"rpc_1","status":"ACTIVE","user_id":0,"username":"waiter","client":"operational","expires_at":200})", correlation);
        reject(R"({"correlation_id":"rpc_1","status":"ACTIVE","user_id":9223372036854775807,"username":"waiter","client":"operational","expires_at":200})", correlation);
        reject(R"({"correlation_id":"rpc_1","status":"ACTIVE","user_id":7,"username":"","client":"operational","expires_at":200})", correlation);
        reject(R"({"correlation_id":"rpc_1","status":"ACTIVE","user_id":7,"username":"waiter","client":"cloud","expires_at":200})", correlation);
        reject(R"({"correlation_id":"rpc_1","status":"ACTIVE","user_id":7,"username":"waiter","client":"operational","expires_at":-1})", correlation);
        reject(R"({"correlation_id":"rpc_1","status":"ACTIVE","user_id":7,"username":"waiter","client":"operational","expires_at":200,"extra":1})", correlation);
        reject(R"({"correlation_id":"rpc_1","status":"INVALID_SESSION","user_id":7})", correlation);
        reject(R"({"correlation_id":"rpc_1","status":"INVALID_SESSION"} trailing)", correlation);
        reject(R"({"correlation_id":"rpc_1","correlation_id":"rpc_1","status":"INVALID_SESSION"})", correlation);
        reject("", correlation);

        auto first = new_correlation_id();
        auto second = new_correlation_id();
        check(!first.empty() && first.size() <= 234 && first != second, "correlations differ");
        check(std::all_of(first.begin(), first.end(), [](unsigned char c) {
            return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') ||
                (c >= '0' && c <= '9') || c == '-' || c == '_';
        }), "correlation alphabet");

        std::cout << "identity contract passed\n";
    } catch (const std::exception& error) {
        std::cerr << error.what() << '\n';
        return 1;
    }
}
