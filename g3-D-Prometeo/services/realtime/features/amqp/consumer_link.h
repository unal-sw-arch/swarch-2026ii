#pragma once
#include "transport.h"
#include <cstdint>
#include <functional>
#include <memory>
#include <optional>
#include <string>
#include <sys/time.h>

namespace realtime {
// One consumer connection. The owner decides the topology: operation events
// declare their exclusive queue and binding; revocations only consume a
// preprovisioned queue. Any transport failure throws and the owner reconnects
// with bounded backoff.
class ConsumerLink {
public:
    virtual ~ConsumerLink() = default;
    virtual void declare_exclusive_queue(const std::string&) {}
    virtual void bind_queue(const std::string&, const std::string&,
        const std::string&) {}
    virtual void consume(const std::string& queue) = 0;
    virtual std::optional<AmqpDelivery> poll(const timeval& timeout) = 0;
    virtual void acknowledge(std::uint64_t delivery_tag) = 0;
};

using ConsumerLinkFactory = std::function<std::unique_ptr<ConsumerLink>()>;

// Real link: TLS connection with one open channel and prefetch 1. It performs
// no reconnect itself; the owning consumer owns that policy.
class AmqpConsumerLink final : public ConsumerLink {
public:
    explicit AmqpConsumerLink(const RabbitMqConfig& config);
    void declare_exclusive_queue(const std::string& queue) override;
    void bind_queue(const std::string& queue, const std::string& exchange,
        const std::string& routing) override;
    void consume(const std::string& queue) override;
    std::optional<AmqpDelivery> poll(const timeval& timeout) override;
    void acknowledge(std::uint64_t delivery_tag) override;

private:
    AmqpTransport transport_;
};
}
