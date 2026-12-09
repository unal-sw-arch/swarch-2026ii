#pragma once
#include <cstdint>
#include <functional>
#include <optional>
#include <stdexcept>
#include <string>
#include <json/json.h>

namespace identity {
using Timestamp = std::int64_t;
using Clock = std::function<Timestamp()>;
struct AuthError : std::runtime_error {
    int status;
    AuthError(int status, const std::string& code) : std::runtime_error(code), status(status) {}
};
enum class Client { admin, operational };
enum class Role { admin, waiter };
Client parse_client(const std::string& value, bool login = false);
Role parse_role(const std::string& value);
std::string text(Client client);
std::string text(Role role);
void require_role_client(Role role, Client client);
// Administrative routes: a waiter session is authenticated but not authorized.
void require_admin(Role role);
std::string normalize_username(std::string value);
std::string iso8601(Timestamp timestamp);
struct User {
    int id;
    std::string full_name;
    std::string username;
    Role role;
};
struct StoredUser {
    User user;
    std::string password_hash;
};
struct Session {
    User user;
    Client client;
    Timestamp issued_at;
    Timestamp expires_at;
    std::string jkt;
    std::string sid;
};
struct LoginResult {
    std::string token;
    Session session;
};
struct ValidatedProof {
    std::string jkt;
    std::string jti;
    Timestamp expires_at;
};
class ReplayRepository {
public:
    virtual ~ReplayRepository() = default;
    // Atomically purge expired entries then insert, returning false on conflict.
    virtual bool consume(const ValidatedProof& proof, Timestamp now) = 0;
};
class UserRepository {
public:
    virtual ~UserRepository() = default;
    virtual std::optional<StoredUser> find(const std::string& username) = 0;
};
}
