#pragma once
#include "domain.h"
#include <optional>
namespace operation {
// Read-only permissions lookup. nullopt means the hall does not exist; any
// persistence or validation failure throws and becomes UNAVAILABLE.
class PermissionRepository {
public:
    virtual ~PermissionRepository() = default;
    virtual std::optional<PermissionSnapshot> lookup(int user_id, int hall_id) = 0;
};
}  // namespace operation
