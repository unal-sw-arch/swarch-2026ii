#include "config.h"
#include "features/catalog/http_controller.h"
#include "features/catalog/product_events.h"
#include <chrono>
#include <cstdlib>
#include <iostream>
#include <memory>
#include <thread>
int main() {
    try {
        auto config = catalog::load_config([](const std::string& name) {
            const auto* value = std::getenv(name.c_str());
            return value ? std::string(value) : std::string{};
        });
        catalog::read_file(config.tls_cert_file); catalog::read_file(config.tls_key_file);
        catalog::Clock clock = [] { return std::chrono::duration_cast<std::chrono::seconds>(
            std::chrono::system_clock::now().time_since_epoch()).count(); };
        catalog::Security security(catalog::read_file(config.public_key_file),config.key_id,config.issuer,
            config.public_origin,clock,config.dpop_max_age);
        catalog::PostgresRepository repository(config.database_url);
        std::unique_ptr<catalog::AmqpProductEventTransport> transport;
        std::unique_ptr<catalog::ProductEventPublisher> products;
        std::jthread bootstrap;
        if (config.rabbitmq) {
            catalog::read_file(config.rabbitmq->tls_ca);
            transport = std::make_unique<catalog::AmqpProductEventTransport>(*config.rabbitmq);
            products = std::make_unique<catalog::ProductEventPublisher>(*transport, clock);
            // Bootstrap best-effort en segundo plano: no retrasa ni bloquea el
            // listener HTTPS. Incluye productos inactivos.
            bootstrap = std::jthread([&repository, &products] {
                try { products->bootstrap(repository.bootstrap_products()); }
                catch (const std::exception&) {
                    std::cerr << "Catalog bootstrap events skipped; database unavailable "
                                 "(no automatic retry)\n";
                }
            });
        }
        catalog::WorkerPool workers(2,32);
        catalog::HttpController controller(security,repository,workers,clock,products.get());
        controller.register_routes();
        drogon::app().setLogLevel(trantor::Logger::kWarn)
            .setThreadNum(2).setClientMaxBodySize(65536).setClientMaxMemoryBodySize(65536)
            .setMaxConnectionNum(256).setIdleConnectionTimeout(30)
            .setUploadPath("/tmp/prometeo-catalog")
            .setFileTypes({}).setDocumentRoot("/nonexistent")
            .enableServerHeader(false)
            .addListener("0.0.0.0",8080,true,config.tls_cert_file,config.tls_key_file,false)
            .run();
    } catch (const std::exception&) {
        std::cerr << "Catalog startup failed: check configuration and readable TLS/RSA files\n";
        return 1;
    }
}
