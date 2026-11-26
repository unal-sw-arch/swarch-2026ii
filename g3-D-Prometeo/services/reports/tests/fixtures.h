#pragma once
#include "features/auth/crypto.h"
#include "features/auth/domain.h"
#include <jwt-cpp/traits/open-source-parsers-jsoncpp/defaults.h>
#include <openssl/pem.h>
#include <openssl/rsa.h>
#include <stdexcept>
namespace fixture {
inline std::string private_key(bool rsa) {
    std::unique_ptr<EVP_PKEY_CTX, decltype(&EVP_PKEY_CTX_free)> ctx(
        EVP_PKEY_CTX_new_id(rsa ? EVP_PKEY_RSA : EVP_PKEY_EC, nullptr),
        EVP_PKEY_CTX_free);
    if (!ctx || EVP_PKEY_keygen_init(ctx.get()) != 1)
        throw std::runtime_error("fixture keygen");
    if (rsa) EVP_PKEY_CTX_set_rsa_keygen_bits(ctx.get(), 2048);
    else EVP_PKEY_CTX_set_ec_paramgen_curve_nid(ctx.get(), NID_X9_62_prime256v1);
    EVP_PKEY* raw = nullptr;
    if (EVP_PKEY_keygen(ctx.get(), &raw) != 1)
        throw std::runtime_error("fixture keygen");
    reports::Key key(raw, EVP_PKEY_free);
    std::unique_ptr<BIO, decltype(&BIO_free)> bio(BIO_new(BIO_s_mem()), BIO_free);
    if (PEM_write_bio_PrivateKey(bio.get(), raw, nullptr, nullptr, 0, nullptr, nullptr) != 1)
        throw std::runtime_error("fixture pem");
    char* data = nullptr;
    auto size = BIO_get_mem_data(bio.get(), &data);
    return {data, static_cast<std::size_t>(size)};
}
struct Session {
    std::string rsa = private_key(true), ec = private_key(false);
    reports::Timestamp now = 1700000000;
    std::string public_key() const {
        auto key = reports::read_private_key(rsa);
        return reports::public_pem(key.get());
    }
    std::string token() const {
        auto key = reports::read_private_key(ec);
        Json::Value cnf;
        cnf["jkt"] = reports::thumbprint(reports::public_jwk(key.get()));
        return jwt::create().set_type("JWT").set_key_id("test")
            .set_issuer("issuer").set_subject("1")
            .set_payload_claim("aud", jwt::claim(Json::Value("admin")))
            .set_payload_claim("role", jwt::claim(Json::Value("admin")))
            .set_payload_claim("cnf", jwt::claim(cnf))
            .set_issued_at(jwt::date(std::chrono::seconds(now)))
            .set_expires_at(jwt::date(std::chrono::seconds(now + 43200)))
            .sign(jwt::algorithm::rs256("", rsa));
    }
    std::string proof(const std::string& token, const std::string& method,
                      const std::string& path,
                      const std::string& jti = "fixture-jti") const {
        auto key = reports::read_private_key(ec);
        return jwt::create().set_type("dpop+jwt")
            .set_header_claim("jwk", jwt::claim(reports::public_jwk(key.get())))
            .set_payload_claim("iat", jwt::claim(Json::Value(Json::Int64(now))))
            .set_payload_claim("jti", jwt::claim(Json::Value(jti)))
            .set_payload_claim("htm", jwt::claim(Json::Value(method)))
            .set_payload_claim("htu", jwt::claim(Json::Value("https://example.test" + path)))
            .set_payload_claim("ath", jwt::claim(Json::Value(reports::sha256url(token))))
            .sign(jwt::algorithm::es256("", ec));
    }
};
inline std::string event(const std::string& kind = "order.closed",
                         int entity_id = 10, int hall_id = 1) {
    return R"({"hallId":)" + std::to_string(hall_id) +
        R"(,"layoutVersion":3,"permissionsVersion":2,"ordersVersion":9,"kind":")" +
        kind + R"(","entityId":)" + std::to_string(entity_id) +
        R"(,"fields":{"order":{"id":)" + std::to_string(entity_id) +
        R"(,"hallId":)" + std::to_string(hall_id) +
        R"(,"tableId":3,"external":false,"customerName":null,"status":"closed",)"
        R"("openedBy":9,"openedAt":"2026-11-26T11:00:00Z",)"
        R"("closedAt":"2026-11-26T12:00:00Z","closedBy":9,"paymentMethod":"cash",)"
        R"("items":[{"id":11,"productId":5,"name":"Café","unitValue":3500,)"
        R"("quantity":2,"deliveredQuantity":2},{"id":12,"productId":6,"name":"Pan",)"
        R"("unitValue":1000,"quantity":1,"deliveredQuantity":1}],)"
        R"("total":8000,"payments":[)"
        R"({"id":2,"method":"cash","amount":5000,"createdBy":9,)"
        R"("createdAt":"2026-11-26T12:00:00Z"},)"
        R"({"id":3,"method":"card","amount":3000,"createdBy":9,)"
        R"("createdAt":"2026-11-26T12:00:01Z"}],)"
        R"("totalPaid":8000,"remaining":0}},"occurredAt":"2026-11-26T12:00:01Z"})";
}
// Same order with the tip fields emitted by current operation snapshots: an
// order-level `totalTip` and per-payment `tip` values.
inline std::string tipped_event(int entity_id = 10, int hall_id = 1) {
    auto body = event("order.closed", entity_id, hall_id);
    auto replace_once = [&body](const std::string& from, const std::string& to) {
        auto position = body.find(from);
        if (position == std::string::npos)
            throw std::runtime_error("tipped fixture fragment missing");
        body.replace(position, from.size(), to);
    };
    replace_once(R"("totalPaid":8000)", R"("totalTip":500,"totalPaid":8000)");
    replace_once(R"({"id":2,"method":"cash","amount":5000,"createdBy":9,)",
                 R"({"id":2,"method":"cash","amount":5000,"tip":300,"createdBy":9,)");
    replace_once(R"({"id":3,"method":"card","amount":3000,"createdBy":9,)",
                 R"({"id":3,"method":"card","amount":3000,"tip":200,"createdBy":9,)");
    return body;
}
}
