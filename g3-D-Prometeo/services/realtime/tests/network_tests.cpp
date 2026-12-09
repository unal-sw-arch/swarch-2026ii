#include "fixtures.h"
#include "features/auth/authenticator.h"
#include "features/operation/event_consumer.h"
#include "features/subscriptions/hub.h"
#include "features/subscriptions/maintenance.h"
#include "features/subscriptions/permissions.h"
#include "features/ws/ws_controller.h"
#include <drogon/drogon.h>
#include <openssl/err.h>
#include <openssl/pem.h>
#include <openssl/rand.h>
#include <openssl/ssl.h>
#include <openssl/x509v3.h>
#include <arpa/inet.h>
#include <sys/socket.h>
#include <unistd.h>
#include <chrono>
#include <condition_variable>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <mutex>
#include <thread>
#include <utility>
#include <vector>

using namespace realtime;

namespace {
void check(bool ok, const std::string& message) {
    if (!ok) throw std::runtime_error(message);
}

struct EphemeralCertificate {
    std::filesystem::path directory;
    std::string ca_file, cert_file, key_file;

    explicit EphemeralCertificate(std::uint16_t port) {
        directory = std::filesystem::temp_directory_path() /
            ("realtime-network-" + std::to_string(getpid()));
        std::filesystem::remove_all(directory);
        std::filesystem::create_directories(directory);
        ca_file = (directory / "ca.crt").string();
        cert_file = (directory / "server.crt").string();
        key_file = (directory / "server.key").string();

        std::unique_ptr<EVP_PKEY, decltype(&EVP_PKEY_free)> ca_key(key(true), EVP_PKEY_free);
        std::unique_ptr<EVP_PKEY, decltype(&EVP_PKEY_free)> server_key(key(true), EVP_PKEY_free);
        std::unique_ptr<X509, decltype(&X509_free)> ca(
            certificate(ca_key.get(), "Realtime Test CA", true), X509_free);
        std::unique_ptr<X509, decltype(&X509_free)> server(
            certificate(server_key.get(), "localhost", false, ca.get(), ca_key.get()), X509_free);
        write_cert(ca_file, ca.get());
        write_cert(cert_file, server.get());
        write_key(key_file, server_key.get());
        (void)port;
    }
    ~EphemeralCertificate() {
        std::error_code error;
        std::filesystem::remove_all(directory, error);
    }
    static EVP_PKEY* key(bool rsa) {
        std::unique_ptr<EVP_PKEY_CTX, decltype(&EVP_PKEY_CTX_free)> context(
            EVP_PKEY_CTX_new_id(rsa ? EVP_PKEY_RSA : EVP_PKEY_EC, nullptr), EVP_PKEY_CTX_free);
        check(context && EVP_PKEY_keygen_init(context.get()) == 1, "keygen");
        if (rsa) check(EVP_PKEY_CTX_set_rsa_keygen_bits(context.get(), 2048) == 1, "rsa bits");
        EVP_PKEY* result = nullptr;
        check(EVP_PKEY_keygen(context.get(), &result) == 1, "keygen result");
        return result;
    }
    static void extension(X509* certificate, X509* issuer, int nid, const char* value) {
        X509V3_CTX context;
        X509V3_set_ctx_nodb(&context);
        X509V3_set_ctx(&context, issuer, certificate, nullptr, nullptr, 0);
        X509_EXTENSION* extension = X509V3_EXT_conf_nid(nullptr, &context, nid, value);
        check(extension != nullptr, "certificate extension");
        check(X509_add_ext(certificate, extension, -1) == 1, "certificate add extension");
        X509_EXTENSION_free(extension);
    }
    static X509* certificate(EVP_PKEY* key, const char* common_name, bool ca,
        X509* issuer = nullptr, EVP_PKEY* issuer_key = nullptr) {
        X509* result = X509_new();
        check(result != nullptr, "x509");
        check(X509_set_version(result, 2) == 1, "x509 version");
        ASN1_INTEGER_set(X509_get_serialNumber(result), ca ? 1 : 2);
        X509_gmtime_adj(X509_get_notBefore(result), -60);
        X509_gmtime_adj(X509_get_notAfter(result), 3600);
        X509_NAME* subject = X509_get_subject_name(result);
        check(X509_NAME_add_entry_by_txt(subject, "CN", MBSTRING_ASC,
            reinterpret_cast<const unsigned char*>(common_name), -1, -1, 0) == 1, "x509 cn");
        auto* signer = issuer ? issuer : result;
        auto* signer_key = issuer_key ? issuer_key : key;
        check(X509_set_issuer_name(result, X509_get_subject_name(signer)) == 1, "x509 issuer");
        check(X509_set_pubkey(result, key) == 1, "x509 public key");
        if (ca) {
            extension(result, signer, NID_basic_constraints, "critical,CA:TRUE");
            extension(result, signer, NID_key_usage, "critical,keyCertSign,cRLSign");
        } else {
            extension(result, signer, NID_basic_constraints, "critical,CA:FALSE");
            extension(result, signer, NID_key_usage, "critical,digitalSignature,keyEncipherment");
            extension(result, signer, NID_ext_key_usage, "serverAuth");
            extension(result, signer, NID_subject_alt_name, "DNS:localhost,IP:127.0.0.1");
        }
        check(X509_sign(result, signer_key, EVP_sha256()) > 0, "x509 sign");
        return result;
    }
    static void write_cert(const std::string& path, X509* certificate) {
        std::unique_ptr<BIO, decltype(&BIO_free)> bio(BIO_new_file(path.c_str(), "w"), BIO_free);
        check(bio && PEM_write_bio_X509(bio.get(), certificate) == 1, "write certificate");
    }
    static void write_key(const std::string& path, EVP_PKEY* key) {
        std::unique_ptr<BIO, decltype(&BIO_free)> bio(BIO_new_file(path.c_str(), "w"), BIO_free);
        check(bio && PEM_write_bio_PrivateKey(bio.get(), key, nullptr, nullptr, 0, nullptr,
            nullptr) == 1, "write key");
    }
};

std::string websocket_key() {
    unsigned char bytes[16];
    check(RAND_bytes(bytes, sizeof(bytes)) == 1, "random websocket key");
    unsigned char encoded[32]{};
    auto size = EVP_EncodeBlock(encoded, bytes, sizeof(bytes));
    return {reinterpret_cast<char*>(encoded), static_cast<std::size_t>(size)};
}

struct Frame {
    int opcode = 0;
    std::string payload;
};

class WsClient {
public:
    WsClient(std::uint16_t port, const std::string& ca) {
        fd_ = socket(AF_INET, SOCK_STREAM, 0);
        check(fd_ >= 0, "socket");
        timeval timeout{5, 0};
        setsockopt(fd_, SOL_SOCKET, SO_RCVTIMEO, &timeout, sizeof(timeout));
        setsockopt(fd_, SOL_SOCKET, SO_SNDTIMEO, &timeout, sizeof(timeout));
        sockaddr_in address{};
        address.sin_family = AF_INET;
        address.sin_port = htons(port);
        inet_pton(AF_INET, "127.0.0.1", &address.sin_addr);
        check(connect(fd_, reinterpret_cast<sockaddr*>(&address), sizeof(address)) == 0, "connect");
        context_ = SSL_CTX_new(TLS_client_method());
        check(context_ != nullptr, "tls context");
        check(SSL_CTX_load_verify_locations(context_, ca.c_str(), nullptr) == 1, "tls CA");
        SSL_CTX_set_verify(context_, SSL_VERIFY_PEER, nullptr);
        ssl_ = SSL_new(context_);
        check(ssl_ != nullptr, "tls");
        check(SSL_set_fd(ssl_, fd_) == 1, "tls fd");
        check(SSL_set_tlsext_host_name(ssl_, "localhost") == 1, "tls sni");
        check(SSL_set1_host(ssl_, "localhost") == 1, "tls host");
        check(SSL_connect(ssl_) == 1 && SSL_get_verify_result(ssl_) == X509_V_OK, "tls verify");
    }
    ~WsClient() {
        if (ssl_) SSL_free(ssl_);
        if (context_) SSL_CTX_free(context_);
        if (fd_ >= 0) close(fd_);
    }
    void upgrade(std::uint16_t port, const std::string& authorization, const std::string& proof,
        const std::string& path = "/api/v1/realtime") {
        std::string request = "GET " + path + " HTTP/1.1\r\nHost: localhost:" +
            std::to_string(port) + "\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
            "Sec-WebSocket-Key: " + websocket_key() +
            "\r\nSec-WebSocket-Version: 13\r\n";
        if (!authorization.empty()) request += "Authorization: " + authorization + "\r\n";
        if (!proof.empty()) request += "DPoP: " + proof + "\r\n";
        request += "\r\n";
        write_all(request);
        auto headers = read_headers();
        check(headers.starts_with("HTTP/1.1 101"), "websocket upgrade rejected: " + headers);
    }
    void send_text(const std::string& payload) { send_frame(1, payload); }
    Frame read_frame() {
        auto header = read_exact(2);
        int opcode = static_cast<unsigned char>(header[0]) & 0x0f;
        std::uint64_t length = static_cast<unsigned char>(header[1]) & 0x7f;
        bool masked = (static_cast<unsigned char>(header[1]) & 0x80) != 0;
        if (length == 126) {
            auto bytes = read_exact(2);
            length = (static_cast<unsigned char>(bytes[0]) << 8) |
                static_cast<unsigned char>(bytes[1]);
        } else if (length == 127) {
            auto bytes = read_exact(8);
            length = 0;
            for (auto byte : bytes) length = (length << 8) | static_cast<unsigned char>(byte);
        }
        check(length <= 65536, "unexpected frame length");
        std::string mask;
        if (masked) mask = read_exact(4);
        auto payload = read_exact(static_cast<std::size_t>(length));
        if (masked)
            for (std::size_t i = 0; i < payload.size(); ++i)
                payload[i] = static_cast<char>(payload[i] ^ mask[i % 4]);
        return {opcode, payload};
    }
    Frame expect_message() {
        for (int attempts = 0; attempts < 4; ++attempts) {
            auto frame = read_frame();
            if (frame.opcode == 9) {
                send_frame(10, frame.payload);
                continue;
            }
            check(frame.opcode == 1, "expected text frame");
            return frame;
        }
        throw std::runtime_error("no text frame");
    }
    int expect_close() {
        for (int attempts = 0; attempts < 4; ++attempts) {
            auto frame = read_frame();
            if (frame.opcode == 9) {
                send_frame(10, frame.payload);
                continue;
            }
            check(frame.opcode == 8, "expected close frame");
            check(frame.payload.size() >= 2, "close frame without code");
            return (static_cast<unsigned char>(frame.payload[0]) << 8) |
                static_cast<unsigned char>(frame.payload[1]);
        }
        throw std::runtime_error("no close frame");
    }
private:
    void write_all(const std::string& data) {
        std::size_t offset = 0;
        while (offset < data.size()) {
            auto wrote = SSL_write(ssl_, data.data() + offset,
                static_cast<int>(data.size() - offset));
            check(wrote > 0, "tls write");
            offset += static_cast<std::size_t>(wrote);
        }
    }
    std::string read_exact(std::size_t size) {
        while (pending_.size() < size) {
            char buffer[4096];
            auto read = SSL_read(ssl_, buffer, sizeof(buffer));
            check(read > 0, "tls read");
            pending_.append(buffer, static_cast<std::size_t>(read));
        }
        auto result = pending_.substr(0, size);
        pending_.erase(0, size);
        return result;
    }
    std::string read_headers() {
        for (;;) {
            auto end = pending_.find("\r\n\r\n");
            if (end != std::string::npos) {
                auto headers = pending_.substr(0, end + 4);
                pending_.erase(0, end + 4);
                return headers;
            }
            char buffer[4096];
            auto read = SSL_read(ssl_, buffer, sizeof(buffer));
            check(read > 0, "tls headers");
            pending_.append(buffer, static_cast<std::size_t>(read));
        }
    }
    void send_frame(int opcode, const std::string& payload) {
        std::string frame;
        frame.push_back(static_cast<char>(0x80 | opcode));
        if (payload.size() < 126) {
            frame.push_back(static_cast<char>(0x80 | payload.size()));
        } else if (payload.size() <= 0xffff) {
            frame.push_back(static_cast<char>(0x80 | 126));
            frame.push_back(static_cast<char>((payload.size() >> 8) & 0xff));
            frame.push_back(static_cast<char>(payload.size() & 0xff));
        } else {
            throw std::runtime_error("test frame too large");
        }
        std::string mask(4, '\0');
        check(RAND_bytes(reinterpret_cast<unsigned char*>(mask.data()), 4) == 1, "mask");
        frame += mask;
        for (std::size_t i = 0; i < payload.size(); ++i)
            frame.push_back(static_cast<char>(payload[i] ^ mask[i % 4]));
        write_all(frame);
    }
    int fd_ = -1;
    SSL_CTX* context_ = nullptr;
    SSL* ssl_ = nullptr;
    std::string pending_;
};

bool listening(std::uint16_t port) {
    int fd = socket(AF_INET, SOCK_STREAM, 0);
    if (fd < 0) return false;
    sockaddr_in address{};
    address.sin_family = AF_INET;
    address.sin_port = htons(port);
    inet_pton(AF_INET, "127.0.0.1", &address.sin_addr);
    auto result = connect(fd, reinterpret_cast<sockaddr*>(&address), sizeof(address));
    close(fd);
    return result == 0;
}

std::uint16_t port() {
    if (const auto* value = std::getenv("REALTIME_NETWORK_PORT")) return std::stoi(value);
    return 18084;
}

HallPermission permission(const std::string& status, int hall, bool assigned, bool hidden,
    int layout, int permissions) {
    return HallPermission{"corr", status, hall, assigned, hidden, layout, permissions};
}

void expect_subscribed(const Frame& frame, int hall, int layout, int permissions) {
    auto value = strict_json(frame.payload);
    check(value["type"] == "subscribed" && value["hallId"] == hall &&
          value["layoutVersion"] == layout && value["permissionsVersion"] == permissions,
        "subscribed message: " + frame.payload);
}

void expect_unsubscribed(const Frame& frame, int hall) {
    auto value = strict_json(frame.payload);
    check(value["type"] == "unsubscribed" && value["hallId"] == hall,
        "unsubscribed message: " + frame.payload);
}

void expect_error(const Frame& frame, const char* code) {
    auto value = strict_json(frame.payload);
    check(value["type"] == "error" && value["error"] == code,
        "error message: " + frame.payload);
}

void expect_event(const Frame& frame, int hall) {
    auto value = strict_json(frame.payload);
    check(value["type"] == "event" && value["event"]["hallId"] == hall &&
          value["event"]["ordersVersion"] == 13,
        "event message: " + frame.payload);
}

Json::Value expect_order_event(const Frame& frame, const std::string& kind, int hall,
    int entity, int orders) {
    auto value = strict_json(frame.payload);
    check(value["type"] == "event" && value["event"]["hallId"] == hall &&
          value["event"]["kind"] == kind &&
          value["event"]["entityId"] == entity &&
          value["event"]["ordersVersion"] == orders &&
          value["event"]["fields"]["order"]["id"] == entity &&
          value["event"]["fields"]["order"]["hallId"] == hall &&
          value["event"]["fields"]["order"]["total"] == 7000,
        "order event message: " + frame.payload);
    return value;
}

OperationEvent event(int hall, const std::string& kind, std::optional<int> entity) {
    OperationEvent value;
    value.hall_id = hall;
    value.layout_version = 9;
    value.permissions_version = 6;
    value.orders_version = 13;
    value.kind = kind;
    value.entity_id = entity;
    value.occurred_at = "2026-11-25T20:00:00Z";
    return value;
}

struct FakePermission : PermissionClient {
    std::optional<HallPermission> value;
    std::vector<std::pair<int, int>> calls;
    std::mutex block_mutex;
    std::condition_variable block_condition;
    bool block = false;
    bool entered = false;
    bool released = false;

