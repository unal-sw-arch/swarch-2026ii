#pragma once
#include "features/auth/domain.h"
#include <json/json.h>
namespace identity {
// Exact revocation envelope: sid, integer userId, client and UTC revokedAt.
// It never includes a JWT, DPoP proof, key thumbprint or token.
Json::Value session_revoked_event(const Session& session, Timestamp revoked_at);
}
