#include "amqp_publisher.h"
#include <rabbitmq-c/amqp.h>
#include <rabbitmq-c/ssl_socket.h>
#include <chrono>
#include <condition_variable>
#include <iostream>
#include <mutex>
#include <sys/socket.h>
#include <thread>
#include <utility>
namespace operation {
namespace {
constexpr const char* exchange = "prometeo.operation.events";
constexpr const char* routing_prefix = "prometeo.operation.hall.";
constexpr timeval operation_timeout{5, 0};
[[noreturn]] void transport_failure() { throw std::runtime_error("operation AMQP unavailable"); }
void require_status(int status) { if (status != AMQP_STATUS_OK) transport_failure(); }
void require_reply(amqp_rpc_reply_t reply) {
    if (reply.reply_type != AMQP_RESPONSE_NORMAL) transport_failure();
}
// Bound socket waits for publish/confirm; never leave a client request waiting
// indefinitely on an unresponsive broker.
class SocketDeadline {
public:
    explicit SocketDeadline(int fd) : timer_([this, fd](std::stop_token stop) {
        std::unique_lock lock(mutex_);
        if (!condition_.wait_for(lock, stop, std::chrono::seconds(5), [] { return false; }))
            if (!stop.stop_requested()) ::shutdown(fd, SHUT_RDWR);
    }) {}
    ~SocketDeadline() { timer_.request_stop(); condition_.notify_all(); }
private:
    std::mutex mutex_;
    std::condition_variable_any condition_;
    std::jthread timer_;
};
struct Connection {
    amqp_connection_state_t state = amqp_new_connection();
    Connection() { if (!state) transport_failure(); }
    ~Connection() { amqp_destroy_connection(state); }
    Connection(const Connection&) = delete;
    Connection& operator=(const Connection&) = delete;
};
class Channel {
public:
    explicit Channel(const RabbitMqConfig& config) {
        auto url = config.url;
        amqp_connection_info info{};
        if (amqp_parse_url(url.data(), &info) != AMQP_STATUS_OK) transport_failure();
        auto socket = amqp_ssl_socket_new(connection_.state);
        if (!socket) transport_failure();
        amqp_ssl_socket_set_verify_peer(socket, 1);
        amqp_ssl_socket_set_verify_hostname(socket, 1);
        require_status(amqp_ssl_socket_set_cacert(socket, config.tls_ca.c_str()));
        require_status(amqp_set_handshake_timeout(connection_.state, &operation_timeout));
        require_status(amqp_set_rpc_timeout(connection_.state, &operation_timeout));
        require_status(amqp_socket_open_noblock(socket, info.host, info.port, &operation_timeout));
        SocketDeadline deadline(amqp_get_sockfd(connection_.state));
        require_reply(amqp_login(connection_.state, info.vhost, 0, AMQP_DEFAULT_FRAME_SIZE,
                                 0, AMQP_SASL_METHOD_PLAIN,
                                 config.user.c_str(), config.password.c_str()));
        amqp_channel_open(connection_.state, 1);
        require_reply(amqp_get_rpc_reply(connection_.state));
        amqp_confirm_select(connection_.state, 1);
        require_reply(amqp_get_rpc_reply(connection_.state));
    }
    void publish(const Json::Value& event) {
        SocketDeadline deadline(amqp_get_sockfd(connection_.state));
        Json::StreamWriterBuilder writer;
        writer["indentation"] = "";
        auto payload = Json::writeString(writer, event);
        auto routing = std::string(routing_prefix) + std::to_string(event["hallId"].asInt());
        amqp_basic_properties_t properties{};
        properties._flags = AMQP_BASIC_CONTENT_TYPE_FLAG | AMQP_BASIC_DELIVERY_MODE_FLAG;
        properties.content_type = amqp_cstring_bytes("application/json");
        properties.delivery_mode = 2;
        require_status(amqp_basic_publish(connection_.state, 1, amqp_cstring_bytes(exchange),
            amqp_cstring_bytes(routing.c_str()), 0, 0, &properties,
            amqp_bytes_t{payload.size(), payload.data()}));
        amqp_frame_t frame{};
        require_status(amqp_simple_wait_frame_noblock(connection_.state, &frame, &operation_timeout));
        // basic.return, nack, channel/connection close and unexpected frames all
        // fail closed. One publication in flight gives an unambiguous sequence.
        if (frame.frame_type != AMQP_FRAME_METHOD || frame.channel != 1 ||
            frame.payload.method.id != AMQP_BASIC_ACK_METHOD) transport_failure();
        auto ack = static_cast<amqp_basic_ack_t*>(frame.payload.method.decoded);
        if (ack->delivery_tag != ++publication_sequence_) transport_failure();
    }
private:
    Connection connection_;
    std::uint64_t publication_sequence_ = 0;
};
}  // namespace
void validate_rabbitmq_config(const RabbitMqConfig& config) {
    for (const auto* value : {&config.url, &config.user, &config.password, &config.tls_ca})
        if (value->empty() || value->find('\0') != std::string::npos ||
            value->find_first_of("\r\n") != std::string::npos)
            throw std::invalid_argument("invalid OPERATION_RABBITMQ configuration");
    auto url = config.url;
    amqp_connection_info info{};
    if (!url.starts_with("amqps://") || url.find_first_of("\r\n?#") != std::string::npos ||
        amqp_parse_url(url.data(), &info) != AMQP_STATUS_OK || !info.ssl ||
        !info.host || !*info.host || info.port < 1 || info.port > 65535)
        throw std::invalid_argument("invalid OPERATION_RABBITMQ configuration");
    // Explicit separate secrets are authoritative; URL credentials, if supplied,
    // must agree rather than being silently overridden or using guest defaults.
    if (config.url.find('@') != std::string::npos &&
        (config.user != info.user || config.password != info.password))
        throw std::invalid_argument("conflicting OPERATION_RABBITMQ credentials");
}
class AmqpEventPublisher::Impl {
public:
    explicit Impl(RabbitMqConfig config) : config_(std::move(config)) {}
    void publish(const Json::Value& event) {
        std::lock_guard lock(mutex_);
        try {
            if (!channel_) channel_ = std::make_unique<Channel>(config_);
            channel_->publish(event);
        } catch (const std::exception&) {
            // No retry of this event and no client-visible error.
            channel_.reset();
            std::cerr << "Operation AMQP event not published; transport unavailable "
                         "(no automatic retry)\n";
        }
    }
private:
    RabbitMqConfig config_;
    std::mutex mutex_;
    std::unique_ptr<Channel> channel_;
};
AmqpEventPublisher::AmqpEventPublisher(RabbitMqConfig config) {
    validate_rabbitmq_config(config);
    impl_ = std::make_unique<Impl>(std::move(config));
}
AmqpEventPublisher::~AmqpEventPublisher() = default;
void AmqpEventPublisher::publish(const Json::Value& event) { impl_->publish(event); }
}  // namespace operation
