#pragma once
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
// manual ack. It declares nothing, never reconnects and does not affect new
// handshakes when it fails.
class AmqpRevocationSource final : public RevocationSource {
public:
    AmqpRevocationSource(RabbitMqConfig config,
        std::function<void(std::string)> handler);
    ~AmqpRevocationSource() override;
    void start() override;

private:
    void run(std::stop_token stop);

    RabbitMqConfig config_;
    std::function<void(std::string)> handler_;
    std::jthread thread_;
};
}
