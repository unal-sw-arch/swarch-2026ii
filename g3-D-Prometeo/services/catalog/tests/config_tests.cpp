#include "config.h"
#include <map>
#include <iostream>
using namespace catalog;
int main() {
    try {
        std::map<std::string,std::string> env{
            {"CATALOG_DATABASE_URL","host=db dbname=prometeo_catalog sslmode=verify-full sslrootcert=/ca"},
            {"CATALOG_TLS_CERT_FILE","/cert"}, {"CATALOG_TLS_KEY_FILE","/key"},
            {"JWT_PUBLIC_KEY_FILE","/public"}, {"JWT_KEY_ID","test"}, {"JWT_ISSUER","issuer"},
            {"PUBLIC_API_ORIGIN","https://example.test"}};
        auto load = [&] { return load_config([&](const std::string& name) { return env[name]; }); };
        auto config = load();
        if (config.dpop_max_age != 60 || config.public_key_file != "/public") return 1;
        if (config.rabbitmq) return 1;
        env["CATALOG_RABBITMQ_URL"] = "amqps://rabbitmq:5671/prometeo-operation-lab";
        env["CATALOG_RABBITMQ_USER"] = "prometeo_catalog_publisher";
        env["CATALOG_RABBITMQ_PASSWORD"] = "0123456789abcdef0123456789abcdef";
        env["CATALOG_RABBITMQ_TLS_CA"] = "/run/tls/ca.crt";
        config = load();
        if (!config.rabbitmq || config.rabbitmq->tls_ca != "/run/tls/ca.crt") return 1;
        for (const auto& [name, value] : std::map<std::string,std::string>{
                 {"PUBLIC_API_ORIGIN","http://example.test"}, {"DPOP_MAX_AGE_SECONDS","0"},
                 {"CATALOG_DATABASE_URL","host=db dbname=prometeo_catalog sslmode=require"},
                 {"CATALOG_RABBITMQ_URL","amqp://rabbitmq:5671/prometeo-operation-lab"},
                 {"CATALOG_RABBITMQ_TLS_CA",""},
                 {"JWT_PUBLIC_KEY_FILE",""}}) {
            auto previous = env[name]; env[name] = value;
            bool rejected = false;
            try { load(); } catch (const std::invalid_argument&) { rejected = true; }
            if (!rejected) return 1;
            env[name] = previous;
        }
        env["CATALOG_RABBITMQ_URL"] = "amqps://user:other@rabbitmq:5671/prometeo-operation-lab";
        bool mismatched = false;
        try { load(); } catch (const std::invalid_argument&) { mismatched = true; }
        if (!mismatched) return 1;
        std::cout << "config passed\n";
    } catch (const std::exception& e) { std::cerr << e.what() << '\n'; return 1; }
}
