#pragma once
#include "audit.h"
#include "features/amqp/backoff.h"
#include "hub.h"
#include <chrono>
#include <thread>

namespace realtime {
// Owns the periodic work that must not run on the WSS thread: closing sockets
// whose JWT reached `exp` and re-checking permissions every 30 s. `tick()` is
// public so tests advance an injected clock instead of sleeping.
class RealtimeMaintenance {
public:
    RealtimeMaintenance(SubscriptionHub& hub, PermissionClient& permissions,
        Clock clock, ReconnectWait wait = wait_for_reconnect);
    ~RealtimeMaintenance();
    RealtimeMaintenance(const RealtimeMaintenance&) = delete;
    RealtimeMaintenance& operator=(const RealtimeMaintenance&) = delete;

    void start();
    void tick();

private:
    void run(std::stop_token stop);

    static constexpr std::chrono::milliseconds kTick{1000};
    SubscriptionHub& hub_;
    Clock clock_;
    SubscriptionAuditor auditor_;
    PeriodicAudit audit_;
    ReconnectWait wait_;
    std::jthread thread_;
};
}
