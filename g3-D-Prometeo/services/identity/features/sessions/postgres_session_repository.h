#pragma once
#include "session_repository.h"
namespace identity {
// Each operation opens its own libpq connection; no shared PGconn.
class PostgresSessionRepository : public SessionRepository {
public:
    explicit PostgresSessionRepository(std::string conninfo) : conninfo_(std::move(conninfo)) {}
    bool create(const Session& session) override;
    std::optional<StoredSession> load(const std::string& sid) override;
    void revoke(const std::string& sid, Timestamp revoked_at) override;
private:
    std::string conninfo_;
};
}
