#include "maintenance.h"
#include <utility>

namespace realtime {
RealtimeMaintenance::RealtimeMaintenance(SubscriptionHub& hub,
    PermissionClient& permissions, Clock clock, ReconnectWait wait)
    : hub_(hub), clock_(std::move(clock)), auditor_(hub, permissions),
      audit_(auditor_, clock_, SubscriptionAuditor::kIntervalSeconds),
      wait_(std::move(wait)) {
    if (!wait_) wait_ = wait_for_reconnect;
}

RealtimeMaintenance::~RealtimeMaintenance() {
    if (thread_.joinable()) {
        thread_.request_stop();
        thread_.join();
    }
}

void RealtimeMaintenance::start() {
    if (thread_.joinable()) return;
    thread_ = std::jthread([this](std::stop_token stop) { run(stop); });
}

void RealtimeMaintenance::tick() {
    const auto now = clock_();
    hub_.expire(now);
    audit_.tick(now);
}

void RealtimeMaintenance::run(std::stop_token stop) {
    while (!stop.stop_requested()) {
        tick();
        if (!wait_(stop, kTick)) return;
    }
}
}
