#pragma once
#include "features/amqp/backoff.h"
#include "features/amqp/consumer_link.h"
#include "features/amqp/transport.h"
#include <functional>
#include <string>
#include <thread>

namespace realtime {
class RevocationSource {
public:
    virtual ~RevocationSource() = default;
    virtual void start() = 0;
};

// Consumes the preprovisioned P2b queue on its own thread with prefetch 1 and
// manual ack. It declares nothing. On connection loss it reconnects with bounded
// backoff, consumes again and never affects new handshakes. Revocations lost
// while disconnected are not replayed.
class AmqpRevocationSource final : public RevocationSource {
public:
    AmqpRevocationSource(RabbitMqConfig config,
        std::function<void(std::string)> handler);
    // Test seam: injectable connection factory and wait.
    AmqpRevocationSource(ConsumerLinkFactory factory,
        std::function<void(std::string)> handler,
        ReconnectWait wait = wait_for_reconnect);
    ~AmqpRevocationSource() override;
    void start() override;

private:
    void run(std::stop_token stop);

    ConsumerLinkFactory factory_;
    std::function<void(std::string)> handler_;
    ReconnectWait wait_;
    std::jthread thread_;
};
}
