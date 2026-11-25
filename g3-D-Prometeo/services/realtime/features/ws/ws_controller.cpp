#include "ws_controller.h"
#include "features/auth/crypto.h"

namespace realtime {
namespace {
struct ConnectionState {
    RealtimeSession session;
};

constexpr std::size_t kMaxMessageBytes = 4096;
constexpr const char* kPong = R"({"type":"pong"})";

void send_error(const drogon::WebSocketConnectionPtr& connection, const char* code) {
    connection->send(std::string(R"({"type":"error","error":")") + code + "\"}");
}
}

void RealtimeController::handleNewConnection(const drogon::HttpRequestPtr& request,
    const drogon::WebSocketConnectionPtr& connection) {
    try {
        // The query string is never part of the authenticated target and no
        // token is accepted in the URL.
        if (!request->query().empty() || request->path() != kWsPath)
            throw AuthError(401, "INVALID_SESSION");
        auto session = authenticator_.authenticate(request->getHeader("authorization"),
            request->getHeader("dpop"), request->path());
        connection->setContext(std::make_shared<ConnectionState>(ConnectionState{session}));
        // Application-level {"type":"ping"} is the contract; transport pings are
        // not part of the P5a message set.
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
    try {
        auto json = strict_json(message);
        if (!json.isObject() || json.size() != 1 || !json["type"].isString()) {
            send_error(connection, "INVALID_MESSAGE");
            return;
        }
        if (json["type"].asString() == "ping") {
            connection->send(kPong);
        } else {
            send_error(connection, "UNKNOWN_TYPE");
        }
    } catch (const std::exception&) {
        send_error(connection, "INVALID_MESSAGE");
    }
}

void RealtimeController::handleConnectionClosed(const drogon::WebSocketConnectionPtr&) {}
}
