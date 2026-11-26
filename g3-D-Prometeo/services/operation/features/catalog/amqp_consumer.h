#pragma once
#include "projection.h"
#include "features/events/amqp_publisher.h"
#include <chrono>
#include <functional>
#include <memory>
#include <optional>
#include <string>
#include <sys/time.h>
#include <thread>
namespace operation {
struct CatalogDelivery {
    std::string body;
    std::uint64_t tag;
};

// One connection to the preprovisioned operation catalog queue. The owner
// reconnects with bounded backoff; the link never declares broker resources.
class CatalogLink {
public:
    virtual ~CatalogLink() = default;
    virtual std::optional<CatalogDelivery> poll(const timeval& timeout) = 0;
    virtual void acknowledge(std::uint64_t tag) = 0;
};
using CatalogLinkFactory = std::function<std::unique_ptr<CatalogLink>()>;
using CatalogReconnectWait =
    std::function<bool(std::stop_token, std::chrono::milliseconds)>;
bool catalog_wait_for_reconnect(std::stop_token stop, std::chrono::milliseconds delay);

// Background consumer owned by main. A broker or database failure only logs a
// generic message; HTTPS stays available and a later attempt may reconnect.
// No automatic outbox and no broker declarations: the queue is provisioned by
// infrastructure.
class CatalogConsumer {
public:
    CatalogConsumer(RabbitMqConfig config, CatalogProjection& projection);
    // Test seam: injectable link factory and wait, so reconnection is exercised
    // without a broker and without real sleeps.
    CatalogConsumer(CatalogLinkFactory factory, CatalogReconnectWait wait,
        CatalogProjection& projection);
    ~CatalogConsumer();
    CatalogConsumer(const CatalogConsumer&) = delete;
    CatalogConsumer& operator=(const CatalogConsumer&) = delete;
private:
    void run(std::stop_token stop);
    CatalogLinkFactory factory_;
    CatalogReconnectWait wait_;
    CatalogProjection& projection_;
    std::jthread thread_;
};
}  // namespace operation
