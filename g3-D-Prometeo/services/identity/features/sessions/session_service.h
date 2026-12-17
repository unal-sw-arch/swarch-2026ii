#pragma once
#include "session_repository.h"
namespace identity {
// Pure rule: the persisted row must match the pass and remain unrevoked and unexpired.
bool session_is_active(const StoredSession& stored, const Session& presented, Timestamp now);
class SessionService {
public:
    SessionService(SessionRepository& repository, Clock clock)
        : repository_(repository), clock_(std::move(clock)) {}
    // 32 CSPRNG bytes encoded as unpadded base64url (43 characters).
    static std::string new_identifier();
    // False reports an identifier collision; callers retry with a fresh sid.
    bool insert(const Session& session);
    // Throws 401 INVALID_SESSION when absent, revoked, expired or mismatched.
    void require_active(const Session& session);
    // Idempotent for one sid; callers check activity before revoking. Returns
    // the timestamp of this revocation attempt for the logout event.
    Timestamp revoke(const Session& session);
private:
    SessionRepository& repository_;
    Clock clock_;
};
}
