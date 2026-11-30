#include "transport.h"
#include <rabbitmq-c/ssl_socket.h>
#include <chrono>
#include <condition_variable>
#include <memory>
#include <mutex>
#include <stdexcept>
#include <sys/socket.h>
#include <thread>

namespace realtime {
namespace {
constexpr timeval kOperationTimeout{5, 0};

[[noreturn]] void transport_failure() {
    throw std::runtime_error("AMQP transport unavailable");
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
    SocketDeadline(const SocketDeadline&) = delete;
    SocketDeadline& operator=(const SocketDeadline&) = delete;

private:
    std::mutex mutex_;
    std::condition_variable_any condition_;
    std::jthread timer_;
};
}

void validate_rabbitmq_config(const RabbitMqConfig& config) {
    for (const auto* value : {&config.url, &config.user, &config.password, &config.tls_ca})
        if (value->empty() || value->find('\0') != std::string::npos ||
            value->find_first_of("\r\n") != std::string::npos)
            throw std::invalid_argument("invalid RabbitMQ configuration");
    auto url = config.url;
    amqp_connection_info info{};
    if (!url.starts_with("amqps://") || url.find_first_of("\r\n?#") != std::string::npos ||
        amqp_parse_url(url.data(), &info) != AMQP_STATUS_OK || !info.ssl ||
        !info.host || !*info.host || info.port < 1 || info.port > 65535)
        throw std::invalid_argument("invalid RabbitMQ configuration");
    if (config.url.find('@') != std::string::npos &&
        (config.user != (info.user ? info.user : "") ||
         config.password != (info.password ? info.password : "")))
        throw std::invalid_argument("conflicting RabbitMQ credentials");
}

AmqpTransport::AmqpTransport(const RabbitMqConfig& config) {
    validate_rabbitmq_config(config);
    try {
        auto url = config.url;
        amqp_connection_info info{};
        if (amqp_parse_url(url.data(), &info) != AMQP_STATUS_OK) transport_failure();
        state_ = amqp_new_connection();
        if (!state_) transport_failure();
        auto socket = amqp_ssl_socket_new(state_);
        if (!socket) transport_failure();
        amqp_ssl_socket_set_verify_peer(socket, 1);
        amqp_ssl_socket_set_verify_hostname(socket, 1);
        require_status(amqp_ssl_socket_set_cacert(socket, config.tls_ca.c_str()));
        require_status(amqp_set_handshake_timeout(state_, &kOperationTimeout));
        require_status(amqp_set_rpc_timeout(state_, &kOperationTimeout));
        require_status(amqp_socket_open_noblock(socket, info.host, info.port,
            &kOperationTimeout));
        SocketDeadline deadline(amqp_get_sockfd(state_));
        require_reply(amqp_login(state_, info.vhost, 0, AMQP_DEFAULT_FRAME_SIZE, 0,
            AMQP_SASL_METHOD_PLAIN, config.user.c_str(), config.password.c_str()));
    } catch (...) {
        if (state_) {
            amqp_destroy_connection(state_);
            state_ = nullptr;
        }
        throw;
    }
}

AmqpTransport::~AmqpTransport() {
    if (state_) amqp_destroy_connection(state_);
}

void AmqpTransport::open_channel(std::uint16_t channel) {
    SocketDeadline deadline(amqp_get_sockfd(state_));
    amqp_channel_open(state_, channel);
    require_reply(amqp_get_rpc_reply(state_));
}

void AmqpTransport::enable_confirms(std::uint16_t channel) {
    SocketDeadline deadline(amqp_get_sockfd(state_));
    amqp_confirm_select(state_, channel);
    require_reply(amqp_get_rpc_reply(state_));
}

void AmqpTransport::set_qos(std::uint16_t channel, std::uint16_t prefetch) {
    SocketDeadline deadline(amqp_get_sockfd(state_));
    amqp_basic_qos(state_, channel, 0, prefetch, 0);
    require_reply(amqp_get_rpc_reply(state_));
}

void AmqpTransport::declare_exclusive_queue(std::uint16_t channel,
    const std::string& name) {
    SocketDeadline deadline(amqp_get_sockfd(state_));
    amqp_queue_declare(state_, channel, amqp_cstring_bytes(name.c_str()), 0, 0, 1, 1,
        amqp_empty_table);
    require_reply(amqp_get_rpc_reply(state_));
}

void AmqpTransport::bind_queue(std::uint16_t channel, const std::string& queue,
    const std::string& exchange, const std::string& routing) {
    SocketDeadline deadline(amqp_get_sockfd(state_));
    amqp_queue_bind(state_, channel, amqp_cstring_bytes(queue.c_str()),
        amqp_cstring_bytes(exchange.c_str()), amqp_cstring_bytes(routing.c_str()),
        amqp_empty_table);
    require_reply(amqp_get_rpc_reply(state_));
}

void AmqpTransport::consume(std::uint16_t channel, const std::string& queue) {
    SocketDeadline deadline(amqp_get_sockfd(state_));
    amqp_basic_consume(state_, channel, amqp_cstring_bytes(queue.c_str()),
        amqp_empty_bytes, 0, 0, 0, amqp_empty_table);
    require_reply(amqp_get_rpc_reply(state_));
}

void AmqpTransport::acknowledge(std::uint16_t channel, std::uint64_t delivery_tag) {
    SocketDeadline deadline(amqp_get_sockfd(state_));
    require_status(amqp_basic_ack(state_, channel, delivery_tag, 0));
}

void AmqpTransport::publish_confirmed(std::uint16_t channel,
    const std::string& exchange, const std::string& routing,
    const std::string& correlation, const std::string& body,
    std::uint64_t expected_tag) {
    SocketDeadline deadline(amqp_get_sockfd(state_));
    amqp_basic_properties_t properties{};
    properties._flags = AMQP_BASIC_CONTENT_TYPE_FLAG | AMQP_BASIC_CORRELATION_ID_FLAG;
    properties.content_type = amqp_cstring_bytes("application/json");
    properties.correlation_id = amqp_cstring_bytes(correlation.c_str());
    require_status(amqp_basic_publish(state_, channel,
        amqp_cstring_bytes(exchange.c_str()), amqp_cstring_bytes(routing.c_str()), 1, 0,
        &properties,
        amqp_bytes_t{body.size(), const_cast<char*>(body.data())}));
    amqp_frame_t frame{};
    require_status(amqp_simple_wait_frame_noblock(state_, &frame, &kOperationTimeout));
    if (frame.frame_type != AMQP_FRAME_METHOD || frame.channel != channel ||
        frame.payload.method.id != AMQP_BASIC_ACK_METHOD) transport_failure();
    auto ack = static_cast<amqp_basic_ack_t*>(frame.payload.method.decoded);
    if (ack->delivery_tag != expected_tag) transport_failure();
}

std::optional<AmqpDelivery> AmqpTransport::consume_message(std::uint16_t channel,
    const timeval& timeout) {
    SocketDeadline deadline(amqp_get_sockfd(state_));
    amqp_maybe_release_buffers(state_);
    amqp_envelope_t envelope{};
    auto reply = amqp_consume_message(state_, &envelope, &timeout, 0);
    if (reply.reply_type == AMQP_RESPONSE_LIBRARY_EXCEPTION &&
        reply.library_error == AMQP_STATUS_TIMEOUT)
        return std::nullopt;
    require_reply(reply);
    std::unique_ptr<amqp_envelope_t, decltype(&amqp_destroy_envelope)> owner(
        &envelope, amqp_destroy_envelope);
    if (envelope.channel != channel) transport_failure();
    const auto& properties = envelope.message.properties;
    return AmqpDelivery{bytes(envelope.message.body),
        (properties._flags & AMQP_BASIC_CORRELATION_ID_FLAG)
            ? bytes(properties.correlation_id)
            : std::string{},
        envelope.delivery_tag};
}
}
