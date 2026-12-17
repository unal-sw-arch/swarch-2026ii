#include "config.h"
#include "features/halls/repository.h"
#include <charconv>
#include <fstream>
#include <regex>
#include <sstream>
namespace operation {
namespace {
std::string required(const Environment& env, const std::string& name) {
    auto value = env(name);
    if (value.empty() || value.find_first_of("\r\n") != std::string::npos || value.find('\0') != std::string::npos)
        throw std::invalid_argument("missing or invalid configuration");
    return value;
}
void require_origin(const std::string& value) {
    static const std::regex pattern(R"(^https://([A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?|\[[0-9A-Fa-f:]+\])(:([0-9]{1,5}))?$)");
    std::smatch match;
    if (!std::regex_match(value, match, pattern)) throw std::invalid_argument("invalid PUBLIC_API_ORIGIN");
    if (match[4].matched) {
        auto port = std::stoi(match[4].str());
        if (port < 1 || port > 65535) throw std::invalid_argument("invalid PUBLIC_API_ORIGIN");
    }
}
}  // namespace
Config load_config(const Environment& env) {
    Config config{required(env, "OPERATION_DATABASE_URL"), required(env, "OPERATION_TLS_CERT_FILE"),
        required(env, "OPERATION_TLS_KEY_FILE"), required(env, "JWT_PUBLIC_KEY_FILE"),
        required(env, "JWT_KEY_ID"), required(env, "JWT_ISSUER"), required(env, "PUBLIC_API_ORIGIN"), 60,
        std::nullopt, std::nullopt, std::nullopt};
    require_origin(config.public_origin);
    require_verified_database(config.database_url);
    if (!env("OPERATION_RABBITMQ_URL").empty() || !env("OPERATION_RABBITMQ_USER").empty() ||
        !env("OPERATION_RABBITMQ_PASSWORD").empty() || !env("OPERATION_RABBITMQ_TLS_CA").empty()) {
        config.rabbitmq = RabbitMqConfig{
            required(env, "OPERATION_RABBITMQ_URL"), required(env, "OPERATION_RABBITMQ_USER"),
            required(env, "OPERATION_RABBITMQ_PASSWORD"), required(env, "OPERATION_RABBITMQ_TLS_CA")};
        validate_rabbitmq_config(*config.rabbitmq);
    }
    if (!env("OPERATION_PERMISSIONS_RABBITMQ_URL").empty() ||
        !env("OPERATION_PERMISSIONS_RABBITMQ_USER").empty() ||
        !env("OPERATION_PERMISSIONS_RABBITMQ_PASSWORD").empty() ||
        !env("OPERATION_PERMISSIONS_RABBITMQ_TLS_CA").empty()) {
        config.permissions_rabbitmq = RabbitMqConfig{
            required(env, "OPERATION_PERMISSIONS_RABBITMQ_URL"),
            required(env, "OPERATION_PERMISSIONS_RABBITMQ_USER"),
            required(env, "OPERATION_PERMISSIONS_RABBITMQ_PASSWORD"),
            required(env, "OPERATION_PERMISSIONS_RABBITMQ_TLS_CA")};
        validate_rabbitmq_config(*config.permissions_rabbitmq);
    }
    if (!env("OPERATION_CATALOG_RABBITMQ_URL").empty() ||
        !env("OPERATION_CATALOG_RABBITMQ_USER").empty() ||
        !env("OPERATION_CATALOG_RABBITMQ_PASSWORD").empty() ||
        !env("OPERATION_CATALOG_RABBITMQ_TLS_CA").empty()) {
        config.catalog_rabbitmq = RabbitMqConfig{
            required(env, "OPERATION_CATALOG_RABBITMQ_URL"),
            required(env, "OPERATION_CATALOG_RABBITMQ_USER"),
            required(env, "OPERATION_CATALOG_RABBITMQ_PASSWORD"),
            required(env, "OPERATION_CATALOG_RABBITMQ_TLS_CA")};
        validate_rabbitmq_config(*config.catalog_rabbitmq);
    }
    auto age = env("DPOP_MAX_AGE_SECONDS");
    if (!age.empty()) {
        auto [end, error] = std::from_chars(age.data(), age.data() + age.size(), config.dpop_max_age);
        if (error != std::errc{} || end != age.data() + age.size() ||
            config.dpop_max_age < 1 || config.dpop_max_age > 3600)
            throw std::invalid_argument("invalid DPOP_MAX_AGE_SECONDS");
    }
    return config;
}
std::string read_file(const std::string& path) {
    std::ifstream stream(path, std::ios::binary);
    if (!stream) throw std::invalid_argument("unreadable configured file");
    std::ostringstream content;
    content << stream.rdbuf();
    if (content.str().empty()) throw std::invalid_argument("empty configured file");
    return content.str();
}
}  // namespace operation
