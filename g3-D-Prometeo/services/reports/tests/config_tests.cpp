#include "config.h"
#include <iostream>
#include <map>
#include <stdexcept>
using namespace reports;
void check(bool condition) {
    if (!condition) throw std::runtime_error("assertion failed");
}
std::map<std::string, std::string> base_environment() {
    return {
        {"REPORTS_MONGO_URL",
         "mongodb://user:0123456789abcdef0123456789abcdef@mongo:27017/"
         "prometeo_reports?authSource=prometeo_reports"},
        {"REPORTS_MONGO_DATABASE", "prometeo_reports"},
        {"REPORTS_TLS_CERT_FILE", "/run/tls/reports.crt"},
        {"REPORTS_TLS_KEY_FILE", "/run/tls/reports.key"},
        {"JWT_PUBLIC_KEY_FILE", "/run/secrets/jwt_public.pem"},
        {"JWT_KEY_ID", "kid"},
        {"JWT_ISSUER", "prometeo-identity"},
        {"PUBLIC_API_ORIGIN", "https://localhost:8443"},
        {"DPOP_MAX_AGE_SECONDS", "60"},
    };
}
Environment environment(std::map<std::string, std::string> values) {
    return [values](const std::string& name) {
        auto found = values.find(name);
        return found == values.end() ? std::string{} : found->second;
    };
}
template<class F> void rejects(F f) {
    try { f(); } catch (const std::invalid_argument&) { return; }
    throw std::runtime_error("accepted invalid configuration");
}
int main() {
    try {
        auto values = base_environment();
        auto config = load_config(environment(values));
        check(config.mongo_database == "prometeo_reports");
        check(config.public_origin == "https://localhost:8443");
        check(!config.rabbitmq.has_value());
        check(config.dpop_max_age == 60);

        values["REPORTS_RABBITMQ_URL"] =
            "amqps://prometeo_reports_consumer:secret@rabbitmq:5671/"
            "prometeo-operation-lab";
        values["REPORTS_RABBITMQ_USER"] = "prometeo_reports_consumer";
        values["REPORTS_RABBITMQ_PASSWORD"] = "secret";
        values["REPORTS_RABBITMQ_TLS_CA"] = "/run/tls-rabbitmq/ca.crt";
        config = load_config(environment(values));
        check(config.rabbitmq.has_value());
        check(config.rabbitmq->user == "prometeo_reports_consumer");

        auto missing = base_environment();
        missing.erase("REPORTS_MONGO_URL");
        rejects([&] { load_config(environment(missing)); });
        auto bad_origin = base_environment();
        bad_origin["PUBLIC_API_ORIGIN"] = "https://localhost:8443/path";
        rejects([&] { load_config(environment(bad_origin)); });
        for (const auto& url : {
                 "mongodb://mongo:27017/prometeo_reports",
                 "http://user:pass@mongo:27017/prometeo_reports",
                 "mongodb://user:pass@mongo:27017/prometeo reports"}) {
            auto bad_mongo = base_environment();
            bad_mongo["REPORTS_MONGO_URL"] = url;
            rejects([&] { load_config(environment(bad_mongo)); });
        }
        auto bad_age = base_environment();
        bad_age["DPOP_MAX_AGE_SECONDS"] = "0";
        rejects([&] { load_config(environment(bad_age)); });
        auto partial_rabbit = base_environment();
        partial_rabbit["REPORTS_RABBITMQ_URL"] =
            "amqps://rabbitmq:5671/prometeo-operation-lab";
        rejects([&] { load_config(environment(partial_rabbit)); });
        auto plain = base_environment();
        plain["REPORTS_RABBITMQ_URL"] =
            "amqp://user:pass@rabbitmq:5671/prometeo-operation-lab";
        plain["REPORTS_RABBITMQ_USER"] = "user";
        plain["REPORTS_RABBITMQ_PASSWORD"] = "pass";
        plain["REPORTS_RABBITMQ_TLS_CA"] = "/ca.crt";
        rejects([&] { load_config(environment(plain)); });

        RabbitMqConfig conflict{"amqps://other:secret@rabbitmq:5671/vhost",
                                "user", "pass", "/ca.crt"};
        rejects([&] { validate_rabbitmq_config(conflict); });
        std::cout << "config passed\n";
    } catch (const std::exception& error) {
        std::cerr << error.what() << '\n';
        return 1;
    }
}
