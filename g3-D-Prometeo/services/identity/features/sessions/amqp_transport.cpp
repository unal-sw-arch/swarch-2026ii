#include "amqp_transport.h"
#include "postgres_session_repository.h"
#include "features/auth/crypto.h"
#include <rabbitmq-c/amqp.h>
#include <rabbitmq-c/ssl_socket.h>
#include <libpq-fe.h>
#include <algorithm>
#include <chrono>
#include <condition_variable>
#include <iostream>
#include <mutex>
#include <sys/socket.h>
namespace identity {
namespace {
constexpr const char* request_queue = "prometeo.p2b.session.request.q";
constexpr const char* reply_exchange = "prometeo.p2b.session.reply";
const std::string reply_prefix = "prometeo.p2b.session.";
constexpr timeval operation_timeout{5, 0};
constexpr timeval poll_timeout{1, 0};
[[noreturn]] void transport_failure() { throw std::runtime_error("session AMQP unavailable"); }
void require_status(int status) { if (status != AMQP_STATUS_OK) transport_failure(); }
void require_reply(amqp_rpc_reply_t reply) {
    if (reply.reply_type != AMQP_RESPONSE_NORMAL) transport_failure();
}
bool routable(const std::string& id) {
    return !id.empty() && id.size() <= 255 - reply_prefix.size() &&
        std::all_of(id.begin(), id.end(), [](unsigned char c) {
            return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') ||
                (c >= '0' && c <= '9') || c == '-' || c == '_';
        });
}
bool parse_request(const SessionAmqpDelivery& delivery, Json::Value& body) {
    try {
        body = strict_json(delivery.body);
        if (!body.isObject() || body.size() != 2 || !body["sid"].isString() ||
            !body["correlation_id"].isString() ||
            body["correlation_id"].asString() != delivery.correlation_id) return false;
        return body["sid"].asString().size() == 43 &&
            unbase64url(body["sid"].asString()).size() == 32;
    } catch (const std::exception&) { return false; }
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
};
class RabbitChannel : public SessionAmqpChannel {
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
                           amqp_empty_bytes, 0, 0, 1, amqp_empty_table);
        require_reply(amqp_get_rpc_reply(connection_.state));
    }
    std::optional<SessionAmqpDelivery> consume() {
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
        return SessionAmqpDelivery{bytes(envelope.message.body),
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
std::string lookup_username(const std::string& conninfo, int user_id) {
    const char* names[] = {"dbname", "connect_timeout", "options", nullptr};
    const char* values[] = {conninfo.c_str(), "5", "-c statement_timeout=5000 -c lock_timeout=3000", nullptr};
    std::unique_ptr<PGconn, decltype(&PQfinish)> conn(PQconnectdbParams(names, values, 1), PQfinish);
    if (!conn || PQstatus(conn.get()) != CONNECTION_OK || PQsslInUse(conn.get()) != 1)
        throw AuthError(503, "DATABASE_UNAVAILABLE");
    auto id = std::to_string(user_id);
    const char* params[] = {id.c_str()};
    std::unique_ptr<PGresult, decltype(&PQclear)> rows(
        PQexecParams(conn.get(), "SELECT username FROM users WHERE id=$1",
                     1, nullptr, params, nullptr, nullptr, 0), PQclear);
    if (!rows || PQresultStatus(rows.get()) != PGRES_TUPLES_OK || PQntuples(rows.get()) != 1 ||
        PQgetisnull(rows.get(), 0, 0)) throw AuthError(503, "DATABASE_UNAVAILABLE");
    return PQgetvalue(rows.get(), 0, 0);
}
}
void validate_rabbitmq_config(const RabbitMqConfig& config) {
    for (const auto* value : {&config.url, &config.user, &config.password, &config.tls_ca})
        if (value->empty() || value->find('\0') != std::string::npos ||
            value->find_first_of("\r\n") != std::string::npos)
            throw std::invalid_argument("invalid IDENTITY_RABBITMQ configuration");
    auto url = config.url;
    amqp_connection_info info{};
    if (!url.starts_with("amqps://") || url.find_first_of("\r\n?#") != std::string::npos ||
        amqp_parse_url(url.data(), &info) != AMQP_STATUS_OK || !info.ssl ||
        !info.host || !*info.host || info.port < 1 || info.port > 65535)
        throw std::invalid_argument("invalid IDENTITY_RABBITMQ configuration");
    // Explicit separate secrets are authoritative; URL credentials, if supplied,
    // must agree rather than being silently overridden or using guest defaults.
    if (config.url.find('@') != std::string::npos &&
        (config.user != info.user || config.password != info.password))
        throw std::invalid_argument("conflicting IDENTITY_RABBITMQ credentials");
}
Json::Value SessionAmqpAdapter::response(const SessionAmqpDelivery& delivery) const {
    Json::Value result(Json::objectValue);
    result["correlation_id"] = delivery.correlation_id;
    result["status"] = "INVALID_REQUEST";
    Json::Value body;
    if (!parse_request(delivery, body)) return result;
    try {
        auto snapshot = lookup_(body["sid"].asString());
        auto now = clock_();
        result["status"] = "INVALID_SESSION";
        if (!snapshot) return result;
        const auto& session = snapshot->session;
        if (session.sid != body["sid"].asString() || session.revoked_at ||
            session.issued_at > now || now >= session.expires_at) return result;
        if (session.user_id <= 0 || snapshot->username.empty())
            throw AuthError(503, "DATABASE_UNAVAILABLE");
        result["status"] = "ACTIVE";
        result["user_id"] = session.user_id;
        result["username"] = snapshot->username;
        result["client"] = text(session.client);
        result["expires_at"] = Json::Int64(session.expires_at);
    } catch (const std::exception&) {
        result = Json::Value(Json::objectValue);
        result["correlation_id"] = delivery.correlation_id;
        result["status"] = "UNAVAILABLE";
    }
    return result;
}
void SessionAmqpAdapter::process(const SessionAmqpDelivery& delivery, SessionAmqpChannel& channel) const {
    // No usable return address/correlation: discard poison delivery without
    // publishing to arbitrary routing keys or exposing its raw contents.
    if (!routable(delivery.correlation_id)) {
        channel.acknowledge(delivery.tag);
        return;
    }
    channel.publish_confirmed(reply_prefix + delivery.correlation_id,
                              delivery.correlation_id, response(delivery));
    channel.acknowledge(delivery.tag);
}
SessionAmqpTransport::SessionAmqpTransport(RabbitMqConfig config, std::string database_url, Clock clock) {
    validate_rabbitmq_config(config);
    worker_ = std::jthread([config = std::move(config), database_url = std::move(database_url),
                            clock = std::move(clock)](std::stop_token stop) {
        try {
            PostgresSessionRepository sessions(database_url);
            SessionAmqpAdapter adapter([&](const std::string& sid) -> std::optional<SessionSnapshot> {
                auto session = sessions.load(sid);
                if (!session) return std::nullopt;
                return SessionSnapshot{*session, lookup_username(database_url, session->user_id)};
            }, clock);
            RabbitChannel channel(config);
            while (!stop.stop_requested()) {
                auto delivery = channel.consume();
                if (delivery) adapter.process(*delivery, channel);
            }
        } catch (const std::exception&) {
            // No URLs, tokens, sid, body, correlation or library exception text.
            std::cerr << "Identity session AMQP stopped; transport unavailable (no automatic retry)\n";
        }
    });
}
SessionAmqpTransport::~SessionAmqpTransport() = default;
}
