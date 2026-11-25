#pragma once
#include "features/auth/authenticator.h"
#include <drogon/WebSocketController.h>

namespace realtime {
// Application-level close codes. 4403, 4408 and 1012 are reserved by the
// contract for later increments; P5a emits 4401 for every failed handshake.
inline constexpr int kCloseUnauthorized = 4401;
inline constexpr int kCloseForbidden = 4403;
inline constexpr int kCloseTimeout = 4408;
inline constexpr int kCloseRestart = 1012;

class RealtimeController : public drogon::WebSocketController<RealtimeController, false> {
public:
    explicit RealtimeController(Authenticator& authenticator)
        : authenticator_(authenticator) {}

    WS_PATH_LIST_BEGIN
    WS_PATH_ADD("/api/v1/realtime");
    WS_PATH_LIST_END

    void handleNewConnection(const drogon::HttpRequestPtr& request,
        const drogon::WebSocketConnectionPtr& connection) override;
    void handleNewMessage(const drogon::WebSocketConnectionPtr& connection,
        std::string&& message, const drogon::WebSocketMessageType& type) override;
    void handleConnectionClosed(const drogon::WebSocketConnectionPtr& connection) override;

private:
    Authenticator& authenticator_;
};
}
