#pragma once
#include "features/auth/domain.h"
#include "features/identity/amqp_client.h"
#include <cstdint>
#include <functional>
#include <optional>
#include <string>

namespace realtime {
using Environment = std::function<std::string(const std::string&)>;
struct Config {
    std::string tls_cert_file;
    std::string tls_key_file;
    std::string jwt_public_key_file;
    std::string key_id;
    std::string issuer;
    std::string ws_origin;
    std::string listen_address = "0.0.0.0";
    std::uint16_t listen_port = 8080;
    Timestamp dpop_max_age = 60;
    Timestamp replay_margin = 60;
    std::optional<RabbitMqConfig> rabbitmq;
};
Config load_config(const Environment& environment);
std::string read_file(const std::string& path);
}
