#pragma once
#include "features/auth/domain.h"
#include <functional>
#include <optional>
#include <string>
namespace reports {
using Environment = std::function<std::string(const std::string&)>;
struct RabbitMqConfig {
    std::string url, user, password, tls_ca;
};
// Validation has no network side effects and never includes credentials.
void validate_rabbitmq_config(const RabbitMqConfig& config);
struct Config {
    std::string mongo_url, mongo_database, tls_cert_file, tls_key_file,
        public_key_file, key_id, issuer, public_origin;
    Timestamp dpop_max_age = 60;
    // REPORTS_RABBITMQ_*: all or nothing. Without them HTTP reads still work.
    std::optional<RabbitMqConfig> rabbitmq = std::nullopt;
};
Config load_config(const Environment& env);
std::string read_file(const std::string& path);
}
