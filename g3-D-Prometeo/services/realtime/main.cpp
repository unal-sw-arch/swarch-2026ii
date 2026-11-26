#include "config.h"
#include "features/auth/authenticator.h"
#include "features/auth/dpop.h"
#include "features/auth/replay_guard.h"
#include "features/auth/tokens.h"
#include "features/identity/amqp_client.h"
#include "features/identity/revocation_consumer.h"
#include "features/identity/session_status.h"
#include "features/operation/event_consumer.h"
#include "features/subscriptions/hub.h"
#include "features/subscriptions/audit.h"
#include "features/subscriptions/maintenance.h"
#include "features/subscriptions/permissions.h"
#include "features/subscriptions/permissions_amqp.h"
#include "features/ws/ws_controller.h"
#include <chrono>
#include <cstdlib>
#include <iostream>
#include <memory>

int main() {
    try {
        auto config = realtime::load_config([](const std::string& name) {
            const auto* value = std::getenv(name.c_str());
            return value ? std::string(value) : std::string{};
        });
        // Fail closed before binding the listener.
        realtime::read_file(config.tls_cert_file);
        realtime::read_file(config.tls_key_file);
        auto jwt_public_key = realtime::read_file(config.jwt_public_key_file);

        realtime::Clock clock = [] {
            return std::chrono::duration_cast<std::chrono::seconds>(
                std::chrono::system_clock::now().time_since_epoch()).count();
        };
        realtime::Tokens tokens(jwt_public_key, config.key_id, config.issuer, clock);
        realtime::DpopVerifier dpop(clock, config.dpop_max_age);
        realtime::ReplayGuard replay(clock, config.replay_margin);

        std::unique_ptr<realtime::SessionStatusClient> sessions;
        if (config.rabbitmq) {
            realtime::read_file(config.rabbitmq->tls_ca);
            sessions = std::make_unique<realtime::AmqpSessionStatusClient>(
                *config.rabbitmq, clock);
        } else {
            // Without AMQP no session can become ACTIVE, so every handshake is
            // rejected instead of authorized.
            std::cerr << "Realtime identity validation disabled: all handshakes will close 4401\n";
            sessions = std::make_unique<realtime::DisabledSessionStatusClient>();
        }

        std::unique_ptr<realtime::PermissionClient> permissions;
        if (config.operation_rabbitmq) {
            realtime::read_file(config.operation_rabbitmq->tls_ca);
            permissions = std::make_unique<realtime::AmqpPermissionClient>(
                *config.operation_rabbitmq);
        } else {
            std::cerr << "Realtime operation permissions disabled: subscriptions fail UNAVAILABLE\n";
            permissions = std::make_unique<realtime::DisabledPermissionClient>();
        }

        realtime::Authenticator authenticator(tokens, dpop, replay, *sessions,
            config.ws_origin, clock);
        realtime::SubscriptionHub hub(clock);
        // Expiry and permission re-checks run on their own thread so WSS
        // handshakes and messages are never blocked by AMQP latency.
        realtime::RealtimeMaintenance maintenance(hub, *permissions, clock);
        maintenance.start();
        auto controller = std::make_shared<realtime::RealtimeController>(
            authenticator, *permissions, hub);

        std::unique_ptr<realtime::OperationEventSource> events;
        if (config.operation_rabbitmq) {
            events = std::make_unique<realtime::AmqpOperationEventSource>(
                *config.operation_rabbitmq, realtime::operation_queue_name(),
                [&hub](realtime::OperationEvent event) { hub.publish(event); },
                [&hub, &permissions](bool connected) {
                    hub.consumer_connected(connected);
                    if (connected) {
                        realtime::SubscriptionAuditor auditor(hub, *permissions);
                        auditor.run_once();
                    }
                });
            events->start();
        }
        std::unique_ptr<realtime::RevocationSource> revocations;
        if (config.rabbitmq && config.operation_rabbitmq) {
            revocations = std::make_unique<realtime::AmqpRevocationSource>(
                *config.rabbitmq,
                [&hub](std::string sid) { hub.revoke(sid); });
            revocations->start();
        } else {
            // P5d is enabled as a whole by the operation AMQP group. Without it
            // the service behaves like P5a: no events and no revocation consumer.
            std::cerr << "Realtime subscriptions/events/revocation disabled\n";
        }

        drogon::app().setLogLevel(trantor::Logger::kWarn)
            .setThreadNum(4).setClientMaxBodySize(16384).setClientMaxMemoryBodySize(16384)
            .setClientMaxWebSocketMessageSize(4096)
            .setMaxConnectionNum(256).setIdleConnectionTimeout(30)
            .setUploadPath("/tmp/prometeo-realtime")
            .setFileTypes({}).setDocumentRoot("/nonexistent")
            .enableServerHeader(false)
            .registerController(controller)
            .addListener(config.listen_address, config.listen_port, true,
                config.tls_cert_file, config.tls_key_file, false)
            .run();
    } catch (const std::exception&) {
        std::cerr << "Realtime startup failed: check configuration and readable TLS/JWT files\n";
        return 1;
    }
    return 0;
}
