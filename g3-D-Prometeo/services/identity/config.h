#pragma once
#include "features/auth/domain.h"
#include "features/sessions/amqp_transport.h"
#include <functional>
namespace identity {
using Environment = std::function<std::string(const std::string&)>;
struct Config {
    std::string database_url;
    std::string tls_cert_file;
    std::string tls_key_file;
    std::string private_key_file;
    std::string key_id;
    std::string issuer;
    std::string public_origin;
    Timestamp dpop_max_age;
    std::optional<RabbitMqConfig> rabbitmq;
};
Config load_config(const Environment& environment);
std::string read_file(const std::string& path);
}
