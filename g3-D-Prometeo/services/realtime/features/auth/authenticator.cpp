#include "authenticator.h"

namespace realtime {
Authenticator::Authenticator(const Tokens& tokens, const DpopVerifier& dpop, ReplayGuard& replay,
    SessionStatusClient& sessions, std::string ws_origin, Clock clock)
    : tokens_(tokens), dpop_(dpop), replay_(replay), sessions_(sessions),
      ws_origin_(std::move(ws_origin)), clock_(std::move(clock)) {}

RealtimeSession Authenticator::authenticate(const std::string& authorization,
    const std::string& proof, const std::string& path) const {
    if (path != kWsPath) throw AuthError(401, "INVALID_SESSION");
    if (!authorization.starts_with("DPoP ") || authorization.size() <= 5)
        throw AuthError(401, "INVALID_SESSION");
    auto token = authorization.substr(5);
    if (token.find_first_of("\r\n") != std::string::npos ||
        token.find('\0') != std::string::npos)
        throw AuthError(401, "INVALID_SESSION");
    auto session = tokens_.verify(token);
    auto validated = dpop_.validate(proof, "GET", ws_origin_ + path, token, session.jkt);
    if (!replay_.consume(validated)) throw AuthError(401, "DPOP_REPLAY");

    std::optional<IdentitySession> active;
    try {
        active = sessions_.lookup(session.sid);
    } catch (const std::exception&) {
        active = std::nullopt;
    }
    if (!active) throw AuthError(401, "INVALID_SESSION");
    auto now = clock_();
    if (active->user_id != session.user_id || active->username != session.username ||
        active->client != text(session.client) || active->expires_at != session.expires_at ||
        active->expires_at <= now)
        throw AuthError(401, "INVALID_SESSION");
    return {session.user_id, session.username, session.full_name, session.role,
        session.client, session.sid, session.jkt, session.expires_at};
}
}
