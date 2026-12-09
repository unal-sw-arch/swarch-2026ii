#pragma once
#include "repository.h"
#include <string>
namespace operation {
class PostgresPermissionRepository final : public PermissionRepository {
public:
    explicit PostgresPermissionRepository(std::string conninfo)
        : conninfo_(std::move(conninfo)) {}
    std::optional<PermissionSnapshot> lookup(int user_id, int hall_id) override;
private:
    std::string conninfo_;
};
}  // namespace operation
