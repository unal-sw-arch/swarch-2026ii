#pragma once
#include "events.h"
#include "features/amqp/transport.h"
#include <functional>
#include <string>
#include <thread>

namespace realtime {
// `prometeo.operation.realtime.<instance>`, ephemeral and exclusive per process.
std::string operation_queue_name();

class OperationEventSource {
public:
    virtual ~OperationEventSource() = default;
    virtual void start() = 0;
};

// Own thread, TLS, prefetch 1 and manual ack. Declares only its own queue; no
// exchange declaration, reconnect or retry. A failure ends this consumer
// without affecting WSS handshakes or permission queries.
class AmqpOperationEventSource final : public OperationEventSource {
public:
    AmqpOperationEventSource(RabbitMqConfig config, std::string queue_name,
        std::function<void(OperationEvent)> handler);
    ~AmqpOperationEventSource() override;
    void start() override;

private:
    void run(std::stop_token stop);

    RabbitMqConfig config_;
    std::string queue_name_;
    std::function<void(OperationEvent)> handler_;
    std::jthread thread_;
};
}
