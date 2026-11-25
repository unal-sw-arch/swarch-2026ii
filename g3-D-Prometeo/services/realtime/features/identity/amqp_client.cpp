#include "amqp_client.h"
#include "session_contract.h"
#include "features/auth/crypto.h"
#include <rabbitmq-c/amqp.h>
#include <rabbitmq-c/ssl_socket.h>
#include <algorithm>
#include <chrono>
#include <condition_variable>
#include <cstdint>
#include <stdexcept>
#include <sys/socket.h>
#include <thread>

namespace realtime {
namespace {
constexpr const char* kRequestExchange = "prometeo.p2b.session.request";
constexpr const char* kRequestRouting = "prometeo.p2b.session.query";
constexpr const char* kReplyQueue = "prometeo.p2b.session.reply.q";
constexpr timeval kOperationTimeout{5, 0};

[[noreturn]] void transport_failure() {
    throw std::runtime_error("session AMQP unavailable");
}

void require_status(int status) {
    if (status != AMQP_STATUS_OK) transport_failure();
}

void require_reply(amqp_rpc_reply_t reply) {
    if (reply.reply_type != AMQP_RESPONSE_NORMAL) transport_failure();
}

std::string bytes(amqp_bytes_t value) {
    if (value.len == 0) return {};
    return {static_cast<const char*>(value.bytes), value.len};
}

// rabbitmq-c calls otherwise allow unbounded socket waits. Interrupt the owned
// socket after five seconds; the failed channel is never reused.
class SocketDeadline {
public:
    explicit SocketDeadline(int fd)
        : timer_([this, fd](std::stop_token stop) {
            std::unique_lock lock(mutex_);
            if (!condition_.wait_for(lock, stop, std::chrono::seconds(5),
                    [] { return false; }))
                if (!stop.stop_requested()) ::shutdown(fd, SHUT_RDWR);
        }) {}
    ~SocketDeadline() {
        timer_.request_stop();
        condition_.notify_all();
    }
private:
    std::mutex mutex_;
    std::condition_variable_any condition_;
    std::jthread timer_;
};

struct Connection {
    amqp_connection_state_t state = amqp_new_connection();
    Connection() {
        if (!state) transport_failure();
    }
    ~Connection() {
        if (state) amqp_destroy_connection(state);
    }
    Connection(const Connection&) = delete;
    Connection& operator=(const Connection&) = delete;
};

class RabbitSessionChannel {
public:
    explicit RabbitSessionChannel(const RabbitMqConfig& config) {
        auto url = config.url;
        amqp_connection_info info{};
        if (amqp_parse_url(url.data(), &info) != AMQP_STATUS_OK) transport_failure();
        auto socket = amqp_ssl_socket_new(connection_.state);
        if (!socket) transport_failure();
        amqp_ssl_socket_set_verify_peer(socket, 1);
        amqp_ssl_socket_set_verify_hostname(socket, 1);
        require_status(amqp_ssl_socket_set_cacert(socket, config.tls_ca.c_str()));
        require_status(amqp_set_handshake_timeout(connection_.state, &kOperationTimeout));
        require_status(amqp_set_rpc_timeout(connection_.state, &kOperationTimeout));
        require_status(amqp_socket_open_noblock(socket, info.host, info.port,
            &kOperationTimeout));
        SocketDeadline deadline(amqp_get_sockfd(connection_.state));
        require_reply(amqp_login(connection_.state, info.vhost, 0, AMQP_DEFAULT_FRAME_SIZE,
            0, AMQP_SASL_METHOD_PLAIN, config.user.c_str(), config.password.c_str()));
        amqp_channel_open(connection_.state, 1);
        require_reply(amqp_get_rpc_reply(connection_.state));
        amqp_confirm_select(connection_.state, 1);
        require_reply(amqp_get_rpc_reply(connection_.state));
        amqp_basic_qos(connection_.state, 1, 0, 1, 0);
        require_reply(amqp_get_rpc_reply(connection_.state));
        // Consume the already provisioned shared reply queue. No resource is
        // declared by this service.
        amqp_basic_consume(connection_.state, 1, amqp_cstring_bytes(kReplyQueue),
            amqp_empty_bytes, 0, 0, 1, amqp_empty_table);
        require_reply(amqp_get_rpc_reply(connection_.state));
    }

