#include "config.h"
#include "features/auth/http_controller.h"
#include "features/auth/postgres_repository.h"
#include "features/employees/http_controller.h"
#include "features/employees/postgres_employee_repository.h"
#include "features/sessions/amqp_revocation_publisher.h"
#include "features/sessions/postgres_session_repository.h"
#include "features/sessions/session_service.h"
#include <chrono>
#include <cstdlib>
#include <iostream>
int main() {
    try {
        auto config = identity::load_config([](const std::string& name) {
            const auto* value = std::getenv(name.c_str());
            return value ? std::string(value) : std::string{};
        });
        // Fail closed on unreadable secrets before binding a socket.
        identity::read_file(config.tls_cert_file);
        identity::read_file(config.tls_key_file);
        identity::Clock clock = [] {
            return std::chrono::duration_cast<std::chrono::seconds>(
                std::chrono::system_clock::now().time_since_epoch()).count();
        };
        identity::AccessTokens tokens(identity::read_file(config.private_key_file),
            config.key_id, config.issuer, clock);
        identity::DpopVerifier dpop(clock, config.dpop_max_age);
        identity::PostgresRepository repository(config.database_url);
        identity::PostgresSessionRepository session_repository(config.database_url);
        identity::SessionService session_service(session_repository, clock);
        identity::PostgresEmployeeRepository employee_repository(config.database_url);
        identity::EmployeeService employee_service(employee_repository, clock);
        std::unique_ptr<identity::SessionAmqpTransport> amqp;
        std::unique_ptr<identity::AmqpRevocationPublisher> revocation;
        identity::RevocationPublisher* publisher = &identity::null_revocation_publisher();
        if (config.rabbitmq) {
            identity::read_file(config.rabbitmq->tls_ca);
            amqp = std::make_unique<identity::SessionAmqpTransport>(
                *config.rabbitmq, config.database_url, clock);
            revocation = std::make_unique<identity::AmqpRevocationPublisher>(*config.rabbitmq);
            publisher = revocation.get();
        }
        identity::AuthService service(tokens, dpop, repository, repository, session_service,
            clock, config.public_origin, *publisher);
        identity::WorkerPool workers(2, 32);
        identity::HttpController controller(service, tokens, workers, [&] { return repository.healthy(); });
        controller.register_routes();
        identity::EmployeeHttpController employee_controller(service, employee_service, workers);
        employee_controller.register_routes();
        drogon::app().setLogLevel(trantor::Logger::kWarn)
            .setThreadNum(2).setClientMaxBodySize(8192).setClientMaxMemoryBodySize(8192)
            .setMaxConnectionNum(256).setIdleConnectionTimeout(30)
            .setUploadPath("/tmp/prometeo-identity")
            .setFileTypes({}).setDocumentRoot("/nonexistent")
            .enableServerHeader(false)
            .addListener("0.0.0.0", 8080, true, config.tls_cert_file, config.tls_key_file, false)
            .run();
    } catch (const std::exception&) {
        std::cerr << "Identity startup failed: check configuration and readable TLS/RSA secrets\n";
        return 1;
    }
}
