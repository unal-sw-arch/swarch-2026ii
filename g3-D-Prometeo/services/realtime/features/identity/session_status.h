#pragma once
#include "features/auth/domain.h"
#include <optional>
#include <string>

namespace realtime {
struct IdentitySession {
    int user_id = 0;
    std::string username;
    std::string client;
    Timestamp expires_at = 0;
};

// Session-state inquiry only. ACTIVE does not replace JWT, DPoP or WSS proof.
class SessionStatusClient {
public:
    virtual ~SessionStatusClient() = default;
    // nullopt covers INVALID_SESSION, INVALID_REQUEST, UNAVAILABLE and any
    // transport failure. Callers must fail closed on nullopt.
    virtual std::optional<IdentitySession> lookup(const std::string& sid) = 0;
};

class DisabledSessionStatusClient : public SessionStatusClient {
public:
    std::optional<IdentitySession> lookup(const std::string& sid) override;
};
}
