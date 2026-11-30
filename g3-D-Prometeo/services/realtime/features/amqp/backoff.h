#pragma once
#include <chrono>
#include <functional>
#include <stop_token>

namespace realtime {
// Bounded exponential backoff for consumer reconnections. `next()` returns the
// current delay and doubles it up to the maximum; `reset()` returns to the
// initial delay after a connection is established. No delay is ever zero.
class Backoff {
public:
    Backoff(std::chrono::milliseconds initial, std::chrono::milliseconds maximum);
    std::chrono::milliseconds next();
    void reset();
    std::chrono::milliseconds current() const { return current_; }

private:
    std::chrono::milliseconds initial_;
    std::chrono::milliseconds maximum_;
    std::chrono::milliseconds current_;
};

// Injectable wait used by consumer loops. Returns false when the stop token was
// requested so a shutdown does not wait for the whole delay.
using ReconnectWait =
    std::function<bool(std::stop_token, std::chrono::milliseconds)>;
bool wait_for_reconnect(std::stop_token stop, std::chrono::milliseconds delay);
}
