#include "backoff.h"
#include <algorithm>
#include <condition_variable>
#include <mutex>
#include <stdexcept>

namespace realtime {
Backoff::Backoff(std::chrono::milliseconds initial, std::chrono::milliseconds maximum)
    : initial_(initial), maximum_(maximum), current_(initial) {
    if (initial <= std::chrono::milliseconds::zero() || maximum < initial)
        throw std::invalid_argument("invalid reconnect backoff");
}

std::chrono::milliseconds Backoff::next() {
    const auto delay = current_;
    current_ = std::min(maximum_, current_ * 2);
    return delay;
}

void Backoff::reset() {
    current_ = initial_;
}

bool wait_for_reconnect(std::stop_token stop, std::chrono::milliseconds delay) {
    std::mutex mutex;
    std::condition_variable_any condition;
    std::unique_lock lock(mutex);
    // The stop_token overload requires a predicate; it always returns false.
    condition.wait_for(lock, stop, delay, [] { return false; });
    return !stop.stop_requested();
}
}
