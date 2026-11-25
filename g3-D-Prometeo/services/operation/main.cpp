#include "config.h"
#include "features/halls/http_controller.h"
#include <chrono>
#include <cstdlib>
#include <iostream>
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
        operation::WorkerPool workers(2, 32);
        operation::HttpController controller(security, repository, workers, clock);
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
