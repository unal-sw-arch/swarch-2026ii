#include "features/auth/postgres_repository.h"
#include <cstdlib>
#include <future>
#include <iostream>
#include <openssl/rand.h>
using namespace identity;
int main() {
    const char* url = std::getenv("IDENTITY_TEST_DATABASE_URL");
    const char* opt_in = std::getenv("IDENTITY_ALLOW_DATABASE_TESTS");
    if (!url || !opt_in || std::string(opt_in) != "1") {
        std::cout << "PENDING PostgreSQL integration: isolated migrated TLS database and explicit opt-in required\n";
        return 77;
    }
    try {
        require_verified_database(url);
        PostgresRepository first(url), second(url);
        if (!first.healthy()) throw std::runtime_error("database health");
        unsigned char random[16];
        if (RAND_bytes(random, sizeof(random)) != 1) throw std::runtime_error("random test id");
        constexpr char hex[] = "0123456789abcdef";
        std::string id = "identity-integration-";
        for (auto byte : random) { id += hex[byte >> 4]; id += hex[byte & 15]; }
        auto now = std::time(nullptr);
        ValidatedProof proof{id, id, now + 61};
        auto a = std::async(std::launch::async, [&] { return first.consume(proof, now); });
        auto b = std::async(std::launch::async, [&] { return second.consume(proof, now); });
        if (static_cast<int>(a.get()) + static_cast<int>(b.get()) != 1)
            throw std::runtime_error("atomic concurrent replay conflict");
        PostgresRepository reopened(url);
        if (reopened.consume(proof, now)) throw std::runtime_error("replay persistence across connections");
        // An expired record may be reused, never a still-valid proof.
        ValidatedProof expired{id, id + "-expired", now - 1};
        if (!first.consume(expired, now)) throw std::runtime_error("expired setup");
        expired.expires_at = now + 61;
        if (!second.consume(expired, now)) throw std::runtime_error("expired row purge");
        std::cout << "PASS PostgreSQL atomic replay/persistence/purge/TLS\n";
    } catch (const std::exception&) {
        std::cerr << "FAIL PostgreSQL integration (details redacted)\n";
        return 1;
    }
}
