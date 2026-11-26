#include "revocation_consumer.h"
#include "revocation_contract.h"
#include <iostream>

namespace realtime {
namespace {
constexpr const char* kRevokedQueue = "prometeo.identity.session.revoked.q";
constexpr timeval kPollTimeout{1, 0};
}

AmqpRevocationSource::AmqpRevocationSource(RabbitMqConfig config,
    std::function<void(std::string)> handler)
    : config_(std::move(config)), handler_(std::move(handler)) {
    validate_rabbitmq_config(config_);
}

AmqpRevocationSource::~AmqpRevocationSource() {
    if (thread_.joinable()) {
        thread_.request_stop();
        thread_.join();
    }
}

void AmqpRevocationSource::start() {
    if (thread_.joinable()) return;
    thread_ = std::jthread([this](std::stop_token stop) { run(stop); });
}

void AmqpRevocationSource::run(std::stop_token stop) {
    try {
        AmqpTransport channel(config_);
        channel.open_channel(1);
        channel.set_qos(1, 1);
        // The queue is preprovisioned; realtime declares nothing on this vhost.
        channel.consume(1, kRevokedQueue);
        while (!stop.stop_requested()) {
            auto delivery = channel.consume_message(1, kPollTimeout);
            if (!delivery) continue;
            try {
                handler_(parse_session_revocation(delivery->body).sid);
            } catch (const std::exception&) {
            }
            channel.acknowledge(1, delivery->delivery_tag);
        }
    } catch (const std::exception&) {
        std::cerr << "Realtime revocation consumer stopped; no reconnect\n";
    }
}
}
