#include "permissions_amqp.h"
#include "contract.h"
#include "features/auth/crypto.h"
#include <chrono>

namespace realtime {
namespace {
constexpr const char* kRequestExchange = "prometeo.operation.permissions.request";
constexpr const char* kRequestRouting = "prometeo.operation.permissions.query";
constexpr const char* kReplyQueue = "prometeo.operation.permissions.reply.q";
}

AmqpPermissionClient::AmqpPermissionClient(RabbitMqConfig config)
    : config_(std::move(config)) {
    validate_rabbitmq_config(config_);
}

std::optional<HallPermission> AmqpPermissionClient::query(int user_id, int hall_id) {
    std::lock_guard lock(mutex_);
    try {
        auto correlation = new_correlation_id();
        auto body = make_permission_query(user_id, hall_id, correlation);
        AmqpTransport channel(config_);
        channel.open_channel(1);
        channel.enable_confirms(1);
        channel.set_qos(1, 1);
        channel.publish_confirmed(1, kRequestExchange, kRequestRouting, correlation,
            body, 1);
        // Consume the already provisioned shared reply queue after the request
        // confirm so a stale delivery cannot be mistaken for the confirm.
        channel.consume(1, kReplyQueue);

        auto deadline = std::chrono::steady_clock::now() + std::chrono::seconds(5);
        while (true) {
            auto remaining = std::chrono::duration_cast<std::chrono::milliseconds>(
                deadline - std::chrono::steady_clock::now()).count();
            if (remaining <= 0) break;
            timeval timeout{static_cast<long>(remaining / 1000),
                static_cast<long>((remaining % 1000) * 1000)};
            auto delivery = channel.consume_message(1, timeout);
            if (!delivery) break;
            channel.acknowledge(1, delivery->delivery_tag);
            if (delivery->correlation_id != correlation) continue;
            return parse_permission_reply(delivery->body, correlation, hall_id);
        }
    } catch (const std::exception&) {
    }
    return std::nullopt;
}
}
