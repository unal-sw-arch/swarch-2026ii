#include "domain.h"

namespace realtime {
Client parse_client(const std::string& value) {
    if (value == "admin") return Client::admin;
    if (value == "operational") return Client::operational;
    throw AuthError(401, "INVALID_SESSION");
}

Role parse_role(const std::string& value) {
    if (value == "admin") return Role::admin;
    if (value == "waiter") return Role::waiter;
    throw AuthError(401, "INVALID_SESSION");
}

std::string text(Client value) {
    return value == Client::admin ? "admin" : "operational";
}

std::string text(Role value) {
    return value == Role::admin ? "admin" : "waiter";
}

void require_role_client(Role role, Client client) {
    if ((role == Role::admin) != (client == Client::admin))
        throw AuthError(403, "CLIENT_NOT_ALLOWED");
}
}
