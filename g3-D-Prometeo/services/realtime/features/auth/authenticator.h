#pragma once
#include "domain.h"
#include "dpop.h"
#include "replay_guard.h"
#include "tokens.h"
#include "features/identity/session_status.h"
#include <string>

namespace realtime {
// Fixed WSS path owned by this service. htu is built from the configured
// external origin plus this exact path; Host/Forwarded are never trusted.
inline constexpr const char* kWsPath = "/api/v1/realtime";

class Authenticator {
public:
    Authenticator(const Tokens& tokens, const DpopVerifier& dpop, ReplayGuard& replay,
        SessionStatusClient& sessions, std::string ws_origin, Clock clock);
    // Returns only after JWT, DPoP and identity ACTIVE checks pass. Throws
    // AuthError for every other outcome; callers close with 4401.
    RealtimeSession authenticate(const std::string& authorization,
        const std::string& proof, const std::string& path) const;
private:
    const Tokens& tokens_;
    const DpopVerifier& dpop_;
    ReplayGuard& replay_;
    SessionStatusClient& sessions_;
    std::string ws_origin_;
    Clock clock_;
};
}
