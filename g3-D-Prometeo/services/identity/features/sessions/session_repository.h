#pragma once
#include "features/auth/domain.h"
#include <optional>
namespace identity {
struct StoredSession {
    std::string sid;
    int user_id;
    Client client;
    std::string jkt;
    Timestamp issued_at;
    Timestamp expires_at;
    std::optional<Timestamp> revoked_at;
};
class SessionRepository {
public:
    virtual ~SessionRepository() = default;
    // Returns false when the sid already exists. Other failures throw 503.
    virtual bool create(const Session& session) = 0;
    virtual std::optional<StoredSession> load(const std::string& sid) = 0;
    // Keeps the first revocation timestamp for a sid; safe to call repeatedly.
    virtual void revoke(const std::string& sid, Timestamp revoked_at) = 0;
};
}
