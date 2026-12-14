#pragma once
#include <rabbitmq-c/amqp.h>
#include <cstdint>
#include <optional>
#include <string>
#include <sys/time.h>

namespace realtime {
struct RabbitMqConfig {
    std::string url, user, password, tls_ca;
};

// Validation has no network side effects and never includes credentials in
// errors. All four values are mandatory when AMQP is enabled.
void validate_rabbitmq_config(const RabbitMqConfig& config);

struct AmqpDelivery {
    std::string body;
    std::string correlation_id;
    std::uint64_t delivery_tag = 0;
};

// One TLS connection with one open channel. The owning feature decides the
// topology; this type only performs AMQP 0-9-1 primitives and fails closed.
class AmqpTransport {
public:
    explicit AmqpTransport(const RabbitMqConfig& config);
    ~AmqpTransport();
    AmqpTransport(const AmqpTransport&) = delete;
    AmqpTransport& operator=(const AmqpTransport&) = delete;

    void open_channel(std::uint16_t channel);
    void enable_confirms(std::uint16_t channel);
    void set_qos(std::uint16_t channel, std::uint16_t prefetch);
    void declare_exclusive_queue(std::uint16_t channel, const std::string& name);
    void bind_queue(std::uint16_t channel, const std::string& queue,
        const std::string& exchange, const std::string& routing);
    void consume(std::uint16_t channel, const std::string& queue);
    void acknowledge(std::uint16_t channel, std::uint64_t delivery_tag);
    void publish_confirmed(std::uint16_t channel, const std::string& exchange,
        const std::string& routing, const std::string& correlation,
        const std::string& body, std::uint64_t expected_tag);
    // Returns nullopt only when the timeout expires. Any transport error throws.
    std::optional<AmqpDelivery> consume_message(
        std::uint16_t channel, const timeval& timeout);

private:
    amqp_connection_state_t state_ = nullptr;
};
}
