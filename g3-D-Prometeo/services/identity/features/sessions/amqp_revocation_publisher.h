#pragma once
#include "revocation_publisher.h"
#include "amqp_transport.h"
#include <memory>
namespace identity {
// One own connection/channel and one in-flight publication guarded by a mutex.
// TLS peer/hostname verified, positive publisher confirm, bounded timeout.
// A failed event is logged generically, never retried and never thrown.
class AmqpRevocationPublisher final : public RevocationPublisher {
public:
    explicit AmqpRevocationPublisher(RabbitMqConfig config);
    ~AmqpRevocationPublisher() override;
    AmqpRevocationPublisher(const AmqpRevocationPublisher&) = delete;
    AmqpRevocationPublisher& operator=(const AmqpRevocationPublisher&) = delete;
    void publish(const Json::Value& event) override;
private:
    class Impl;
    std::unique_ptr<Impl> impl_;
};
}
