#pragma once
#include "domain.h"
namespace identity {
// Each worker operation owns its own libpq connection; no shared PGconn.
class PostgresRepository : public UserRepository, public ReplayRepository {
public:
    explicit PostgresRepository(std::string conninfo) : conninfo_(std::move(conninfo)) {}
    std::optional<StoredUser> find(const std::string& username) override;
    bool consume(const ValidatedProof& proof, Timestamp now) override;
    bool healthy() const;
private:
    std::string conninfo_;
};
// Parses libpq conninfo, never a substring security check.
void require_verified_database(const std::string& conninfo);
}
