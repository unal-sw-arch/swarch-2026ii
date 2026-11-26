#include "audit.h"
#include <iostream>
#include <stdexcept>
#include <utility>
#include <vector>

namespace realtime {
SubscriptionAuditor::SubscriptionAuditor(SubscriptionHub& hub,
    PermissionClient& permissions)
    : hub_(hub), permissions_(permissions) {}

std::size_t SubscriptionAuditor::run_once() {
    const auto targets = hub_.audit_targets();
    std::size_t removed = 0;
    for (const auto& target : targets) {
        std::optional<HallPermission> permission;
        try {
            permission = permissions_.query(target.user_id, target.hall_id);
        } catch (const std::exception&) {
            permission.reset();
        }
        const auto decision = decide_subscription(target.role, permission);
        if (decision.allowed) {
            if (hub_.resume_subscription(target.connection_id, target.hall_id, target.generation))
                std::cerr << "Realtime subscription audit resumed hall "
                          << target.hall_id << '\n';
            continue;
        }
        if (decision.error == "HALL_FORBIDDEN") {
            if (hub_.forbid_subscription(target.connection_id, target.hall_id)) {
                ++removed;
                std::cerr << "Realtime subscription audit removed hall "
                          << target.hall_id << '\n';
            }
            continue;
        }
        if (hub_.suspend_subscription(target.connection_id, target.hall_id))
            std::cerr << "Realtime subscription audit suspended hall "
                      << target.hall_id << ": permission coherence unavailable\n";
    }
    return removed;
}

PeriodicAudit::PeriodicAudit(SubscriptionAuditor& auditor, Clock clock,
    Timestamp interval)
    : auditor_(auditor), interval_(interval),
      next_due_(clock() + interval) {
    if (interval <= 0) throw std::invalid_argument("invalid audit interval");
}

std::size_t PeriodicAudit::tick(Timestamp now) {
    if (now < next_due_) return 0;
    const auto removed = auditor_.run_once();
    // A slow audit does not cause a catch-up storm: the next run is measured
    // from the current tick.
    next_due_ = now + interval_;
    return removed;
}
}
