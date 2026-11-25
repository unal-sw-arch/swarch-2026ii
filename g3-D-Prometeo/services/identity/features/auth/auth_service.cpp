#include "auth_service.h"
#include "password.h"
namespace identity {
namespace {
constexpr int kSessionAttempts = 3;
}
LoginResult AuthService::login(const std::string& username, const std::string& password,
    Client client, const std::string& proof, const std::string& external_path) {
    auto path = external_path.substr(0, external_path.find_first_of("?#"));
    auto validated = dpop_.validate(proof, "POST", origin_ + path);
    auto stored = users_.find(normalize_username(username));
    // Same expensive KDF for missing users to reduce account enumeration timing.
    static const std::string dummy =
        "scrypt$131072$8$1$MDEyMzQ1Njc4OWFiY2RlZg==$"
        "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA==";
    auto valid = verify_password(password, stored ? stored->password_hash : dummy);
    if (!stored || !valid) throw AuthError(401, "INVALID_CREDENTIALS");
    require_role_client(stored->user.role, client);
    consume(validated);
    // A sid collision must never reuse another pass's row: reissue a bounded number of times.
    for (int attempt = 0; attempt < kSessionAttempts; ++attempt) {
        auto sid = SessionService::new_identifier();
        auto token = tokens_.issue(stored->user, client, validated.jkt, sid);
        auto session = tokens_.verify(token, client);
        if (sessions_.insert(session)) return {std::move(token), std::move(session)};
    }
    throw AuthError(500, "INTERNAL_ERROR");
}
Session AuthService::authenticate(const std::string& authorization, const std::string& proof,
    const std::string& client, const std::string& method, const std::string& path) {
    if (!authorization.starts_with("DPoP ") || authorization.size() <= 5)
        throw AuthError(401, "INVALID_SESSION");
    auto token = authorization.substr(5);
    auto session = tokens_.verify(token, parse_client(client));
    sessions_.require_active(session);
    auto external_path = path.substr(0, path.find_first_of("?#"));
    auto validated = dpop_.validate(proof, method, origin_ + external_path, token, session.jkt);
    consume(validated);
    return session;
}
Session AuthService::logout(const std::string& authorization, const std::string& proof,
    const std::string& client, const std::string& method, const std::string& path) {
    auto session = authenticate(authorization, proof, client, method, path);
    sessions_.revoke(session);
    return session;
}
void AuthService::consume(const ValidatedProof& proof) {
    auto now = clock_();
    if (proof.expires_at <= now) throw AuthError(401, "INVALID_DPOP_PROOF");
    if (!replays_.consume(proof, now)) throw AuthError(401, "DPOP_REPLAY");
}
}
