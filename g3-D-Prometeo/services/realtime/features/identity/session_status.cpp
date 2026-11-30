#include "session_status.h"

namespace realtime {
std::optional<IdentitySession> DisabledSessionStatusClient::lookup(const std::string&) {
    return std::nullopt;
}
}
