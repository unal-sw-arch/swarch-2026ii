#include "config.h"
#include "features/reports/consumer.h"
#include "features/reports/http_controller.h"
#include "features/reports/mongo_repository.h"
#include <chrono>
#include <cstdlib>
#include <iostream>
#include <memory>
int main() {
    try {
        auto config = reports::load_config([](const std::string& name) {
            const auto* value = std::getenv(name.c_str());
            return value ? std::string(value) : std::string{};
        });
        reports::read_file(config.tls_cert_file);
        reports::read_file(config.tls_key_file);
        reports::Clock clock = [] {
            return std::chrono::duration_cast<std::chrono::seconds>(
                std::chrono::system_clock::now().time_since_epoch()).count();
        };
        reports::Security security(reports::read_file(config.public_key_file),
            config.key_id, config.issuer, config.public_origin, clock,
            config.dpop_max_age);
        reports::MongoReportRepository repository(config.mongo_url,
                                                  config.mongo_database);
        std::unique_ptr<reports::ReportConsumer> consumer;
        if (config.rabbitmq) {
            reports::read_file(config.rabbitmq->tls_ca);
            consumer = std::make_unique<reports::ReportConsumer>(*config.rabbitmq,
                                                                repository);
        }
        reports::WorkerPool workers(2, 32);
        reports::HttpController controller(security, repository, workers, clock);
        controller.register_routes();
        drogon::app().setLogLevel(trantor::Logger::kWarn)
            .setThreadNum(2).setClientMaxBodySize(65536).setClientMaxMemoryBodySize(65536)
            .setMaxConnectionNum(256).setIdleConnectionTimeout(30)
            .setUploadPath("/tmp/prometeo-reports")
            .setFileTypes({}).setDocumentRoot("/nonexistent")
            .enableServerHeader(false)
            .addListener("0.0.0.0", 8080, true, config.tls_cert_file,
                         config.tls_key_file, false)
            .run();
    } catch (const std::exception&) {
        std::cerr << "Reports startup failed: check configuration and readable "
                     "TLS/RSA/Mongo files\n";
        return 1;
    }
}
