#pragma once
#include "features/amqp/transport.h"
#include "session_status.h"
#include <memory>
#include <mutex>
#include <string>

namespace realtime {
// P2b request/reply client. One connection is opened per handshake while a
// mutex serialises lookups; no automatic reconnect or retry is attempted.
class AmqpSessionStatusClient : public SessionStatusClient {
public:
    AmqpSessionStatusClient(RabbitMqConfig config, Clock clock);
    std::optional<IdentitySession> lookup(const std::string& sid) override;

private:
    RabbitMqConfig config_;
    Clock clock_;
    std::mutex mutex_;
};
}
