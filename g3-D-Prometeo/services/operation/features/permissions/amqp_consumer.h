#pragma once
#include "domain.h"
#include "features/events/amqp_publisher.h"
#include <functional>
#include <optional>
#include <thread>
namespace operation {
struct PermissionAmqpDelivery {
    std::string body, correlation_id;
    std::uint64_t tag;
};
class PermissionAmqpChannel {
public:
    virtual ~PermissionAmqpChannel() = default;
    // Returns only after a positive publisher confirm; returns/nacks/timeouts throw.
    virtual void publish_confirmed(const std::string& routing,
                                   const std::string& correlation,
                                   const Json::Value& body) = 0;
    virtual void acknowledge(std::uint64_t tag) = 0;
};
using PermissionLookup =
    std::function<std::optional<PermissionSnapshot>(int user_id, int hall_id)>;
// Pure request/reply adapter. AUTHORIZED means employee_halls contains the
// assignment; it does not assert an admin role, which operation cannot know.
class PermissionAmqpAdapter {
public:
    explicit PermissionAmqpAdapter(PermissionLookup lookup) : lookup_(std::move(lookup)) {}
    void process(const PermissionAmqpDelivery& delivery, PermissionAmqpChannel& channel) const;
private:
    PermissionReply response(const PermissionAmqpDelivery& delivery) const;
    PermissionLookup lookup_;
};
// Owns one AMQP connection on its worker thread, no automatic reconnect/retry.
// A terminal transport error stops consumption, without affecting HTTPS.
class PermissionAmqpTransport {
public:
    PermissionAmqpTransport(RabbitMqConfig config, std::string database_url);
    ~PermissionAmqpTransport();
    PermissionAmqpTransport(const PermissionAmqpTransport&) = delete;
    PermissionAmqpTransport& operator=(const PermissionAmqpTransport&) = delete;
private:
    std::jthread worker_;
};
}  // namespace operation
