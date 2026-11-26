#include "amqp_client.h"
#include "features/auth/crypto.h"
#include "session_contract.h"
#include <chrono>

namespace realtime {
namespace {
constexpr const char* kRequestExchange = "prometeo.p2b.session.request";
constexpr const char* kRequestRouting = "prometeo.p2b.session.query";
constexpr const char* kReplyQueue = "prometeo.p2b.session.reply.q";
}

AmqpSessionStatusClient::AmqpSessionStatusClient(RabbitMqConfig config, Clock clock)
    : config_(std::move(config)), clock_(std::move(clock)) {
    validate_rabbitmq_config(config_);
}

std::optional<IdentitySession> AmqpSessionStatusClient::lookup(const std::string& sid) {
    std::lock_guard lock(mutex_);
    try {
        auto correlation = new_correlation_id();
        auto body = make_session_query(sid, correlation);
        AmqpTransport channel(config_);
        channel.open_channel(1);
        channel.enable_confirms(1);
        channel.set_qos(1, 1);
        channel.publish_confirmed(1, kRequestExchange, kRequestRouting, correlation,
            body, 1);
        // Consume the already provisioned shared reply queue after the request
        // confirm so a stale delivery cannot be mistaken for the confirm. No
        // resource is declared by this service.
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
            auto parsed = parse_session_reply(delivery->body, correlation);
            if (parsed.status != "ACTIVE" || !parsed.session) return std::nullopt;
            if (parsed.session->expires_at <= clock_()) return std::nullopt;
            return parsed.session;
        }
    } catch (const std::exception&) {
    }
    return std::nullopt;
}
}
