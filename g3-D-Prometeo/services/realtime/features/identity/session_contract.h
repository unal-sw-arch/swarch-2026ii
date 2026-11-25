#pragma once
#include "session_status.h"
#include <string>

namespace realtime {
// P2b request body: exactly {"sid":"...","correlation_id":"..."}.
std::string make_session_query(const std::string& sid, const std::string& correlation_id);

struct SessionReply {
    std::string correlation_id;
    std::string status;
    std::optional<IdentitySession> session;
};

// Parses a P2b reply. Throws std::invalid_argument on malformed content,
// unknown statuses, mismatched correlation or unexpected fields.
SessionReply parse_session_reply(const std::string& body, const std::string& expected_correlation);

// 16 CSPRNG bytes encoded as unpadded base64url (22 characters).
std::string new_correlation_id();
}
