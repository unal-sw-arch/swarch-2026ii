#pragma once
#include <string>

namespace realtime {
// Exact `prometeo.identity.session.revoked` envelope. Only `sid` is used to
// close sockets; the remaining fields are validated but not trusted as state.
struct SessionRevocation {
    std::string sid;
    int user_id = 0;
    std::string client;
    std::string revoked_at;
};

// Throws std::invalid_argument for malformed content; callers discard the
// message and never let it affect new handshakes.
SessionRevocation parse_session_revocation(const std::string& body);
}
