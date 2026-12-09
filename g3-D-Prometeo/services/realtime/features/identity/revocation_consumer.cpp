#include "revocation_consumer.h"
#include "revocation_contract.h"
#include <chrono>
#include <iostream>
#include <stdexcept>
#include <utility>

namespace realtime {
namespace {
constexpr const char* kRevokedQueue = "prometeo.identity.session.revoked.q";
constexpr timeval kPollTimeout{1, 0};
constexpr auto kInitialBackoff = std::chrono::seconds(1);
constexpr auto kMaximumBackoff = std::chrono::seconds(30);
}

AmqpRevocationSource::AmqpRevocationSource(RabbitMqConfig config,
    std::function<void(std::string)> handler)
    : AmqpRevocationSource(
          [config] { return std::make_unique<AmqpConsumerLink>(config); },
          std::move(handler), wait_for_reconnect) {
    validate_rabbitmq_config(config);
}

AmqpRevocationSource::AmqpRevocationSource(ConsumerLinkFactory factory,
    std::function<void(std::string)> handler, ReconnectWait wait)
    : factory_(std::move(factory)), handler_(std::move(handler)),
      wait_(std::move(wait)) {}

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
    Backoff backoff(kInitialBackoff, kMaximumBackoff);
    while (!stop.stop_requested()) {
        try {
            auto link = factory_();
            if (!link) throw std::runtime_error("AMQP consumer link unavailable");
            // The queue is preprovisioned; realtime declares nothing on this vhost.
            link->consume(kRevokedQueue);
            backoff.reset();
            while (!stop.stop_requested()) {
                auto delivery = link->poll(kPollTimeout);
                if (!delivery) continue;
                try {
                    handler_(parse_session_revocation(delivery->body).sid);
                } catch (const std::exception&) {
                }
                link->acknowledge(delivery->delivery_tag);
            }
            return;
        } catch (const std::exception&) {
            std::cerr << "Realtime revocation consumer lost its connection\n";
        }
        if (stop.stop_requested()) return;
        const auto delay = backoff.next();
        std::cerr << "Realtime revocation consumer retries in "
                  << delay.count() << " ms\n";
        if (!wait_(stop, delay)) return;
    }
}
}
