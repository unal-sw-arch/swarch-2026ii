#include "event_consumer.h"
#include <openssl/rand.h>
#include <iostream>
#include <stdexcept>

namespace realtime {
namespace {
constexpr const char* kExchange = "prometeo.operation.events";
constexpr const char* kRouting = "prometeo.operation.hall.*";
constexpr timeval kPollTimeout{1, 0};

std::string hex_instance() {
    unsigned char bytes[8];
    if (RAND_bytes(bytes, sizeof(bytes)) != 1)
        throw std::runtime_error("CSPRNG unavailable");
    static constexpr char digits[] = "0123456789abcdef";
    std::string result;
    result.reserve(sizeof(bytes) * 2);
    for (auto byte : bytes) {
        result.push_back(digits[byte >> 4]);
        result.push_back(digits[byte & 0x0f]);
    }
    return result;
}
}

std::string operation_queue_name() {
    static const auto instance = hex_instance();
    return "prometeo.operation.realtime." + instance;
}

AmqpOperationEventSource::AmqpOperationEventSource(RabbitMqConfig config,
    std::string queue_name, std::function<void(OperationEvent)> handler)
    : config_(std::move(config)), queue_name_(std::move(queue_name)),
      handler_(std::move(handler)) {
    validate_rabbitmq_config(config_);
}

AmqpOperationEventSource::~AmqpOperationEventSource() {
    if (thread_.joinable()) {
        thread_.request_stop();
        thread_.join();
    }
}

void AmqpOperationEventSource::start() {
    if (thread_.joinable()) return;
    thread_ = std::jthread([this](std::stop_token stop) { run(stop); });
}

void AmqpOperationEventSource::run(std::stop_token stop) {
    try {
        AmqpTransport channel(config_);
        channel.open_channel(1);
        channel.set_qos(1, 1);
        channel.declare_exclusive_queue(1, queue_name_);
        channel.bind_queue(1, queue_name_, kExchange, kRouting);
        channel.consume(1, queue_name_);
        while (!stop.stop_requested()) {
            auto delivery = channel.consume_message(1, kPollTimeout);
            if (!delivery) continue;
            try {
                handler_(parse_operation_event(delivery->body));
            } catch (const std::exception&) {
            }
            channel.acknowledge(1, delivery->delivery_tag);
        }
    } catch (const std::exception&) {
        std::cerr << "Realtime operation event consumer stopped; no reconnect\n";
    }
}
}
