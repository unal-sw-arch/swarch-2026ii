#include "permissions.h"

namespace realtime {
std::optional<HallPermission> DisabledPermissionClient::query(int, int) {
    return std::nullopt;
}

SubscriptionDecision decide_subscription(Role role,
    const std::optional<HallPermission>& permission) {
    if (!permission || permission->status == "UNAVAILABLE")
        return {false, 0, 0, "UNAVAILABLE"};
    if (role == Role::admin)
        return {true, permission->layout_version, permission->permissions_version, {}};
    if (permission->status == "AUTHORIZED" && permission->assigned && !permission->hidden)
        return {true, permission->layout_version, permission->permissions_version, {}};
    return {false, 0, 0, "HALL_FORBIDDEN"};
}
}
