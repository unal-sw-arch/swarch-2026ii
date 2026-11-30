#pragma once
#include "features/auth/domain.h"
#include "features/catalog/amqp_product_transport.h"
#include <optional>
namespace catalog {
using Environment = std::function<std::string(const std::string&)>;
struct Config {
    std::string database_url, tls_cert_file, tls_key_file, public_key_file, key_id, issuer, public_origin;
    Timestamp dpop_max_age;
    // CATALOG_RABBITMQ_*: todas o nada. Sin ellas el servicio funciona igual y
    // no publica eventos.
    std::optional<RabbitMqConfig> rabbitmq = std::nullopt;
};
Config load_config(const Environment& env);
std::string read_file(const std::string& path);
}
