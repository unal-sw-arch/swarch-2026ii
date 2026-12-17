#pragma once
#include "features/auth/domain.h"
#include "features/events/amqp_publisher.h"
namespace operation {
using Environment = std::function<std::string(const std::string&)>;
struct Config {
    std::string database_url, tls_cert_file, tls_key_file, public_key_file, key_id, issuer, public_origin;
    Timestamp dpop_max_age;
    std::optional<RabbitMqConfig> rabbitmq;
    // P5b-contract permission consumer. Independent from the event publisher:
    // the service consumes requests and publishes replies with another user.
    std::optional<RabbitMqConfig> permissions_rabbitmq;
    // Catalog projection consumer. Independent from both other AMQP users.
    std::optional<RabbitMqConfig> catalog_rabbitmq;
};
Config load_config(const Environment& env);
std::string read_file(const std::string& path);
}  // namespace operation