    std::optional<HallPermission> query(int user_id, int hall_id) override {
        if (block) {
            std::unique_lock lock(block_mutex);
            entered = true;
            block_condition.notify_all();
            block_condition.wait(lock, [this] { return released; });
        }
        calls.emplace_back(user_id, hall_id);
        return value;
    }
    void wait_entered() {
        std::unique_lock lock(block_mutex);
        block_condition.wait(lock, [this] { return entered; });
    }
    void release() {
        {
            std::unique_lock lock(block_mutex);
            released = true;
        }
        block_condition.notify_all();
    }
};

// Deterministic wait for consumer threads: blocks until the test releases it,
// so no real sleep is needed and the thread never spins. Shared state keeps the
// callable copyable, as std::function requires.
struct BlockingWaitState {
    std::mutex mutex;
    std::condition_variable condition;
    bool entered = false;
    bool released = false;
};

struct BlockingWait {
    std::shared_ptr<BlockingWaitState> state = std::make_shared<BlockingWaitState>();
    bool operator()(std::stop_token stop, std::chrono::milliseconds) {
        auto& shared = *state;
        std::unique_lock lock(shared.mutex);
        shared.entered = true;
        shared.condition.notify_all();
        shared.condition.wait(lock, [&shared, stop] {
            return shared.released || stop.stop_requested();
        });
        return !shared.released && !stop.stop_requested();
    }
    void wait_entered() {
        auto& shared = *state;
        std::unique_lock lock(shared.mutex);
        shared.condition.wait(lock, [&shared] { return shared.entered; });
    }
    void release() {
        {
            auto& shared = *state;
            std::unique_lock lock(shared.mutex);
            shared.released = true;
        }
        state->condition.notify_all();
    }
};

struct Server {
    Server(std::uint16_t listen_port, const EphemeralCertificate& certificate,
        fixture::Fixture& fixture, fixture::FakeStatus& status)
        : tokens(fixture.public_key(), "test", "issuer", [&] { return fixture.now; }),
          dpop([&] { return fixture.now; }, 60),
          replay([&] { return fixture.now; }, 60),
          authenticator(tokens, dpop, replay, status, "wss://localhost:" +
              std::to_string(listen_port), [&] { return fixture.now; }),
          hub([&fixture] { return fixture.now; }),
          maintenance(hub, permission, [&fixture] { return fixture.now; }),
          controller(std::make_shared<RealtimeController>(authenticator, permission, hub)) {
        drogon::app().setLogLevel(trantor::Logger::kError)
            .setThreadNum(2)
            .setIdleConnectionTimeout(10)
            .addListener("127.0.0.1", listen_port, true, certificate.cert_file,
                certificate.key_file, false)
            .registerController(controller);
        thread = std::thread([] { drogon::app().run(); });
        for (int attempt = 0; attempt < 100; ++attempt) {
            if (listening(listen_port)) return;
            std::this_thread::sleep_for(std::chrono::milliseconds(50));
        }
        throw std::runtime_error("realtime listener did not start");
    }
    ~Server() {
        // A blocked audit query must be able to finish before the maintenance
        // thread is joined, including on a test failure path.
        permission.release();
        drogon::app().quit();
        if (thread.joinable()) thread.join();
    }
    Tokens tokens;
    DpopVerifier dpop;
    ReplayGuard replay;
    Authenticator authenticator;
    FakePermission permission;
    SubscriptionHub hub;
    RealtimeMaintenance maintenance;
    std::shared_ptr<RealtimeController> controller;
    std::thread thread;
};
}

