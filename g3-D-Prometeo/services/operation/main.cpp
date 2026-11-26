#include "config.h"
#include "features/halls/http_controller.h"
#include "features/permissions/amqp_consumer.h"
#include <chrono>
#include <cstdlib>
#include <iostream>
#include <memory>
int main() {
    try {
        auto config = operation::load_config([](const std::string& name) {
            const auto* value = std::getenv(name.c_str());
            return value ? std::string(value) : std::string{};
        });
        operation::read_file(config.tls_cert_file);
        operation::read_file(config.tls_key_file);
        operation::Clock clock = [] { return std::chrono::duration_cast<std::chrono::seconds>(
            std::chrono::system_clock::now().time_since_epoch()).count(); };
        operation::Security security(operation::read_file(config.public_key_file), config.key_id, config.issuer,
            config.public_origin, clock, config.dpop_max_age);
        operation::PostgresRepository repository(config.database_url);
        operation::NullEventPublisher disabled_events;
        std::unique_ptr<operation::AmqpEventPublisher> amqp_events;
        operation::EventPublisher* events = &disabled_events;
        if (config.rabbitmq) {
            operation::read_file(config.rabbitmq->tls_ca);
            amqp_events = std::make_unique<operation::AmqpEventPublisher>(*config.rabbitmq);
            events = amqp_events.get();
        }
        std::unique_ptr<operation::PermissionAmqpTransport> permissions;
        if (config.permissions_rabbitmq) {
            operation::read_file(config.permissions_rabbitmq->tls_ca);
            permissions = std::make_unique<operation::PermissionAmqpTransport>(
                *config.permissions_rabbitmq, config.database_url);
        }
        operation::WorkerPool workers(2, 32);
        operation::HttpController controller(security, repository, workers, clock, *events);
        controller.register_routes();
        drogon::app().setLogLevel(trantor::Logger::kWarn)
            .setThreadNum(2).setClientMaxBodySize(65536).setClientMaxMemoryBodySize(65536)
            .setMaxConnectionNum(256).setIdleConnectionTimeout(30)
            .setUploadPath("/tmp/prometeo-operation")
            .setFileTypes({}).setDocumentRoot("/nonexistent")
            .enableServerHeader(false)
            .addListener("0.0.0.0", 8080, true, config.tls_cert_file, config.tls_key_file, false)
            .run();
    } catch (const std::exception&) {
        std::cerr << "Operation startup failed: check configuration and readable TLS/RSA files\n";
        return 1;
    }
}
