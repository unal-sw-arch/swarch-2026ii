#include "amqp_product_transport.h"
#include <rabbitmq-c/amqp.h>
#include <rabbitmq-c/ssl_socket.h>
#include <chrono>
#include <condition_variable>
#include <mutex>
#include <stdexcept>
#include <sys/socket.h>
#include <thread>
#include <utility>
namespace catalog {
namespace {
constexpr const char* exchange_name = "prometeo.catalog.events";
constexpr const char* routing_key = "prometeo.catalog.product";
constexpr timeval operation_timeout{5, 0};
[[noreturn]] void transport_failure() { throw std::runtime_error("catalog AMQP unavailable"); }
void require_status(int status) { if (status != AMQP_STATUS_OK) transport_failure(); }
void require_reply(amqp_rpc_reply_t reply) {
    if (reply.reply_type != AMQP_RESPONSE_NORMAL) transport_failure();
}
// Esperas de socket acotadas: una petición HTTP ya respondida no debe quedar
// bloqueada por un broker que no responde.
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
    void publish(const std::string& body) {
        SocketDeadline deadline(amqp_get_sockfd(connection_.state));
        amqp_basic_properties_t properties{};
        properties._flags = AMQP_BASIC_CONTENT_TYPE_FLAG | AMQP_BASIC_DELIVERY_MODE_FLAG;
        properties.content_type = amqp_cstring_bytes("application/json");
        properties.delivery_mode = 2;
        require_status(amqp_basic_publish(connection_.state, 1,
            amqp_cstring_bytes(exchange_name), amqp_cstring_bytes(routing_key),
            0, 0, &properties, amqp_bytes_t{body.size(), const_cast<char*>(body.data())}));        amqp_frame_t frame{};
        require_status(amqp_simple_wait_frame_noblock(connection_.state, &frame, &operation_timeout));
        // basic.return, nack, cierre de canal/conexión y frames inesperados
        // fallan cerrado. Una sola publicación en vuelo da secuencia inequívoca.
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
void validate_rabbitmq_config(const RabbitMqConfig& config) {
    for (const auto* value : {&config.url, &config.user, &config.password, &config.tls_ca})
        if (value->empty() || value->find('\0') != std::string::npos ||
            value->find_first_of("\r\n") != std::string::npos)
            throw std::invalid_argument("invalid CATALOG_RABBITMQ configuration");
    auto url = config.url;
    amqp_connection_info info{};
    if (!url.starts_with("amqps://") || url.find_first_of("\r\n?#") != std::string::npos ||
        amqp_parse_url(url.data(), &info) != AMQP_STATUS_OK || !info.ssl ||
        !info.host || !*info.host || info.port < 1 || info.port > 65535)
        throw std::invalid_argument("invalid CATALOG_RABBITMQ configuration");
    // Credenciales separadas explícitas; si la URL las incluye deben coincidir
    // en vez de imponer guest o sobrescribirlas en silencio.
    if (config.url.find('@') != std::string::npos &&
        (config.user != info.user || config.password != info.password))
        throw std::invalid_argument("conflicting CATALOG_RABBITMQ credentials");
}
class AmqpProductEventTransport::Impl {
public:
    explicit Impl(RabbitMqConfig config) : config_(std::move(config)) {}
    void publish(const std::string& body) {
        std::lock_guard lock(mutex_);
        if (!channel_) channel_ = std::make_unique<Channel>(config_);
        try { channel_->publish(body); }
        catch (const std::exception&) { channel_.reset(); throw; }
    }
private:
    RabbitMqConfig config_;
    std::mutex mutex_;
    std::unique_ptr<Channel> channel_;
};
AmqpProductEventTransport::AmqpProductEventTransport(RabbitMqConfig config) {
    validate_rabbitmq_config(config);
    impl_ = std::make_unique<Impl>(std::move(config));
}
AmqpProductEventTransport::~AmqpProductEventTransport() = default;
void AmqpProductEventTransport::publish(const std::string& body) { impl_->publish(body); }
}
