#pragma once
#include <json/json.h>
namespace identity {
// Best effort after an effective logout. Implementations must not throw and
// never retry a failed event; realtime closure is not guaranteed on failure.
class RevocationPublisher {
public:
    virtual ~RevocationPublisher() = default;
    virtual void publish(const Json::Value& event) = 0;
};
class NullRevocationPublisher final : public RevocationPublisher {
public:
    void publish(const Json::Value&) override {}
};
// Stable disabled publisher for configurations without IDENTITY_RABBITMQ_*.
RevocationPublisher& null_revocation_publisher();
}
