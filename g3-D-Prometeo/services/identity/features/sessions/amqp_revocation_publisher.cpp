#include "amqp_revocation_publisher.h"
#include <rabbitmq-c/amqp.h>
#include <rabbitmq-c/ssl_socket.h>
#include <chrono>
#include <condition_variable>
#include <iostream>
#include <mutex>
#include <sys/socket.h>
#include <thread>
#include <utility>
namespace identity {
namespace {
constexpr const char* exchange = "prometeo.identity.session.events";
constexpr const char* routing = "prometeo.identity.session.revoked";
// Bounded technical limit for broker handshake, publish and confirm.
constexpr timeval operation_timeout{2, 0};
constexpr auto socket_deadline = std::chrono::seconds(3);
[[noreturn]] void transport_failure() { throw std::runtime_error("session revocation AMQP unavailable"); }
void require_status(int status) { if (status != AMQP_STATUS_OK) transport_failure(); }
void require_reply(amqp_rpc_reply_t reply) {
    if (reply.reply_type != AMQP_RESPONSE_NORMAL) transport_failure();
}
// rabbitmq-c otherwise allows unbounded socket waits on publish/confirm.
class SocketDeadline {
public:
    explicit SocketDeadline(int fd) : timer_([this, fd](std::stop_token stop) {
        std::unique_lock lock(mutex_);
        if (!condition_.wait_for(lock, stop, socket_deadline, [] { return false; }))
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
        amqp_basic_properties_t properties{};
        properties._flags = AMQP_BASIC_CONTENT_TYPE_FLAG | AMQP_BASIC_DELIVERY_MODE_FLAG;
        properties.content_type = amqp_cstring_bytes("application/json");
        properties.delivery_mode = 2;
        require_status(amqp_basic_publish(connection_.state, 1, amqp_cstring_bytes(exchange),
            amqp_cstring_bytes(routing), 1, 0, &properties,
            amqp_bytes_t{payload.size(), payload.data()}));
        amqp_frame_t frame{};
        require_status(amqp_simple_wait_frame_noblock(connection_.state, &frame, &operation_timeout));
        // basic.return, nack, close and unexpected frames fail closed. One
        // publication in flight gives an unambiguous confirm sequence.
        if (frame.frame_type != AMQP_FRAME_METHOD || frame.channel != 1 ||
            frame.payload.method.id != AMQP_BASIC_ACK_METHOD) transport_failure();
        auto ack = static_cast<amqp_basic_ack_t*>(frame.payload.method.decoded);
        if (ack->delivery_tag != ++publication_sequence_) transport_failure();
    }
private:
    Connection connection_;
    std::uint64_t publication_sequence_ = 0;
};
}
class AmqpRevocationPublisher::Impl {
public:
    explicit Impl(RabbitMqConfig config) : config_(std::move(config)) {}
    void publish(const Json::Value& event) {
        std::lock_guard lock(mutex_);
        try {
            if (!channel_) channel_ = std::make_unique<Channel>(config_);
            channel_->publish(event);
        } catch (const std::exception&) {
            // No retry and no client-visible error; discard the failed channel.
            channel_.reset();
            std::cerr << "Identity session revocation event not published; "
                         "transport unavailable (no automatic retry)\n";
        }
    }
private:
    RabbitMqConfig config_;
    std::mutex mutex_;
    std::unique_ptr<Channel> channel_;
};
AmqpRevocationPublisher::AmqpRevocationPublisher(RabbitMqConfig config) {
    validate_rabbitmq_config(config);
    impl_ = std::make_unique<Impl>(std::move(config));
}
AmqpRevocationPublisher::~AmqpRevocationPublisher() = default;
void AmqpRevocationPublisher::publish(const Json::Value& event) { impl_->publish(event); }
}