int main() {
    try {
        const auto listen_port = port();
        fixture::Fixture fixture;
        fixture.now = std::chrono::duration_cast<std::chrono::seconds>(
            std::chrono::system_clock::now().time_since_epoch()).count();
        fixture::FakeStatus status;
        fixture::TokenOptions options;
        options.iat = fixture.now;
        options.expires = fixture.now + 43200;
        options.sid = fixture.sid();
        status.value = fixture::active_session(fixture, options);
        if (status.value) status.value->expires_at = options.expires;
        EphemeralCertificate certificate(listen_port);
        Server server(listen_port, certificate, fixture, status);
        auto token = fixture.token(options);
        const auto origin = "wss://localhost:" + std::to_string(listen_port);
        auto proof_for = [&](const std::string& access_token, std::string jti) {
            fixture::ProofOptions proof_options;
            proof_options.iat = fixture.now;
            proof_options.jti = std::move(jti);
            proof_options.htu = origin + kWsPath;
            return fixture.proof(access_token, proof_options);
        };
        auto proof = [&](std::string jti, std::string htu) {
            fixture::ProofOptions proof_options;
            proof_options.iat = fixture.now;
            proof_options.jti = std::move(jti);
            proof_options.htu = std::move(htu);
            return fixture.proof(token, proof_options);
        };

        {
            WsClient client(listen_port, certificate.ca_file);
            client.upgrade(listen_port, "", "");
            check(client.expect_close() == 4401, "missing credentials must close 4401");
            std::cout << "network: missing credentials -> close 4401\n";
        }
        {
            WsClient client(listen_port, certificate.ca_file);
            client.upgrade(listen_port, "DPoP " + token,
                proof("net-invalid", "wss://attacker.test/api/v1/realtime"));
            check(client.expect_close() == 4401, "invalid proof must close 4401");
            std::cout << "network: invalid proof -> close 4401\n";
        }
        {
            WsClient client(listen_port, certificate.ca_file);
            client.upgrade(listen_port, "DPoP " + token,
                proof("net-query", origin + kWsPath),
                "/api/v1/realtime?token=not-accepted");
            check(client.expect_close() == 4401, "query credentials must close 4401");
            std::cout << "network: credentials in query string -> close 4401\n";
        }
        {
            WsClient client(listen_port, certificate.ca_file);
            client.upgrade(listen_port, "DPoP " + token,
                proof("net-ping", origin + kWsPath));
            client.send_text(R"({"type":"ping"})");
            auto pong = client.expect_message();
            check(pong.payload == R"({"type":"pong"})", "ping must return pong");
            client.send_text(R"({"type":"unknown"})");
            auto error = client.expect_message();
            check(error.payload == R"({"type":"error","error":"UNKNOWN_TYPE"})",
                "unknown message must return error");
            std::cout << "network: accepted handshake, ping -> pong, unknown -> error\n";
        }
        auto replay_proof = proof("net-replay", origin + kWsPath);
        {
            WsClient client(listen_port, certificate.ca_file);
            client.upgrade(listen_port, "DPoP " + token, replay_proof);
            client.send_text(R"({"type":"ping"})");
            check(client.expect_message().payload == R"({"type":"pong"})", "first replay handshake");
        }
        {
            WsClient client(listen_port, certificate.ca_file);
            client.upgrade(listen_port, "DPoP " + token, replay_proof);
            check(client.expect_close() == 4401, "replayed handshake must close 4401");
            std::cout << "network: replayed handshake -> close 4401\n";
        }
        // A consumer that cannot reach AMQP retries on its own thread and never
        // blocks WSS handshakes.
        {
            BlockingWait failing_wait;
            AmqpOperationEventSource failing(
                []() -> std::unique_ptr<ConsumerLink> {
                    throw std::runtime_error("broker unavailable");
                },
                "realtime.test.queue", [](OperationEvent) {}, failing_wait);
            failing.start();
            failing_wait.wait_entered();
            WsClient client(listen_port, certificate.ca_file);
            client.upgrade(listen_port, "DPoP " + token,
                proof_for(token, "net-failing-amqp"));
            client.send_text(R"({"type":"ping"})");
            check(client.expect_message().payload == R"({"type":"pong"})",
                "AMQP consumer failure must not block WSS handshakes");
            failing_wait.release();
            std::cout << "network: failing AMQP consumer does not block handshakes\n";
        }

        // Admin subscriptions still query for versions and ignore DENIED/hidden.
        server.permission.value = permission("DENIED", 1, false, true, 7, 3);
        {
            WsClient client(listen_port, certificate.ca_file);
            client.upgrade(listen_port, "DPoP " + token, proof_for(token, "net-sub-admin"));
            client.send_text(R"({"type":"subscribe","hallId":1})");
            expect_subscribed(client.expect_message(), 1, 7, 3);
            check(server.permission.calls.back() == std::make_pair(1, 1),
                "permission query uses session user and hall");
            server.hub.publish(event(1, "table.updated", 5));
            expect_event(client.expect_message(), 1);
            server.hub.publish(event(3, "table.updated", 5));
            client.send_text(R"({"type":"unsubscribe","hallId":1})");
            expect_unsubscribed(client.expect_message(), 1);
            client.send_text(R"({"type":"unsubscribe","hallId":1})");
            expect_unsubscribed(client.expect_message(), 1);
            client.send_text(R"({"type":"ping"})");
            check(client.expect_message().payload == R"({"type":"pong"})",
                "unsubscribe is idempotent and stops events");
            client.send_text(R"({"type":"subscribe","hallId":1})");
            expect_subscribed(client.expect_message(), 1, 7, 3);
            server.hub.publish(event(1, "hall.hidden", std::nullopt));
            expect_event(client.expect_message(), 1);
            server.hub.publish(event(1, "employee.removed", 1));
            expect_event(client.expect_message(), 1);
            server.hub.publish(event(1, "table.updated", 5));
            expect_event(client.expect_message(), 1);
            client.send_text(R"({"type":"ping"})");
            check(client.expect_message().payload == R"({"type":"pong"})",
                "admin keeps hidden and unassigned hall over WSS");
            std::cout << "network: subscribe/event/unsubscribe/hall.hidden\n";
        }
        // Revocation closes exactly the matching sid with 4401.
        {
            WsClient client(listen_port, certificate.ca_file);
            client.upgrade(listen_port, "DPoP " + token, proof_for(token, "net-revoke"));
            client.send_text(R"({"type":"subscribe","hallId":1})");
            expect_subscribed(client.expect_message(), 1, 7, 3);
            server.hub.revoke("not-the-sid");
            client.send_text(R"({"type":"ping"})");
            check(client.expect_message().payload == R"({"type":"pong"})",
                "revocation of another sid keeps the socket");
            server.hub.revoke(options.sid);
            check(client.expect_close() == 4401, "revocation closes 4401");
            std::cout << "network: revocation closes matching sid 4401\n";
        }

        fixture::TokenOptions waiter;
        waiter.aud = "operational";
        waiter.role = "waiter";
        waiter.username = "waiter";
        waiter.full_name = "Waiter";
        waiter.iat = fixture.now;
        waiter.expires = fixture.now + 43200;
        waiter.sid = base64url(std::string(32, '\x05'));
        status.value = fixture::active_session(fixture, waiter);
        if (status.value) status.value->expires_at = waiter.expires;
        auto waiter_token = fixture.token(waiter);

        // A real order.created frame reaches both subscribed admin and waiter
        // over WSS, preserving ordersVersion and the order projection.
        {
            server.permission.value = permission("AUTHORIZED", 8, true, false, 12, 5);
            status.by_sid[options.sid] = fixture::active_session(fixture, options);
            status.by_sid[options.sid].expires_at = options.expires;
            status.by_sid[waiter.sid] = fixture::active_session(fixture, waiter);
            status.by_sid[waiter.sid].expires_at = waiter.expires;
            WsClient admin(listen_port, certificate.ca_file);
            admin.upgrade(listen_port, "DPoP " + token,
                proof_for(token, "net-order-admin"));
            admin.send_text(R"({"type":"subscribe","hallId":8})");
            expect_subscribed(admin.expect_message(), 8, 12, 5);
            WsClient waiter_client(listen_port, certificate.ca_file);
            waiter_client.upgrade(listen_port, "DPoP " + waiter_token,
                proof_for(waiter_token, "net-order-waiter"));
            waiter_client.send_text(R"({"type":"subscribe","hallId":8})");
            expect_subscribed(waiter_client.expect_message(), 8, 12, 5);
            auto order_event = parse_operation_event(
                R"({"hallId":8,"layoutVersion":12,"permissionsVersion":5,"ordersVersion":21,"kind":"order.created","entityId":41,"fields":{"order":{"id":41,"hallId":8,"tableId":3,"external":false,"customerName":null,"status":"waiting","openedBy":9,"openedAt":"2026-11-26T12:00:00Z","closedAt":null,"items":[{"id":11,"productId":5,"name":"Cafe","unitValue":3500,"quantity":2,"deliveredQuantity":1}],"total":7000}},"occurredAt":"2026-11-26T12:00:01Z"})");
            server.hub.publish(order_event);
            (void)expect_order_event(admin.expect_message(), "order.created", 8, 41, 21);
            (void)expect_order_event(waiter_client.expect_message(), "order.created", 8, 41, 21);
            std::cout << "network: order.created reaches admin and waiter over WSS\n";
            auto payment_event = parse_operation_event(
                R"({"hallId":8,"layoutVersion":12,"permissionsVersion":5,"ordersVersion":22,"kind":"order.payment_added","entityId":41,"fields":{"order":{"id":41,"hallId":8,"tableId":3,"external":false,"customerName":null,"status":"waiting","openedBy":9,"openedAt":"2026-11-26T12:00:00Z","closedAt":null,"items":[{"id":11,"productId":5,"name":"Cafe","unitValue":3500,"quantity":2,"deliveredQuantity":1}],"total":7000,"totalPaid":3500,"remaining":3500,"payments":[{"id":7,"method":"cash","amount":3500,"createdBy":9,"createdAt":"2026-11-26T12:05:00Z"}]}},"occurredAt":"2026-11-26T12:05:01Z"})");
            server.hub.publish(payment_event);
            auto admin_payment = expect_order_event(
                admin.expect_message(), "order.payment_added", 8, 41, 22);
            auto waiter_payment = expect_order_event(
                waiter_client.expect_message(), "order.payment_added", 8, 41, 22);
            check(admin_payment["event"]["fields"]["order"]["totalPaid"] == 3500 &&
                  waiter_payment["event"]["fields"]["order"]["payments"][0]["amount"] == 3500,
                "payment event keeps the payment breakdown");
            std::cout << "network: order.payment_added reaches admin and waiter over WSS\n";
            status.by_sid.clear();
        }

        server.permission.value = permission("AUTHORIZED", 2, true, false, 11, 4);
        {
            WsClient client(listen_port, certificate.ca_file);
            client.upgrade(listen_port, "DPoP " + waiter_token,
                proof_for(waiter_token, "net-consumer-recovery"));
            client.send_text(R"({"type":"subscribe","hallId":2})");
            expect_subscribed(client.expect_message(), 2, 11, 4);
            server.hub.consumer_connected(false);
            expect_error(client.expect_message(), "PERMISSIONS_UNAVAILABLE");
            SubscriptionAuditor auditor(server.hub, server.permission);
            auditor.run_once();
            server.hub.publish(event(2, "table.updated", 5));
            client.send_text(R"({"type":"ping"})");
            check(client.expect_message().payload == R"({"type":"pong"})",
                "periodic success during outage does not resume protected sends");
            server.hub.consumer_connected(true);
            server.hub.publish(event(2, "table.updated", 5));
            client.send_text(R"({"type":"ping"})");
            check(client.expect_message().payload == R"({"type":"pong"})",
                "reconnected consumer waits for confirmed audit");
            auditor.run_once();
            server.hub.publish(event(2, "table.updated", 5));
            expect_event(client.expect_message(), 2);
            std::cout << "network: consumer outage blocks events until fresh RPC audit\n";
        }
        {
            WsClient client(listen_port, certificate.ca_file);
            client.upgrade(listen_port, "DPoP " + waiter_token,
                proof_for(waiter_token, "net-waiter-assigned"));
            client.send_text(R"({"type":"subscribe","hallId":2})");
            expect_subscribed(client.expect_message(), 2, 11, 4);
            server.hub.publish(event(2, "employee.removed", 1));
            expect_error(client.expect_message(), "HALL_FORBIDDEN");
            client.send_text(R"({"type":"ping"})");
            check(client.expect_message().payload == R"({"type":"pong"})",
                "employee.removed keeps the WSS open");
            std::cout << "network: waiter assigned subscribes, removal -> HALL_FORBIDDEN\n";
        }
        {
            WsClient client(listen_port, certificate.ca_file);
            client.upgrade(listen_port, "DPoP " + waiter_token,
                proof_for(waiter_token, "net-waiter-denied"));
            server.permission.value = permission("DENIED", 3, false, false, 0, 0);
            client.send_text(R"({"type":"subscribe","hallId":3})");
            expect_error(client.expect_message(), "HALL_FORBIDDEN");
            server.permission.value = permission("AUTHORIZED", 3, true, true, 1, 1);
            client.send_text(R"({"type":"subscribe","hallId":3})");
            expect_error(client.expect_message(), "HALL_FORBIDDEN");
            server.permission.value.reset();
            client.send_text(R"({"type":"subscribe","hallId":3})");
            expect_error(client.expect_message(), "UNAVAILABLE");
            client.send_text(R"({"type":"subscribe","hallId":0})");
            expect_error(client.expect_message(), "INVALID_MESSAGE");
            std::cout << "network: waiter denied/hidden/unavailable rejections\n";
        }
        // Periodic audit removes a subscription after a definitive denial.
        server.permission.value = permission("AUTHORIZED", 4, true, false, 2, 1);
        {
            WsClient client(listen_port, certificate.ca_file);
            client.upgrade(listen_port, "DPoP " + waiter_token,
                proof_for(waiter_token, "net-audit-removal"));
            client.send_text(R"({"type":"subscribe","hallId":4})");
            expect_subscribed(client.expect_message(), 4, 2, 1);
            server.permission.value = permission("AUTHORIZED", 4, true, true, 2, 1);
            fixture.now += 30;
            server.maintenance.tick();
            expect_error(client.expect_message(), "HALL_FORBIDDEN");
            bool still_subscribed = false;
            for (const auto& target : server.hub.audit_targets())
                if (target.hall_id == 4) still_subscribed = true;
            check(!still_subscribed, "periodic audit removes the subscription");
            server.hub.publish(event(4, "table.updated", 5));
            client.send_text(R"({"type":"ping"})");
            check(client.expect_message().payload == R"({"type":"pong"})",
                "removed subscription receives no event");
            std::cout << "network: periodic audit removes forbidden subscription\n";
        }
        // A failed permission query suspends event forwarding without removing
        // the subscription or closing the WSS.
        server.permission.value = permission("AUTHORIZED", 5, true, false, 3, 2);
        {
            WsClient client(listen_port, certificate.ca_file);
            client.upgrade(listen_port, "DPoP " + waiter_token,
                proof_for(waiter_token, "net-audit-suspend"));
            client.send_text(R"({"type":"subscribe","hallId":5})");
            expect_subscribed(client.expect_message(), 5, 3, 2);
            server.permission.value.reset();
            fixture.now += 30;
            server.maintenance.tick();
            expect_error(client.expect_message(), "PERMISSIONS_UNAVAILABLE");
            std::uint64_t connection_id = 0;
            for (const auto& target : server.hub.audit_targets())
                if (target.hall_id == 5) connection_id = target.connection_id;
            check(connection_id != 0, "failed permission query keeps the subscription");
            check(server.hub.is_suspended(connection_id, 5),
                "failed permission query suspends the subscription");
            client.send_text(R"({"type":"ping"})");
            check(client.expect_message().payload == R"({"type":"pong"})",
                "suspension does not close the WSS");

            server.permission.value = permission("AUTHORIZED", 5, true, false, 3, 2);
            fixture.now += 30;
            server.maintenance.tick();
            check(!server.hub.is_suspended(connection_id, 5),
                "authorized reply resumes the subscription");
            server.hub.publish(event(5, "table.updated", 5));
            expect_event(client.expect_message(), 5);
            std::cout << "network: failed audit query suspends, authorized resumes\n";
        }
        // The audit runs on the maintenance thread; a slow permission query does
        // not block a new handshake or ping.
        server.permission.value = permission("AUTHORIZED", 6, true, false, 4, 3);
        {
            WsClient subscriber(listen_port, certificate.ca_file);
            subscriber.upgrade(listen_port, "DPoP " + waiter_token,
                proof_for(waiter_token, "net-audit-slow"));
            subscriber.send_text(R"({"type":"subscribe","hallId":6})");
            expect_subscribed(subscriber.expect_message(), 6, 4, 3);
            server.permission.block = true;
            fixture.now += 30;
            std::thread audit_thread([&server] { server.maintenance.tick(); });
            struct JoinAudit {
                FakePermission& permission;
                std::thread& thread;
                ~JoinAudit() {
                    permission.release();
                    if (thread.joinable()) thread.join();
                }
            } join{server.permission, audit_thread};
            server.permission.wait_entered();
            {
                WsClient client(listen_port, certificate.ca_file);
                client.upgrade(listen_port, "DPoP " + waiter_token,
                    proof_for(waiter_token, "net-audit-nonblock"));
                client.send_text(R"({"type":"ping"})");
                check(client.expect_message().payload == R"({"type":"pong"})",
                    "slow audit must not block WSS handshakes");
            }
            server.permission.release();
            server.permission.block = false;
            join.thread.join();
            std::cout << "network: slow audit does not block WSS\n";
        }
        // Reaching `exp` closes the socket with 4401 and stops event delivery.
        status.value = fixture::active_session(fixture, options);
        if (status.value) status.value->expires_at = options.expires;
        {
            WsClient client(listen_port, certificate.ca_file);
            client.upgrade(listen_port, "DPoP " + token,
                proof_for(token, "net-jwt-expiry"));
            client.send_text(R"({"type":"ping"})");
            check(client.expect_message().payload == R"({"type":"pong"})",
                "connection is usable before exp");
            fixture.now = options.expires;
            server.maintenance.tick();
            check(client.expect_close() == 4401, "JWT exp closes the WSS with 4401");
            std::cout << "network: JWT exp -> close 4401\n";
        }
        std::cout << "network passed\n";
    } catch (const std::exception& error) {
        std::cerr << error.what() << '\n';
        return 1;
    }
}
