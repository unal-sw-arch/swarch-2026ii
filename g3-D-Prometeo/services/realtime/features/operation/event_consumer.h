#pragma once
#include "events.h"
#include "features/amqp/backoff.h"
#include "features/amqp/consumer_link.h"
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

// Own thread, TLS, prefetch 1 and manual ack. Reconnects with bounded backoff,
// re-declaring its exclusive queue and binding before consuming again. A
// failure notifies the subscription gate; restoration audits permissions
// before polling new deliveries, without blocking WSS handshakes.
// Deliveries lost while disconnected are not recovered.
class AmqpOperationEventSource final : public OperationEventSource {
public:
    AmqpOperationEventSource(RabbitMqConfig config, std::string queue_name,
        std::function<void(OperationEvent)> handler,
        std::function<void(bool)> connection_changed = {});
    // Test seam: injectable connection factory and wait, so reconnection is
    // exercised without a broker and without real sleeps.
    AmqpOperationEventSource(ConsumerLinkFactory factory, std::string queue_name,
        std::function<void(OperationEvent)> handler,
        ReconnectWait wait = wait_for_reconnect,
        std::function<void(bool)> connection_changed = {});
    ~AmqpOperationEventSource() override;
    void start() override;

private:
    void run(std::stop_token stop);

    ConsumerLinkFactory factory_;
    std::string queue_name_;
    std::function<void(OperationEvent)> handler_;
    ReconnectWait wait_;
    std::function<void(bool)> connection_changed_;
    std::jthread thread_;
};
}
