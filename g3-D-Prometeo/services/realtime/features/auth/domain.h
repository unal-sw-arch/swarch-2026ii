#pragma once
#include <cstdint>
#include <functional>
#include <stdexcept>
#include <string>
#include <json/json.h>

namespace realtime {
using Timestamp = std::int64_t;
using Clock = std::function<Timestamp()>;

// Internal failure type. It never crosses the WSS boundary: every failed
// handshake closes with the generic 4401 code and no reason payload.
struct AuthError : std::runtime_error {
    AuthError(int status, const std::string& code)
        : std::runtime_error(code), status(status) {}
    int status;
};

enum class Client { admin, operational };
enum class Role { admin, waiter };

Client parse_client(const std::string& value);
Role parse_role(const std::string& value);
std::string text(Client value);
std::string text(Role value);
// Only the two approved pairs are accepted: admin/admin and operational/waiter.
void require_role_client(Role role, Client client);

struct AccessSession {
    int user_id = 0;
    std::string username;
    std::string full_name;
    Role role = Role::waiter;
    Client client = Client::operational;
    Timestamp issued_at = 0;
    Timestamp expires_at = 0;
    std::string jkt;
    std::string sid;
};

struct ValidatedProof {
    std::string jkt;
    std::string jti;
    // Absolute end of the cryptographic freshness window (iat + max age).
    Timestamp expires_at = 0;
};

struct RealtimeSession {
    int user_id = 0;
    std::string username;
    std::string full_name;
    Role role = Role::waiter;
    Client client = Client::operational;
    std::string sid;
    std::string jkt;
    Timestamp expires_at = 0;
};
}
