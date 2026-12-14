#include "session_service.h"
#include "features/auth/crypto.h"
#include <openssl/rand.h>
#include <stdexcept>
namespace identity {
bool session_is_active(const StoredSession& stored, const Session& presented, Timestamp now) {
    return stored.sid == presented.sid &&
        stored.user_id == presented.user.id &&
        stored.client == presented.client &&
        stored.jkt == presented.jkt &&
        stored.issued_at == presented.issued_at &&
        stored.expires_at == presented.expires_at &&
        stored.issued_at <= now &&
        !stored.revoked_at && now < stored.expires_at;
}
std::string SessionService::new_identifier() {
    unsigned char bytes[32];
    if (RAND_bytes(bytes, sizeof(bytes)) != 1) throw std::runtime_error("CSPRNG unavailable");
    return base64url({reinterpret_cast<const char*>(bytes), sizeof(bytes)});
}
bool SessionService::insert(const Session& session) {
    return repository_.create(session);
}
void SessionService::require_active(const Session& session) {
    auto stored = repository_.load(session.sid);
    if (!stored || !session_is_active(*stored, session, clock_()))
        throw AuthError(401, "INVALID_SESSION");
}
Timestamp SessionService::revoke(const Session& session) {
    auto now = clock_();
    repository_.revoke(session.sid, now);
    return now;
}
}
