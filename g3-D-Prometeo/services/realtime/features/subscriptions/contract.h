#pragma once
#include "permissions.h"
#include <string>

namespace realtime {
// Exact P5b request body: {"correlation_id","userId","hallId"}.
std::string make_permission_query(int user_id, int hall_id,
    const std::string& correlation_id);

// Parses an exact reply. Throws std::invalid_argument on malformed content,
// unknown status, mismatched correlation/hall or unexpected fields.
HallPermission parse_permission_reply(const std::string& body,
    const std::string& expected_correlation, int expected_hall_id);
}
