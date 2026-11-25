#include "config.h"
#include "features/auth/postgres_repository.h"
#include "worker_pool.h"
#include <future>
#include <iostream>
#include <map>
#include <stdexcept>
using namespace identity;
namespace {
void check(bool value) { if (!value) throw std::runtime_error("assertion"); }
template<class F> void rejects(F fn) {
    try { fn(); } catch (const std::invalid_argument&) { return; }
    throw std::runtime_error("accepted insecure configuration");
}
void configuration() {
    std::map<std::string, std::string> values{
        {"IDENTITY_DATABASE_URL", "host=postgres dbname=prometeo_identity sslmode=verify-full sslrootcert=/run/ca.crt"},
        {"IDENTITY_TLS_CERT_FILE", "/run/tls.crt"}, {"IDENTITY_TLS_KEY_FILE", "/run/tls.key"},
        {"JWT_PRIVATE_KEY_FILE", "/run/jwt.key"}, {"JWT_KEY_ID", "local-1"},
        {"JWT_ISSUER", "prometeo-local"}, {"PUBLIC_API_ORIGIN", "https://localhost:8443"}};
    auto env = [&](const std::string& name) { return values[name]; };
    auto config = load_config(env);
    check(config.public_origin == "https://localhost:8443" && config.dpop_max_age == 60);
    for (const std::string origin : {"http://localhost:8443", "https://localhost/", "https://user@host",
            "https://host/path", "https://host?x", "https://host#x", "https://host:0", "https://host:65536"}) {
        values["PUBLIC_API_ORIGIN"] = origin;
        rejects([&] { load_config(env); });
    }
    values["PUBLIC_API_ORIGIN"] = "https://[::1]:8443";
    check(load_config(env).public_origin == values["PUBLIC_API_ORIGIN"]);
    values["DPOP_MAX_AGE_SECONDS"] = "0";
    rejects([&] { load_config(env); });
    values["DPOP_MAX_AGE_SECONDS"] = "60x";
    rejects([&] { load_config(env); });
    values["DPOP_MAX_AGE_SECONDS"] = "60";
    values["JWT_ISSUER"] = "";
    rejects([&] { load_config(env); });
    require_verified_database("postgresql://identity:password@postgres/prometeo_identity?sslmode=verify-full&sslrootcert=/run/ca.crt");
    rejects([] { require_verified_database("host=postgres sslmode=require sslrootcert=/run/ca.crt"); });
    rejects([] { require_verified_database("host=postgres sslmode=verify-full"); });
    rejects([] { require_verified_database("host=postgres sslmode=verify-full sslrootcert=''"); });
    rejects([] { require_verified_database("host=postgres sslmode=verify-full sslrootcert=/ca sslmode=disable"); });
}
void bounded_worker_pool() {
    WorkerPool pool(1, 1);
    std::promise<void> started, release, done;
    auto gate = release.get_future().share();
    check(pool.submit([&] { started.set_value(); gate.wait(); }));
    started.get_future().wait();
    check(pool.submit([&] { done.set_value(); }));
    check(!pool.submit([] {}));
    release.set_value();
    done.get_future().wait();
}
}
int main() {
    try { configuration(); bounded_worker_pool(); std::cout << "PASS config/TLS and bounded workers\n"; }
    catch (const std::exception& e) { std::cerr << "FAIL " << e.what() << '\n'; return 1; }
}
