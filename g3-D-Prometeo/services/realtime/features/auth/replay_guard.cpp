#include "replay_guard.h"
#include <stdexcept>

namespace realtime {
ReplayGuard::ReplayGuard(Clock clock, Timestamp margin, std::size_t capacity)
    : clock_(std::move(clock)), margin_(margin), capacity_(capacity) {
    if (margin_ < 0 || capacity_ == 0) throw std::invalid_argument("invalid replay guard");
}

bool ReplayGuard::consume(const ValidatedProof& proof) {
    auto now = clock_();
    auto key = proof.jkt + ":" + proof.jti;
    std::lock_guard lock(mutex_);
    for (auto entry = entries_.begin(); entry != entries_.end();) {
        if (entry->second.expires_at <= now) entry = entries_.erase(entry);
        else ++entry;
    }
    if (entries_.find(key) != entries_.end()) return false;
    if (entries_.size() >= capacity_) return false;
    entries_.emplace(std::move(key), Entry{proof.expires_at + margin_});
    return true;
}
}
