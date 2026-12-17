#include "ws_controller.h"
#include "features/auth/crypto.h"
#include "messages.h"
#include <drogon/drogon.h>

namespace realtime {
namespace {
struct ConnectionState {
    RealtimeSession session;
    std::uint64_t id = 0;
};

constexpr std::size_t kMaxMessageBytes = 4096;
constexpr const char* kPong = R"({"type":"pong"})";

void send_error(const drogon::WebSocketConnectionPtr& connection, const char* code) {
    connection->send(std::string(R"({"type":"error","error":")") + code + "\"}");
}

std::string subscribed_message(int hall_id, int layout_version,
    int permissions_version) {
    Json::Value value(Json::objectValue);
    value["type"] = "subscribed";
    value["hallId"] = hall_id;
    value["layoutVersion"] = layout_version;
    value["permissionsVersion"] = permissions_version;
    return json_compact(value);
}

std::string unsubscribed_message(int hall_id) {
    Json::Value value(Json::objectValue);
    value["type"] = "unsubscribed";
    value["hallId"] = hall_id;
    return json_compact(value);
}

// The registry holds this sink beyond the controller callback; it only keeps a
// weak reference so a closed Drogon connection is never retained.
class ConnectionSink final : public MessageSink {
public:
    explicit ConnectionSink(drogon::WebSocketConnectionPtr connection)
        : connection_(std::move(connection)) {}

    void send_text(std::string message) override {
        if (auto connection = connection_.lock(); connection && connection->connected())
            connection->send(std::move(message));
    }

    void close(int code) override {
        if (auto connection = connection_.lock()) {
            drogon::app().getLoop()->queueInLoop([connection, code] {
                if (connection->connected())
                    connection->shutdown(static_cast<drogon::CloseCode>(code));
            });
        }
    }

private:
    std::weak_ptr<drogon::WebSocketConnection> connection_;
};
}

RealtimeController::RealtimeController(Authenticator& authenticator,
    PermissionClient& permissions, SubscriptionHub& hub)
    : authenticator_(authenticator), permissions_(permissions), hub_(hub) {}

void RealtimeController::handleNewConnection(const drogon::HttpRequestPtr& request,
    const drogon::WebSocketConnectionPtr& connection) {
    try {
        // The query string is never part of the authenticated target and no
        // token is accepted in the URL.
        if (!request->query().empty() || request->path() != kWsPath)
            throw AuthError(401, "INVALID_SESSION");
        auto session = authenticator_.authenticate(request->getHeader("authorization"),
            request->getHeader("dpop"), request->path());
        const auto id = next_connection_id_.fetch_add(1);
        connection->setContext(std::make_shared<ConnectionState>(
            ConnectionState{session, id}));
        hub_.add_connection(id, session.sid, session.user_id, session.role,
            session.expires_at, std::make_shared<ConnectionSink>(connection));
        // Application-level {"type":"ping"} is the contract; transport pings are
        // not part of the message set.
        connection->disablePing();
    } catch (const std::exception&) {
        // Every handshake failure uses the same code and no reason payload.
        connection->shutdown(static_cast<drogon::CloseCode>(kCloseUnauthorized));
    }
}

void RealtimeController::handleNewMessage(const drogon::WebSocketConnectionPtr& connection,
    std::string&& message, const drogon::WebSocketMessageType& type) {
    if (!connection->hasContext()) {
        connection->shutdown(static_cast<drogon::CloseCode>(kCloseUnauthorized));
        return;
    }
    if (type != drogon::WebSocketMessageType::Text) {
        send_error(connection, "INVALID_MESSAGE");
        return;
    }
    if (message.size() > kMaxMessageBytes) {
        send_error(connection, "MESSAGE_TOO_LARGE");
        return;
    }
    auto state = connection->getContext<ConnectionState>();
    auto parsed = parse_client_message(message);
    switch (parsed.type) {
    case ClientMessageType::ping:
        connection->send(kPong);
        return;
    case ClientMessageType::subscribe:
        handle_subscribe(connection, state->id, state->session, parsed.hall_id);
        return;
    case ClientMessageType::unsubscribe:
        hub_.unsubscribe(state->id, parsed.hall_id);
        connection->send(unsubscribed_message(parsed.hall_id));
        return;
    case ClientMessageType::invalid:
        send_error(connection, "INVALID_MESSAGE");
        return;
    case ClientMessageType::unknown:
        send_error(connection, "UNKNOWN_TYPE");
        return;
    }
}

void RealtimeController::handle_subscribe(
    const drogon::WebSocketConnectionPtr& connection, std::uint64_t connection_id,
    const RealtimeSession& session, int hall_id) {
    if (hub_.would_exceed(connection_id, hall_id)) {
        send_error(connection, "TOO_MANY_SUBSCRIPTIONS");
        return;
    }
    std::optional<HallPermission> permission;
    try {
        permission = permissions_.query(session.user_id, hall_id);
    } catch (const std::exception&) {
        permission.reset();
    }
    auto decision = decide_subscription(session.role, permission);
    if (!decision.allowed) {
        send_error(connection, decision.error.c_str());
        return;
    }
    switch (hub_.subscribe(connection_id, hall_id)) {
    case SubscribeStatus::subscribed:
        connection->send(subscribed_message(
            hall_id, decision.layout_version, decision.permissions_version));
        return;
    case SubscribeStatus::too_many:
        send_error(connection, "TOO_MANY_SUBSCRIPTIONS");
        return;
    case SubscribeStatus::unknown_connection:
        return;
    }
}

void RealtimeController::handleConnectionClosed(
    const drogon::WebSocketConnectionPtr& connection) {
    if (!connection->hasContext()) return;
    hub_.remove_connection(connection->getContext<ConnectionState>()->id);
}
}
