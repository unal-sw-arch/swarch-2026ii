#pragma once
#include "session_repository.h"
#include <memory>
#include <thread>
namespace identity {
struct RabbitMqConfig {
    std::string url, user, password, tls_ca;
};
// Validation has no network side effects and never includes credentials in errors.
void validate_rabbitmq_config(const RabbitMqConfig& config);
struct SessionSnapshot {
    StoredSession session;
    std::string username;
};
using SessionLookup = std::function<std::optional<SessionSnapshot>(const std::string&)>;
struct SessionAmqpDelivery {
    std::string body, correlation_id;
    std::uint64_t tag;
};
class SessionAmqpChannel {
public:
    virtual ~SessionAmqpChannel() = default;
    // Returns only after a positive publisher confirm; returns/nacks/timeouts throw.
    virtual void publish_confirmed(const std::string& routing, const std::string& correlation,
                                   const Json::Value& body) = 0;
    virtual void acknowledge(std::uint64_t tag) = 0;
};
// State inquiry only: ACTIVE is not JWT/DPoP/WSS proof of possession.
class SessionAmqpAdapter {
public:
    SessionAmqpAdapter(SessionLookup lookup, Clock clock)
        : lookup_(std::move(lookup)), clock_(std::move(clock)) {}
    void process(const SessionAmqpDelivery& delivery, SessionAmqpChannel& channel) const;
private:
    Json::Value response(const SessionAmqpDelivery& delivery) const;
    SessionLookup lookup_;
    Clock clock_;
};
// Owns one AMQP connection on its worker thread, no automatic reconnect/retry.
// A terminal transport error stops consumption, without affecting HTTPS.
class SessionAmqpTransport {
public:
    SessionAmqpTransport(RabbitMqConfig config, std::string database_url, Clock clock);
    ~SessionAmqpTransport();
    SessionAmqpTransport(const SessionAmqpTransport&) = delete;
    SessionAmqpTransport& operator=(const SessionAmqpTransport&) = delete;
private:
    std::jthread worker_;
};
}
