#pragma once
#include "permissions.h"
#include "features/amqp/transport.h"
#include <mutex>

namespace realtime {
// P5b request/reply client. Each query opens its own TLS connection; a mutex
// serialises the shared reply queue. No reconnect or retry is attempted.
class AmqpPermissionClient final : public PermissionClient {
public:
    explicit AmqpPermissionClient(RabbitMqConfig config);
    std::optional<HallPermission> query(int user_id, int hall_id) override;

private:
    RabbitMqConfig config_;
    std::mutex mutex_;
};
}
