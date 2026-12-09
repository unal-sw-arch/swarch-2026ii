#pragma once
#include "access_tokens.h"
#include "dpop.h"
#include "../sessions/revocation_publisher.h"
#include "../sessions/session_service.h"
namespace identity {
class AuthService {
public:
    AuthService(AccessTokens& tokens, DpopVerifier& dpop, UserRepository& users,
        ReplayRepository& replays, SessionService& sessions, Clock clock, std::string public_origin)
        : AuthService(tokens, dpop, users, replays, sessions, std::move(clock),
            std::move(public_origin), null_revocation_publisher()) {}
    AuthService(AccessTokens& tokens, DpopVerifier& dpop, UserRepository& users,
        ReplayRepository& replays, SessionService& sessions, Clock clock,
        std::string public_origin, RevocationPublisher& publisher)
        : tokens_(tokens), dpop_(dpop), users_(users), replays_(replays), sessions_(sessions),
          clock_(std::move(clock)), origin_(std::move(public_origin)), publisher_(publisher) {}
    LoginResult login(const std::string& username, const std::string& password,
        Client client, const std::string& proof,
        const std::string& external_path = "/api/v1/auth/login");
    Session authenticate(const std::string& authorization, const std::string& proof,
        const std::string& client, const std::string& method, const std::string& path);
    Session logout(const std::string& authorization, const std::string& proof,
        const std::string& client, const std::string& method, const std::string& path);
private:
    void consume(const ValidatedProof& proof);
    AccessTokens& tokens_;
    DpopVerifier& dpop_;
    UserRepository& users_;
    ReplayRepository& replays_;
    SessionService& sessions_;
    Clock clock_;
    std::string origin_;
    RevocationPublisher& publisher_;
};
}
