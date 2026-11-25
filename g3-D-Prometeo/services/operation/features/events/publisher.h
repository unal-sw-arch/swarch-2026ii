#pragma once
#include "domain.h"
namespace operation {
class EventPublisher {
public:
    virtual ~EventPublisher() = default;
    // Best effort after COMMIT. Implementations must not throw; callers also
    // isolate failures so an unavailable broker never changes the HTTP result.
    virtual void publish(const Json::Value& event) = 0;
};
class NullEventPublisher final : public EventPublisher {
public:
    void publish(const Json::Value&) override {}
};
}  // namespace operation
