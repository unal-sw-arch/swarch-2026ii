#pragma once
#include "hub.h"
#include "permissions.h"
#include <cstddef>
#include <optional>

namespace realtime {
// Re-checks every current subscription against operation. It runs on the
// maintenance thread, never on the WSS thread, and takes its snapshot before
// querying so permission latency does not hold the registry lock.
class SubscriptionAuditor {
public:
    static constexpr Timestamp kIntervalSeconds = 30;

    SubscriptionAuditor(SubscriptionHub& hub, PermissionClient& permissions);
    // Returns the number of subscriptions removed. A valid authorized reply
    // resumes a suspended subscription; a definitive HALL_FORBIDDEN removes it;
    // a nullopt/UNAVAILABLE reply keeps it but suspends event forwarding until
    // a later audit can confirm coherence. Admin follows the same suspension.
    std::size_t run_once();

private:
    SubscriptionHub& hub_;
    PermissionClient& permissions_;
};

// Runs `SubscriptionAuditor` at most once per interval. The clock is injected
// so scheduling is tested by advancing time instead of sleeping.
class PeriodicAudit {
public:
    PeriodicAudit(SubscriptionAuditor& auditor, Clock clock,
        Timestamp interval = SubscriptionAuditor::kIntervalSeconds);
    std::size_t tick(Timestamp now);

private:
    SubscriptionAuditor& auditor_;
    Timestamp interval_;
    Timestamp next_due_;
};
}