    void publish_request(const std::string& correlation, const std::string& body) {
        SocketDeadline deadline(amqp_get_sockfd(connection_.state));
        amqp_basic_properties_t properties{};
        properties._flags = AMQP_BASIC_CONTENT_TYPE_FLAG | AMQP_BASIC_CORRELATION_ID_FLAG;
        properties.content_type = amqp_cstring_bytes("application/json");
        properties.correlation_id = amqp_cstring_bytes(correlation.c_str());
        require_status(amqp_basic_publish(connection_.state, 1,
            amqp_cstring_bytes(kRequestExchange), amqp_cstring_bytes(kRequestRouting), 1, 0,
            &properties, amqp_bytes_t{body.size(), const_cast<char*>(body.data())}));
        amqp_frame_t frame{};
        require_status(amqp_simple_wait_frame_noblock(connection_.state, &frame,
            &kOperationTimeout));
        if (frame.frame_type != AMQP_FRAME_METHOD || frame.channel != 1 ||
            frame.payload.method.id != AMQP_BASIC_ACK_METHOD) transport_failure();
        auto ack = static_cast<amqp_basic_ack_t*>(frame.payload.method.decoded);
        if (ack->delivery_tag != 1) transport_failure();
    }

    std::string consume_reply(const std::string& correlation) {
        auto deadline = std::chrono::steady_clock::now() + std::chrono::seconds(5);
        while (std::chrono::steady_clock::now() < deadline) {
            amqp_maybe_release_buffers(connection_.state);
            amqp_envelope_t envelope{};
            auto reply = amqp_consume_message(connection_.state, &envelope, &kOperationTimeout, 0);
            if (reply.reply_type == AMQP_RESPONSE_LIBRARY_EXCEPTION &&
                reply.library_error == AMQP_STATUS_TIMEOUT) continue;
            require_reply(reply);
            std::unique_ptr<amqp_envelope_t, decltype(&amqp_destroy_envelope)> owner(
                &envelope, amqp_destroy_envelope);
            const auto& properties = envelope.message.properties;
            auto received = (properties._flags & AMQP_BASIC_CORRELATION_ID_FLAG)
                ? bytes(properties.correlation_id) : std::string{};
            auto payload = bytes(envelope.message.body);
            require_status(amqp_basic_ack(connection_.state, 1, envelope.delivery_tag, 0));
            if (received == correlation) return payload;
        }
        transport_failure();
    }

private:
    Connection connection_;
};
}

void validate_rabbitmq_config(const RabbitMqConfig& config) {
    for (const auto* value : {&config.url, &config.user, &config.password, &config.tls_ca})
        if (value->empty() || value->find('\0') != std::string::npos ||
            value->find_first_of("\r\n") != std::string::npos)
            throw std::invalid_argument("invalid REALTIME_RABBITMQ configuration");
    auto url = config.url;
    amqp_connection_info info{};
    if (!url.starts_with("amqps://") || url.find_first_of("\r\n?#") != std::string::npos ||
        amqp_parse_url(url.data(), &info) != AMQP_STATUS_OK || !info.ssl ||
        !info.host || !*info.host || info.port < 1 || info.port > 65535)
        throw std::invalid_argument("invalid REALTIME_RABBITMQ configuration");
    if (config.url.find('@') != std::string::npos &&
        (config.user != (info.user ? info.user : "") ||
         config.password != (info.password ? info.password : "")))
        throw std::invalid_argument("conflicting REALTIME_RABBITMQ credentials");
}

AmqpSessionStatusClient::AmqpSessionStatusClient(RabbitMqConfig config, Clock clock)
    : config_(std::move(config)), clock_(std::move(clock)) {
    validate_rabbitmq_config(config_);
}

std::optional<IdentitySession> AmqpSessionStatusClient::lookup(const std::string& sid) {
    std::lock_guard lock(mutex_);
    try {
        auto correlation = new_correlation_id();
        auto body = make_session_query(sid, correlation);
        RabbitSessionChannel channel(config_);
        channel.publish_request(correlation, body);
        auto parsed = parse_session_reply(channel.consume_reply(correlation), correlation);
        if (parsed.status != "ACTIVE" || !parsed.session) return std::nullopt;
        if (parsed.session->expires_at <= clock_()) return std::nullopt;
        return parsed.session;
    } catch (const std::exception&) {
        return std::nullopt;
    }
}
}
