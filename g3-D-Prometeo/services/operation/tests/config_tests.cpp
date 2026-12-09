#include "config.h"
#include <iostream>
#include <map>
using namespace operation;
int main() {
    try {
        std::map<std::string, std::string> env{
            {"OPERATION_DATABASE_URL", "host=db dbname=prometeo_operation sslmode=verify-full sslrootcert=/ca"},
            {"OPERATION_TLS_CERT_FILE", "/cert"}, {"OPERATION_TLS_KEY_FILE", "/key"},
            {"JWT_PUBLIC_KEY_FILE", "/public"}, {"JWT_KEY_ID", "test"}, {"JWT_ISSUER", "issuer"},
            {"PUBLIC_API_ORIGIN", "https://example.test"}};
        auto load = [&] { return load_config([&](const std::string& name) { return env[name]; }); };
        auto config = load();
        if (config.dpop_max_age != 60 || config.public_key_file != "/public") return 1;
        if (config.rabbitmq) return 1;
        for (const auto& [name, value] : std::vector<std::pair<std::string, std::string>>{
                 {"PUBLIC_API_ORIGIN", "http://example.test"}, {"DPOP_MAX_AGE_SECONDS", "0"},
                 {"OPERATION_DATABASE_URL", "host=db dbname=prometeo_operation sslmode=require"},
                 {"OPERATION_DATABASE_URL", "host=db dbname=prometeo_catalog sslmode=verify-full sslrootcert=/ca"},
                 {"JWT_PUBLIC_KEY_FILE", ""}}) {
            auto previous = env[name];
            env[name] = value;
            bool rejected = false;
            try { load(); } catch (const std::invalid_argument&) { rejected = true; }
            if (!rejected) return 1;
            env[name] = previous;
        }
        // The event publisher is optional only when all four variables are
        // absent; any supplied variable makes the full set mandatory.
        env["OPERATION_RABBITMQ_URL"] = "amqps://rabbitmq:5671";
        env["OPERATION_RABBITMQ_USER"] = "prometeo_operation_publisher";
        env["OPERATION_RABBITMQ_PASSWORD"] = "0123456789abcdef0123456789abcdef";
        env["OPERATION_RABBITMQ_TLS_CA"] = "/ca";
        config = load();
        if (!config.rabbitmq || config.rabbitmq->url != "amqps://rabbitmq:5671" ||
            config.rabbitmq->user != "prometeo_operation_publisher" ||
            config.rabbitmq->tls_ca != "/ca") return 1;
        env["OPERATION_RABBITMQ_URL"] = "amqps://rabbitmq:5671/prometeo-operation-lab";
        config = load();
        if (!config.rabbitmq ||
            config.rabbitmq->url != "amqps://rabbitmq:5671/prometeo-operation-lab") return 1;
        env["OPERATION_RABBITMQ_URL"] = "amqps://rabbitmq:5671";
        for (const auto& [name, value] : std::vector<std::pair<std::string, std::string>>{
                 {"OPERATION_RABBITMQ_URL", "amqp://rabbitmq:5671"},
                 {"OPERATION_RABBITMQ_URL", "amqps://rabbitmq:5671?heartbeat=5"},
                 {"OPERATION_RABBITMQ_URL", "amqps://wrong:0123456789abcdef0123456789abcdef@rabbitmq:5671"},
                 {"OPERATION_RABBITMQ_URL", "amqps://user:secret@rabbitmq:5671"},
                 {"OPERATION_RABBITMQ_URL", ""},
                 {"OPERATION_RABBITMQ_USER", ""},
                 {"OPERATION_RABBITMQ_PASSWORD", ""},
                 {"OPERATION_RABBITMQ_TLS_CA", ""}}) {
            auto previous = env[name];
            env[name] = value;
            bool rejected = false;
            try { load(); } catch (const std::invalid_argument&) { rejected = true; }
            if (!rejected) return 1;
            env[name] = previous;
        }
        // The P5b permission consumer is independently optional and all or
        // nothing; the event publisher configuration is not reused because
        // both users have different ACLs.
        if (config.permissions_rabbitmq) return 1;
        env["OPERATION_PERMISSIONS_RABBITMQ_URL"] =
            "amqps://rabbitmq:5671/prometeo-operation-lab";
        {
            bool rejected = false;
            try { load(); } catch (const std::invalid_argument&) { rejected = true; }
            if (!rejected) return 1;
        }
        env["OPERATION_PERMISSIONS_RABBITMQ_USER"] = "prometeo_operation_service";
        env["OPERATION_PERMISSIONS_RABBITMQ_PASSWORD"] = "0123456789abcdef0123456789abcdef";
        env["OPERATION_PERMISSIONS_RABBITMQ_TLS_CA"] = "/run/tls-rabbitmq/ca.crt";
        config = load();
        if (!config.permissions_rabbitmq ||
            config.permissions_rabbitmq->user != "prometeo_operation_service" ||
            config.permissions_rabbitmq->url !=
                "amqps://rabbitmq:5671/prometeo-operation-lab" ||
            !config.rabbitmq) return 1;
        for (const auto& [name, value] : std::vector<std::pair<std::string, std::string>>{
                 {"OPERATION_PERMISSIONS_RABBITMQ_URL", "amqp://rabbitmq:5671"},
                 {"OPERATION_PERMISSIONS_RABBITMQ_URL", ""},
                 {"OPERATION_PERMISSIONS_RABBITMQ_USER", ""},
                 {"OPERATION_PERMISSIONS_RABBITMQ_PASSWORD", ""},
                 {"OPERATION_PERMISSIONS_RABBITMQ_TLS_CA", ""}}) {
            auto previous = env[name];
            env[name] = value;
            bool rejected = false;
            try { load(); } catch (const std::invalid_argument&) { rejected = true; }
            if (!rejected) return 1;
            env[name] = previous;
        }
        // Permission consumer alone is a valid configuration: a deployment
        // may answer queries without publishing events.
        for (const auto& name : {"OPERATION_RABBITMQ_URL", "OPERATION_RABBITMQ_USER",
                 "OPERATION_RABBITMQ_PASSWORD", "OPERATION_RABBITMQ_TLS_CA"})
            env[name] = "";
        config = load();
        if (config.rabbitmq || !config.permissions_rabbitmq) return 1;
        // Catalog projection consumer: all four variables or none, independent
        // from the publisher and permissions consumer.
        if (config.catalog_rabbitmq) return 1;
        env["OPERATION_CATALOG_RABBITMQ_URL"] =
            "amqps://rabbitmq:5671/prometeo-operation-lab";
        {
            bool rejected = false;
            try { load(); } catch (const std::invalid_argument&) { rejected = true; }
            if (!rejected) return 1;
        }
        env["OPERATION_CATALOG_RABBITMQ_USER"] = "prometeo_operation_catalog";
        env["OPERATION_CATALOG_RABBITMQ_PASSWORD"] = "0123456789abcdef0123456789abcdef";
        env["OPERATION_CATALOG_RABBITMQ_TLS_CA"] = "/run/tls-rabbitmq/ca.crt";
        config = load();
        if (!config.catalog_rabbitmq ||
            config.catalog_rabbitmq->user != "prometeo_operation_catalog" ||
            config.catalog_rabbitmq->tls_ca != "/run/tls-rabbitmq/ca.crt") return 1;
        for (const auto& [name, value] : std::vector<std::pair<std::string, std::string>>{
                 {"OPERATION_CATALOG_RABBITMQ_URL", "amqp://rabbitmq:5671"},
                 {"OPERATION_CATALOG_RABBITMQ_URL", ""},
                 {"OPERATION_CATALOG_RABBITMQ_USER", ""},
                 {"OPERATION_CATALOG_RABBITMQ_PASSWORD", ""},
                 {"OPERATION_CATALOG_RABBITMQ_TLS_CA", ""}}) {
            auto previous = env[name];
            env[name] = value;
            bool rejected = false;
            try { load(); } catch (const std::invalid_argument&) { rejected = true; }
            if (!rejected) return 1;
            env[name] = previous;
        }
        std::cout << "config passed\n";
    } catch (const std::exception& e) { std::cerr << e.what() << '\n'; return 1; }
}
