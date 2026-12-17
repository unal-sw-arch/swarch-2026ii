#include "amqp_consumer.h"
#include "postgres_repository.h"
#include <rabbitmq-c/amqp.h>
#include <rabbitmq-c/ssl_socket.h>
#include <algorithm>
#include <chrono>
#include <condition_variable>
#include <iostream>
#include <mutex>
#include <sys/socket.h>
namespace operation {
namespace {
constexpr const char* request_queue = "prometeo.operation.permissions.request.q";
constexpr const char* reply_exchange = "prometeo.operation.permissions.reply";
constexpr timeval operation_timeout{5, 0};
constexpr timeval poll_timeout{1, 0};
[[noreturn]] void transport_failure() { throw std::runtime_error("permissions AMQP unavailable"); }
void require_status(int status) { if (status != AMQP_STATUS_OK) transport_failure(); }
void require_reply(amqp_rpc_reply_t reply) {
    if (reply.reply_type != AMQP_RESPONSE_NORMAL) transport_failure();
}
// rabbitmq-c's publish/ack and partial-message reads otherwise allow unbounded
// socket waits. Interrupt the owned socket on deadline; never retry that channel.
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
std::string bytes(amqp_bytes_t value) {
    if (value.len == 0) return {};
    return {static_cast<const char*>(value.bytes), value.len};
}
struct Connection {
    amqp_connection_state_t state = amqp_new_connection();
    Connection() { if (!state) transport_failure(); }
    ~Connection() { amqp_destroy_connection(state); }
    Connection(const Connection&) = delete;
    Connection& operator=(const Connection&) = delete;
};
class RabbitChannel : public PermissionAmqpChannel {
public:
    explicit RabbitChannel(const RabbitMqConfig& config) {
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
        amqp_basic_qos(connection_.state, 1, 0, 1, 0);
        require_reply(amqp_get_rpc_reply(connection_.state));
        // Consume an already provisioned queue; do not declare broker resources.
        amqp_basic_consume(connection_.state, 1, amqp_cstring_bytes(request_queue),
                           amqp_empty_bytes, 0, 0, 0, amqp_empty_table);
        require_reply(amqp_get_rpc_reply(connection_.state));
    }
    std::optional<PermissionAmqpDelivery> consume() {
        SocketDeadline deadline(amqp_get_sockfd(connection_.state));
        amqp_maybe_release_buffers(connection_.state);
        amqp_envelope_t envelope{};
        auto reply = amqp_consume_message(connection_.state, &envelope, &poll_timeout, 0);
        if (reply.reply_type == AMQP_RESPONSE_LIBRARY_EXCEPTION &&
            reply.library_error == AMQP_STATUS_TIMEOUT) return std::nullopt;
        require_reply(reply);
        // Destroy the envelope even if allocating/copying its body fails.
        std::unique_ptr<amqp_envelope_t, decltype(&amqp_destroy_envelope)>
            owner(&envelope, amqp_destroy_envelope);
        const auto& properties = envelope.message.properties;
        return PermissionAmqpDelivery{bytes(envelope.message.body),
            (properties._flags & AMQP_BASIC_CORRELATION_ID_FLAG)
                ? bytes(properties.correlation_id) : std::string{}, envelope.delivery_tag};
    }
    void publish_confirmed(const std::string& routing, const std::string& correlation,
                           const Json::Value& body) override {
        SocketDeadline deadline(amqp_get_sockfd(connection_.state));
        Json::StreamWriterBuilder writer;
        writer["indentation"] = "";
        auto payload = Json::writeString(writer, body);
        amqp_basic_properties_t properties{};
        properties._flags = AMQP_BASIC_CONTENT_TYPE_FLAG | AMQP_BASIC_CORRELATION_ID_FLAG;
        properties.content_type = amqp_cstring_bytes("application/json");
        properties.correlation_id = amqp_cstring_bytes(correlation.c_str());
        require_status(amqp_basic_publish(connection_.state, 1, amqp_cstring_bytes(reply_exchange),
            amqp_cstring_bytes(routing.c_str()), 1, 0, &properties,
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
    void acknowledge(std::uint64_t tag) override {
        SocketDeadline deadline(amqp_get_sockfd(connection_.state));
        require_status(amqp_basic_ack(connection_.state, 1, tag, 0));
    }
private:
    Connection connection_;
    std::uint64_t publication_sequence_ = 0;
};
}  // namespace
PermissionReply PermissionAmqpAdapter::response(const PermissionAmqpDelivery& delivery) const {
    auto request = parse_permission_request(delivery.body, delivery.correlation_id);
    if (!request) return unavailable_reply(delivery.correlation_id, 0);
    try {
        auto snapshot = lookup_(request->user_id, request->hall_id);
        if (!snapshot) return missing_hall_reply(request->correlation_id, request->hall_id);
        return snapshot_reply(request->correlation_id, request->hall_id, *snapshot);
    } catch (const std::exception&) {
        return unavailable_reply(request->correlation_id, request->hall_id);
    }
}
void PermissionAmqpAdapter::process(
    const PermissionAmqpDelivery& delivery, PermissionAmqpChannel& channel) const {
    // No usable return address/correlation: discard poison delivery without
    // publishing to arbitrary routing keys or exposing its raw contents.
    if (!routable_correlation(delivery.correlation_id)) {
        channel.acknowledge(delivery.tag);
        return;
    }
    auto reply = response(delivery);
    channel.publish_confirmed(permission_reply_routing(reply.correlation_id),
                              reply.correlation_id, permission_reply_json(reply));
    channel.acknowledge(delivery.tag);
}
PermissionAmqpTransport::PermissionAmqpTransport(
    RabbitMqConfig config, std::string database_url) {
    validate_rabbitmq_config(config);
    worker_ = std::jthread([config = std::move(config),
                            database_url = std::move(database_url)](std::stop_token stop) {
        try {
            PostgresPermissionRepository permissions(database_url);
            PermissionAmqpAdapter adapter(
                [&](int user_id, int hall_id) { return permissions.lookup(user_id, hall_id); });
            RabbitChannel channel(config);
            while (!stop.stop_requested()) {
                auto delivery = channel.consume();
                if (delivery) adapter.process(*delivery, channel);
            }
        } catch (const std::exception&) {
            // No URLs, credentials, bodies, correlations or library exception text.
            std::cerr << "Operation permissions AMQP stopped; transport unavailable "
                         "(no automatic retry)\n";
        }
    });
}
PermissionAmqpTransport::~PermissionAmqpTransport() = default;
}  // namespace operation
