#include "domain.h"
#include <ctime>
namespace identity {
Client parse_client(const std::string& value, bool login) {
    if (value == "admin") return Client::admin;
    if (value == "operational") return Client::operational;
    throw AuthError(login ? 422 : 401, login ? "VALIDATION_ERROR" : "INVALID_SESSION");
}
Role parse_role(const std::string& value) {
    if (value == "admin") return Role::admin;
    if (value == "waiter") return Role::waiter;
    throw AuthError(403, "CLIENT_NOT_ALLOWED");
}
std::string text(Client value) { return value == Client::admin ? "admin" : "operational"; }
std::string text(Role value) { return value == Role::admin ? "admin" : "waiter"; }
void require_role_client(Role role, Client client) {
    if ((role == Role::admin) != (client == Client::admin)) throw AuthError(403, "CLIENT_NOT_ALLOWED");
}
void require_admin(Role role) {
    if (role != Role::admin) throw AuthError(403, "ADMIN_REQUIRED");
}
std::string iso8601(Timestamp timestamp) {
    auto time = static_cast<std::time_t>(timestamp);
    std::tm utc{};
    if (!gmtime_r(&time, &utc)) throw std::runtime_error("invalid timestamp");
    char result[32];
    if (!std::strftime(result, sizeof(result), "%Y-%m-%dT%H:%M:%SZ", &utc))
        throw std::runtime_error("invalid UTC timestamp");
    return result;
}
}
