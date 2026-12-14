#pragma once
#include "features/auth/domain.h"
#include <optional>
#include <string>

namespace realtime {
// Reply of `prometeo.operation.permissions.*`; operation never knows roles.
struct HallPermission {
    std::string correlation_id;
    std::string status;
    int hall_id = 0;
    bool assigned = false;
    bool hidden = false;
    int layout_version = 0;
    int permissions_version = 0;
};

class PermissionClient {
public:
    virtual ~PermissionClient() = default;
    // nullopt covers UNAVAILABLE and any transport failure; callers fail closed.
    virtual std::optional<HallPermission> query(int user_id, int hall_id) = 0;
};

class DisabledPermissionClient final : public PermissionClient {
public:
    std::optional<HallPermission> query(int user_id, int hall_id) override;
};

struct SubscriptionDecision {
    bool allowed = false;
    int layout_version = 0;
    int permissions_version = 0;
    std::string error;
};

// Admin is always authorized but still needs a reply to learn the versions.
// A waiter requires AUTHORIZED, assigned and not hidden. Unavailable queries,
// missing replies and unknown statuses never authorize.
SubscriptionDecision decide_subscription(Role role,
    const std::optional<HallPermission>& permission);
}
