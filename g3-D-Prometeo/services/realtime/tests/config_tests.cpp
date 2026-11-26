#include "config.h"
#include <filesystem>
#include <fstream>
#include <iostream>
#include <map>
#include <unistd.h>

using namespace realtime;

namespace {
using Values = std::map<std::string, std::string>;
Values minimal() {
    return {{"REALTIME_TLS_CERT_FILE", "cert.pem"},
        {"REALTIME_TLS_KEY_FILE", "key.pem"},
        {"REALTIME_JWT_PUBLIC_KEY_FILE", "jwt.pem"},
        {"REALTIME_JWT_KEY_ID", "test"},
        {"REALTIME_JWT_ISSUER", "issuer"},
        {"REALTIME_PUBLIC_ORIGIN", "wss://localhost:8443"}};
}
Config load(Values values) {
    return load_config([&](const std::string& name) {
        auto found = values.find(name);
        return found == values.end() ? std::string{} : found->second;
    });
}
void check(bool ok, const char* message) {
    if (!ok) throw std::runtime_error(message);
}
void reject(Values values, const char* message) {
    try {
        (void)load(std::move(values));
    } catch (const std::invalid_argument&) {
        return;
    }
    throw std::runtime_error(message);
}
}

int main() {
    try {
        auto config = load(minimal());
        check(config.listen_address == "0.0.0.0" && config.listen_port == 8080 &&
              config.dpop_max_age == 60 && config.replay_margin == 60 &&
              !config.rabbitmq && !config.operation_rabbitmq, "defaults");

        auto values = minimal();
        values["REALTIME_LISTEN_ADDRESS"] = "127.0.0.1";
        values["REALTIME_LISTEN_PORT"] = "9443";
        values["REALTIME_DPOP_MAX_AGE_SECONDS"] = "120";
        values["REALTIME_REPLAY_MARGIN_SECONDS"] = "30";
        values["REALTIME_RABBITMQ_URL"] = "amqps://rabbitmq:5671/prometeo-p2b-lab";
        values["REALTIME_RABBITMQ_USER"] = "prometeo_p2b_client";
        values["REALTIME_RABBITMQ_PASSWORD"] = "secret";
        values["REALTIME_RABBITMQ_TLS_CA"] = "ca.pem";
        values["REALTIME_OPERATION_RABBITMQ_URL"] =
            "amqps://rabbitmq:5671/prometeo-operation-lab";
        values["REALTIME_OPERATION_RABBITMQ_USER"] = "prometeo_operation_realtime";
        values["REALTIME_OPERATION_RABBITMQ_PASSWORD"] = "operation-secret";
        values["REALTIME_OPERATION_RABBITMQ_TLS_CA"] = "ca.pem";
        config = load(values);
        check(config.listen_address == "127.0.0.1" && config.listen_port == 9443 &&
              config.dpop_max_age == 120 && config.replay_margin == 30 &&
              config.rabbitmq && config.rabbitmq->user == "prometeo_p2b_client" &&
              config.operation_rabbitmq &&
              config.operation_rabbitmq->user == "prometeo_operation_realtime",
              "explicit values");

        for (const auto* name : {"REALTIME_TLS_CERT_FILE", "REALTIME_TLS_KEY_FILE",
                 "REALTIME_JWT_PUBLIC_KEY_FILE", "REALTIME_JWT_KEY_ID",
                 "REALTIME_JWT_ISSUER", "REALTIME_PUBLIC_ORIGIN"}) {
            auto missing = minimal();
            missing.erase(name);
            reject(missing, "missing required variable must fail");
        }

        for (const auto* origin : {"https://localhost:8443", "wss://localhost:8443/",
                 "wss://localhost:8443/path", "wss://", "wss://localhost:8443?x",
                 "wss://localhost:70000", "wss://localhost:abc", "wss://local host:8443"}) {
            auto bad = minimal();
            bad["REALTIME_PUBLIC_ORIGIN"] = origin;
            reject(bad, "invalid origin must fail");
        }

        for (const auto* port : {"0", "65536", "abc", "-1", "8080x"}) {
            auto bad = minimal();
            bad["REALTIME_LISTEN_PORT"] = port;
            reject(bad, "invalid port must fail");
        }
        for (const auto* age : {"0", "3601", "abc", "-1"}) {
            auto bad = minimal();
            bad["REALTIME_DPOP_MAX_AGE_SECONDS"] = age;
            reject(bad, "invalid proof age must fail");
        }
        for (const auto* margin : {"3601", "abc", "-1"}) {
            auto bad = minimal();
            bad["REALTIME_REPLAY_MARGIN_SECONDS"] = margin;
            reject(bad, "invalid replay margin must fail");
        }

        auto partial = minimal();
        partial["REALTIME_RABBITMQ_URL"] = "amqps://rabbitmq:5671/vhost";
        reject(partial, "partial AMQP configuration must fail");

        auto insecure = minimal();
        insecure["REALTIME_RABBITMQ_URL"] = "amqp://rabbitmq:5672/vhost";
        insecure["REALTIME_RABBITMQ_USER"] = "user";
        insecure["REALTIME_RABBITMQ_PASSWORD"] = "secret";
        insecure["REALTIME_RABBITMQ_TLS_CA"] = "ca.pem";
        reject(insecure, "non-TLS AMQP URL must fail");

        auto conflict = minimal();
        conflict["REALTIME_RABBITMQ_URL"] = "amqps://other:secret@rabbitmq:5671/vhost";
        conflict["REALTIME_RABBITMQ_USER"] = "user";
        conflict["REALTIME_RABBITMQ_PASSWORD"] = "secret";
        conflict["REALTIME_RABBITMQ_TLS_CA"] = "ca.pem";
        reject(conflict, "conflicting AMQP credentials must fail");

        auto operation_partial = minimal();
        operation_partial["REALTIME_OPERATION_RABBITMQ_URL"] =
            "amqps://rabbitmq:5671/prometeo-operation-lab";
        reject(operation_partial, "partial operation AMQP configuration must fail");

        auto operation_insecure = minimal();
        operation_insecure["REALTIME_OPERATION_RABBITMQ_URL"] =
            "amqp://rabbitmq:5672/prometeo-operation-lab";
        operation_insecure["REALTIME_OPERATION_RABBITMQ_USER"] = "user";
        operation_insecure["REALTIME_OPERATION_RABBITMQ_PASSWORD"] = "secret";
        operation_insecure["REALTIME_OPERATION_RABBITMQ_TLS_CA"] = "ca.pem";
        reject(operation_insecure, "non-TLS operation AMQP URL must fail");

        auto operation_conflict = minimal();
        operation_conflict["REALTIME_OPERATION_RABBITMQ_URL"] =
            "amqps://other:secret@rabbitmq:5671/prometeo-operation-lab";
        operation_conflict["REALTIME_OPERATION_RABBITMQ_USER"] = "user";
        operation_conflict["REALTIME_OPERATION_RABBITMQ_PASSWORD"] = "secret";
        operation_conflict["REALTIME_OPERATION_RABBITMQ_TLS_CA"] = "ca.pem";
        reject(operation_conflict, "conflicting operation AMQP credentials must fail");

        auto identity_only = minimal();
        identity_only["REALTIME_RABBITMQ_URL"] = "amqps://rabbitmq:5671/prometeo-p2b-lab";
        identity_only["REALTIME_RABBITMQ_USER"] = "prometeo_p2b_client";
        identity_only["REALTIME_RABBITMQ_PASSWORD"] = "secret";
        identity_only["REALTIME_RABBITMQ_TLS_CA"] = "ca.pem";
        config = load(identity_only);
        check(config.rabbitmq && !config.operation_rabbitmq,
            "identity/revocation AMQP can be enabled alone");

        auto operation_only = minimal();
        operation_only["REALTIME_OPERATION_RABBITMQ_URL"] =
            "amqps://rabbitmq:5671/prometeo-operation-lab";
        operation_only["REALTIME_OPERATION_RABBITMQ_USER"] =
            "prometeo_operation_realtime";
        operation_only["REALTIME_OPERATION_RABBITMQ_PASSWORD"] = "secret";
        operation_only["REALTIME_OPERATION_RABBITMQ_TLS_CA"] = "ca.pem";
        config = load(operation_only);
        check(!config.rabbitmq && config.operation_rabbitmq,
            "operation AMQP group can be parsed independently");

        auto directory = "/tmp/realtime-config-" + std::to_string(getpid());
        std::filesystem::create_directories(directory);
        auto empty = directory + "/empty";
        std::ofstream(empty).close();
        try {
            (void)read_file(empty);
            throw std::runtime_error("empty file must fail");
        } catch (const std::invalid_argument&) {
        }
        std::filesystem::remove_all(directory);

        std::cout << "config passed\n";
    } catch (const std::exception& error) {
        std::cerr << error.what() << '\n';
        return 1;
    }
}
