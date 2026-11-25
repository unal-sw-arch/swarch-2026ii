#pragma once
#include "domain.h"
#include <mutex>
#include <string>
#include <unordered_map>

namespace realtime {
// Process-local anti-replay window for (jkt, jti). Entries live until the proof
// freshness window plus a small margin. The map is intentionally not persisted:
// it is lost on restart and is not shared across instances.
class ReplayGuard {
public:
    ReplayGuard(Clock clock, Timestamp margin, std::size_t capacity = 16384);
    // False means duplicate inside the window or capacity exhausted.
    bool consume(const ValidatedProof& proof);
private:
    struct Entry {
        Timestamp expires_at;
    };
    Clock clock_;
    Timestamp margin_;
    std::size_t capacity_;
    std::mutex mutex_;
    std::unordered_map<std::string, Entry> entries_;
};
}
