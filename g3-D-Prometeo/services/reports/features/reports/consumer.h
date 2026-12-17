#pragma once
#include "config.h"
#include "repository.h"
#include <chrono>
#include <functional>
#include <memory>
#include <optional>
#include <string>
#include <sys/time.h>
#include <thread>
namespace reports {
struct OperationDelivery {
    std::string body;
    std::uint64_t tag = 0;
};
// One connection to the preprovisioned report queue. The owner reconnects with
// bounded backoff; this link never declares broker resources.
class OperationLink {
public:
    virtual ~OperationLink() = default;
    virtual std::optional<OperationDelivery> poll(const timeval& timeout) = 0;
    virtual void acknowledge(std::uint64_t tag) = 0;
};
using OperationLinkFactory = std::function<std::unique_ptr<OperationLink>()>;
using ReconnectWait = std::function<bool(std::stop_token, std::chrono::milliseconds)>;
bool wait_for_reconnect(std::stop_token stop, std::chrono::milliseconds delay);

// Background consumer owned by main. A broker or database failure leaves the
// delivery unacknowledged and reconnects with 1..30 s backoff; HTTPS stays
// available. Malformed events and other kinds are acknowledged and discarded.
class ReportConsumer {
public:
    ReportConsumer(RabbitMqConfig config, ReportRepository& repository);
    // Test seam: injectable link factory and wait, without a broker or sleeps.
    ReportConsumer(OperationLinkFactory factory, ReconnectWait wait,
                   ReportRepository& repository);
    ~ReportConsumer();
    ReportConsumer(const ReportConsumer&) = delete;
    ReportConsumer& operator=(const ReportConsumer&) = delete;
private:
    void run(std::stop_token stop);
    OperationLinkFactory factory_;
    ReconnectWait wait_;
    ReportRepository& repository_;
    std::jthread thread_;
};
}
