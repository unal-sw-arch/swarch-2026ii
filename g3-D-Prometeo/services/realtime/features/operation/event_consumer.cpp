#include "event_consumer.h"
#include <openssl/rand.h>
#include <chrono>
#include <iostream>
#include <stdexcept>
#include <utility>

namespace realtime {
namespace {
constexpr const char* kExchange = "prometeo.operation.events";
constexpr const char* kRouting = "prometeo.operation.hall.*";
constexpr timeval kPollTimeout{1, 0};
constexpr auto kInitialBackoff = std::chrono::seconds(1);
constexpr auto kMaximumBackoff = std::chrono::seconds(30);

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
    std::string queue_name, std::function<void(OperationEvent)> handler,
    std::function<void(bool)> connection_changed)
    : AmqpOperationEventSource(
          [config] { return std::make_unique<AmqpConsumerLink>(config); },
          std::move(queue_name), std::move(handler), wait_for_reconnect,
          std::move(connection_changed)) {
    validate_rabbitmq_config(config);
}

AmqpOperationEventSource::AmqpOperationEventSource(ConsumerLinkFactory factory,
    std::string queue_name, std::function<void(OperationEvent)> handler,
    ReconnectWait wait, std::function<void(bool)> connection_changed)
    : factory_(std::move(factory)), queue_name_(std::move(queue_name)),
      handler_(std::move(handler)), wait_(std::move(wait)),
      connection_changed_(std::move(connection_changed)) {}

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
    Backoff backoff(kInitialBackoff, kMaximumBackoff);
    if (connection_changed_) connection_changed_(false);
    while (!stop.stop_requested()) {
        try {
            auto link = factory_();
            if (!link) throw std::runtime_error("AMQP consumer link unavailable");
            link->declare_exclusive_queue(queue_name_);
            link->bind_queue(queue_name_, kExchange, kRouting);
            link->consume(queue_name_);
            // The callback audits permissions before the first new delivery.
            if (connection_changed_) connection_changed_(true);
            backoff.reset();
            while (!stop.stop_requested()) {
                auto delivery = link->poll(kPollTimeout);
                if (!delivery) continue;
                try {
                    handler_(parse_operation_event(delivery->body));
                } catch (const std::exception&) {
                }
                link->acknowledge(delivery->delivery_tag);
            }
            return;
        } catch (const std::exception&) {
            if (connection_changed_) connection_changed_(false);
            std::cerr << "Realtime operation event consumer lost its connection\n";
        }
        if (stop.stop_requested()) return;
        const auto delay = backoff.next();
        std::cerr << "Realtime operation event consumer retries in "
                  << delay.count() << " ms\n";
        if (!wait_(stop, delay)) return;
    }
}
}
