#include "consumer_link.h"

namespace realtime {
AmqpConsumerLink::AmqpConsumerLink(const RabbitMqConfig& config)
    : transport_(config) {
    transport_.open_channel(1);
    transport_.set_qos(1, 1);
}

void AmqpConsumerLink::declare_exclusive_queue(const std::string& queue) {
    transport_.declare_exclusive_queue(1, queue);
}

void AmqpConsumerLink::bind_queue(const std::string& queue,
    const std::string& exchange, const std::string& routing) {
    transport_.bind_queue(1, queue, exchange, routing);
}

void AmqpConsumerLink::consume(const std::string& queue) {
    transport_.consume(1, queue);
}

std::optional<AmqpDelivery> AmqpConsumerLink::poll(const timeval& timeout) {
    return transport_.consume_message(1, timeout);
}

void AmqpConsumerLink::acknowledge(std::uint64_t delivery_tag) {
    transport_.acknowledge(1, delivery_tag);
}
}
