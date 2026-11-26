#pragma once
#include "features/auth/authenticator.h"
#include "features/subscriptions/hub.h"
#include "features/subscriptions/permissions.h"
#include <atomic>
#include <drogon/WebSocketController.h>

namespace realtime {
// Application-level close codes. 4401 closes failed handshakes and revoked
// sessions; 4403/4408/1012 remain reserved for later increments.
inline constexpr int kCloseUnauthorized = 4401;
inline constexpr int kCloseForbidden = 4403;
inline constexpr int kCloseTimeout = 4408;
inline constexpr int kCloseRestart = 1012;

class RealtimeController : public drogon::WebSocketController<RealtimeController, false> {
public:
    RealtimeController(Authenticator& authenticator, PermissionClient& permissions,
        SubscriptionHub& hub);

    WS_PATH_LIST_BEGIN
    WS_PATH_ADD("/api/v1/realtime");
    WS_PATH_LIST_END

    void handleNewConnection(const drogon::HttpRequestPtr& request,
        const drogon::WebSocketConnectionPtr& connection) override;
    void handleNewMessage(const drogon::WebSocketConnectionPtr& connection,
        std::string&& message, const drogon::WebSocketMessageType& type) override;
    void handleConnectionClosed(const drogon::WebSocketConnectionPtr& connection) override;

private:
    void handle_subscribe(const drogon::WebSocketConnectionPtr& connection,
        std::uint64_t connection_id, const RealtimeSession& session, int hall_id);
    Authenticator& authenticator_;
    PermissionClient& permissions_;
    SubscriptionHub& hub_;
    std::atomic<std::uint64_t> next_connection_id_{1};
};
}
