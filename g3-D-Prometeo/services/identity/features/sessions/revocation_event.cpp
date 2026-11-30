#include "revocation_event.h"
#include "revocation_publisher.h"
namespace identity {
Json::Value session_revoked_event(const Session& session, Timestamp revoked_at) {
    Json::Value event(Json::objectValue);
    event["sid"] = session.sid;
    event["userId"] = session.user.id;
    event["client"] = text(session.client);
    event["revokedAt"] = iso8601(revoked_at);
    return event;
}
RevocationPublisher& null_revocation_publisher() {
    static NullRevocationPublisher instance;
    return instance;
}
}
