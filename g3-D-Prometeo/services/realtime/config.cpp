#include "config.h"
#include <charconv>
#include <fstream>
#include <regex>
#include <sstream>
#include <stdexcept>

namespace realtime {
namespace {
std::string required(const Environment& env, const std::string& name) {
    auto value = env(name);
    if (value.empty() || value.find_first_of("\r\n") != std::string::npos ||
        value.find('\0') != std::string::npos)
        throw std::invalid_argument("missing or invalid " + name);
    return value;
}

void require_origin(const std::string& value) {
    static const std::regex pattern(
        R"(^wss://([A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?|\[[0-9A-Fa-f:]+\])(:([0-9]{1,5}))?$)");
    std::smatch match;
    if (!std::regex_match(value, match, pattern))
        throw std::invalid_argument("invalid REALTIME_PUBLIC_ORIGIN");
    if (match[4].matched) {
        auto port = std::stoi(match[4].str());
        if (port < 1 || port > 65535)
            throw std::invalid_argument("invalid REALTIME_PUBLIC_ORIGIN port");
    }
}

std::optional<RabbitMqConfig> optional_rabbitmq(const Environment& environment,
    const std::string& prefix) {
    const auto url = environment(prefix + "_URL");
    const auto user = environment(prefix + "_USER");
    const auto password = environment(prefix + "_PASSWORD");
    const auto ca = environment(prefix + "_TLS_CA");
    if (url.empty() && user.empty() && password.empty() && ca.empty())
        return std::nullopt;
    RabbitMqConfig config{
        required(environment, prefix + "_URL"),
        required(environment, prefix + "_USER"),
        required(environment, prefix + "_PASSWORD"),
        required(environment, prefix + "_TLS_CA")};
    validate_rabbitmq_config(config);
    return config;
}

Timestamp number(const std::string& value, Timestamp minimum, Timestamp maximum,
    const char* name) {
    Timestamp result = 0;
    auto [end, error] = std::from_chars(value.data(), value.data() + value.size(), result);
    if (error != std::errc{} || end != value.data() + value.size() ||
        result < minimum || result > maximum)
        throw std::invalid_argument(std::string("invalid ") + name);
    return result;
}
}

Config load_config(const Environment& environment) {
    Config config;
    config.tls_cert_file = required(environment, "REALTIME_TLS_CERT_FILE");
    config.tls_key_file = required(environment, "REALTIME_TLS_KEY_FILE");
    config.jwt_public_key_file = required(environment, "REALTIME_JWT_PUBLIC_KEY_FILE");
    config.key_id = required(environment, "REALTIME_JWT_KEY_ID");
    config.issuer = required(environment, "REALTIME_JWT_ISSUER");
    config.ws_origin = required(environment, "REALTIME_PUBLIC_ORIGIN");
    require_origin(config.ws_origin);

    auto address = environment("REALTIME_LISTEN_ADDRESS");
    if (!address.empty()) {
        if (address.find_first_of("\r\n") != std::string::npos ||
            address.find('\0') != std::string::npos)
            throw std::invalid_argument("invalid REALTIME_LISTEN_ADDRESS");
        config.listen_address = address;
    }
    auto port = environment("REALTIME_LISTEN_PORT");
    if (!port.empty()) {
        auto value = number(port, 1, 65535, "REALTIME_LISTEN_PORT");
        config.listen_port = static_cast<std::uint16_t>(value);
    }
    auto age = environment("REALTIME_DPOP_MAX_AGE_SECONDS");
    if (!age.empty())
        config.dpop_max_age = number(age, 1, 3600, "REALTIME_DPOP_MAX_AGE_SECONDS");
    auto margin = environment("REALTIME_REPLAY_MARGIN_SECONDS");
    if (!margin.empty())
        config.replay_margin = number(margin, 0, 3600, "REALTIME_REPLAY_MARGIN_SECONDS");

    config.rabbitmq = optional_rabbitmq(environment, "REALTIME_RABBITMQ");
    config.operation_rabbitmq =
        optional_rabbitmq(environment, "REALTIME_OPERATION_RABBITMQ");
    return config;
}

std::string read_file(const std::string& path) {
    std::ifstream stream(path, std::ios::binary);
    if (!stream) throw std::invalid_argument("unreadable configured file");
    std::ostringstream contents;
    contents << stream.rdbuf();
    if (contents.str().empty()) throw std::invalid_argument("empty configured file");
    return contents.str();
}
}
