#include "consumer.h"
#include "domain.h"
#include <rabbitmq-c/amqp.h>
#include <rabbitmq-c/ssl_socket.h>
#include <algorithm>
#include <condition_variable>
#include <iostream>
#include <mutex>
#include <sys/socket.h>
namespace reports {
namespace {
constexpr const char* queue_name = "prometeo.reports.operation.q";
constexpr timeval operation_timeout{5, 0};
constexpr timeval poll_timeout{1, 0};
constexpr auto initial_backoff = std::chrono::milliseconds(1000);
constexpr auto maximum_backoff = std::chrono::milliseconds(30000);

[[noreturn]] void transport_failure() { throw std::runtime_error("reports AMQP unavailable"); }
void require_status(int status) { if (status != AMQP_STATUS_OK) transport_failure(); }
void require_reply(amqp_rpc_reply_t reply) {
    if (reply.reply_type != AMQP_RESPONSE_NORMAL) transport_failure();
}
// Bounded exponential backoff; no zero delay and no unbounded waits.
class Backoff {
public:
    std::chrono::milliseconds next() {
        auto delay = current_;
        current_ = std::min(maximum_backoff,
            std::chrono::milliseconds(current_.count() * 2));
        return delay;
    }
    void reset() { current_ = initial_backoff; }
private:
    std::chrono::milliseconds current_ = initial_backoff;
};
// RabbitMQ calls otherwise allow unbounded socket waits. Interrupt the owned
// socket on deadline; a failed channel is discarded, never retried in place.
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
class RabbitOperationLink final : public OperationLink {
public:
    explicit RabbitOperationLink(const RabbitMqConfig& config) {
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
        require_status(amqp_socket_open_noblock(socket, info.host, info.port,
                                                &operation_timeout));
        SocketDeadline deadline(amqp_get_sockfd(connection_.state));
        require_reply(amqp_login(connection_.state, info.vhost, 0,
                                 AMQP_DEFAULT_FRAME_SIZE, 0, AMQP_SASL_METHOD_PLAIN,
                                 config.user.c_str(), config.password.c_str()));
        amqp_channel_open(connection_.state, 1);
        require_reply(amqp_get_rpc_reply(connection_.state));
        amqp_basic_qos(connection_.state, 1, 0, 1, 0);
        require_reply(amqp_get_rpc_reply(connection_.state));
        // Consume the already provisioned queue; declare no exchanges or queues.
        amqp_basic_consume(connection_.state, 1, amqp_cstring_bytes(queue_name),
                           amqp_empty_bytes, 0, 0, 0, amqp_empty_table);
        require_reply(amqp_get_rpc_reply(connection_.state));
    }
    std::optional<OperationDelivery> poll(const timeval& timeout) override {
        SocketDeadline deadline(amqp_get_sockfd(connection_.state));
        amqp_maybe_release_buffers(connection_.state);
        amqp_envelope_t envelope{};
        auto reply = amqp_consume_message(connection_.state, &envelope, &timeout, 0);
        if (reply.reply_type == AMQP_RESPONSE_LIBRARY_EXCEPTION &&
            reply.library_error == AMQP_STATUS_TIMEOUT)
            return std::nullopt;
        require_reply(reply);
        std::unique_ptr<amqp_envelope_t, decltype(&amqp_destroy_envelope)>
            owner(&envelope, amqp_destroy_envelope);
        return OperationDelivery{bytes(envelope.message.body), envelope.delivery_tag};
    }
    void acknowledge(std::uint64_t tag) override {
        SocketDeadline deadline(amqp_get_sockfd(connection_.state));
        require_status(amqp_basic_ack(connection_.state, 1, tag, 0));
    }
private:
    struct Connection {
        amqp_connection_state_t state = amqp_new_connection();
        Connection() { if (!state) transport_failure(); }
        ~Connection() { amqp_destroy_connection(state); }
        Connection(const Connection&) = delete;
        Connection& operator=(const Connection&) = delete;
    } connection_;
};
}
void validate_rabbitmq_config(const RabbitMqConfig& config) {
    for (const auto* value : {&config.url, &config.user, &config.password,
                              &config.tls_ca})
        if (value->empty() || value->find('\0') != std::string::npos ||
            value->find_first_of("\r\n") != std::string::npos)
            throw std::invalid_argument("invalid REPORTS_RABBITMQ configuration");
    auto url = config.url;
    amqp_connection_info info{};
    if (!url.starts_with("amqps://") ||
        url.find_first_of("\r\n?#") != std::string::npos ||
        amqp_parse_url(url.data(), &info) != AMQP_STATUS_OK || !info.ssl ||
        !info.host || !*info.host || info.port < 1 || info.port > 65535)
        throw std::invalid_argument("invalid REPORTS_RABBITMQ configuration");
    if (config.url.find('@') != std::string::npos &&
        (config.user != info.user || config.password != info.password))
        throw std::invalid_argument("conflicting REPORTS_RABBITMQ credentials");
}
bool wait_for_reconnect(std::stop_token stop, std::chrono::milliseconds delay) {
    std::mutex mutex;
    std::condition_variable_any condition;
    std::unique_lock lock(mutex);
    condition.wait_for(lock, stop, delay, [] { return false; });
    return !stop.stop_requested();
}
ReportConsumer::ReportConsumer(RabbitMqConfig config, ReportRepository& repository)
    : ReportConsumer(
          [config] { return std::make_unique<RabbitOperationLink>(config); },
          wait_for_reconnect, repository) {
    validate_rabbitmq_config(config);
}
ReportConsumer::ReportConsumer(OperationLinkFactory factory, ReconnectWait wait,
                               ReportRepository& repository)
    : factory_(std::move(factory)), wait_(std::move(wait)), repository_(repository) {
    thread_ = std::jthread([this](std::stop_token stop) { run(stop); });
}
ReportConsumer::~ReportConsumer() {
    if (thread_.joinable()) {
        thread_.request_stop();
        thread_.join();
    }
}
void ReportConsumer::run(std::stop_token stop) {
    Backoff backoff;
    while (!stop.stop_requested()) {
        try {
            auto link = factory_();
            if (!link) throw std::runtime_error("reports AMQP link unavailable");
            backoff.reset();
            while (!stop.stop_requested()) {
                auto delivery = link->poll(poll_timeout);
                if (!delivery) continue;
                // Other kinds and malformed bodies are acknowledged and
                // discarded so they cannot poison the queue. A storage failure
                // propagates: the delivery stays unacknowledged and reconnects.
                if (auto sale = parse_order_closed_event(delivery->body))
                    repository_.record_sale(*sale);
                link->acknowledge(delivery->tag);
            }
            return;
        } catch (const std::exception&) {
            // No URLs, credentials, message bodies or library exception text.
            std::cerr << "Reports operation AMQP consumer lost its connection "
                         "or could not store a sale\n";
        }
        if (stop.stop_requested()) return;
        if (!wait_(stop, backoff.next())) return;
    }
}
}  // namespace reports
