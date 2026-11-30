#pragma once
#include "publisher.h"
#include <memory>
#include <string>
namespace operation {
struct RabbitMqConfig {
    std::string url, user, password, tls_ca;
};
// Validation has no network side effects and never includes credentials.
void validate_rabbitmq_config(const RabbitMqConfig& config);
// Single publisher connection and single in-flight publication guarded by a
// mutex. A failed publication closes the channel without retrying that event;
// the next publication may open a new connection. No broker resources are
// declared from the service.
class AmqpEventPublisher final : public EventPublisher {
public:
    explicit AmqpEventPublisher(RabbitMqConfig config);
    ~AmqpEventPublisher() override;
    AmqpEventPublisher(const AmqpEventPublisher&) = delete;
    AmqpEventPublisher& operator=(const AmqpEventPublisher&) = delete;
    void publish(const Json::Value& event) override;
private:
    class Impl;
    std::unique_ptr<Impl> impl_;
};
}  // namespace operation
