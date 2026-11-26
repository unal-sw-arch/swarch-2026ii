#pragma once
#include "features/auth/crypto.h"
#include "features/auth/domain.h"
#include <openssl/pem.h>
#include <jwt-cpp/traits/open-source-parsers-jsoncpp/defaults.h>
#include <optional>
namespace fixture {
inline std::string private_key(bool rsa) {
    std::unique_ptr<EVP_PKEY_CTX, decltype(&EVP_PKEY_CTX_free)> ctx(
        EVP_PKEY_CTX_new_id(rsa ? EVP_PKEY_RSA : EVP_PKEY_EC, nullptr), EVP_PKEY_CTX_free);
    if (!ctx || EVP_PKEY_keygen_init(ctx.get()) != 1) throw std::runtime_error("fixture keygen");
    if (rsa) EVP_PKEY_CTX_set_rsa_keygen_bits(ctx.get(), 2048);
    else EVP_PKEY_CTX_set_ec_paramgen_curve_nid(ctx.get(), NID_X9_62_prime256v1);
    EVP_PKEY* raw = nullptr;
    if (EVP_PKEY_keygen(ctx.get(), &raw) != 1) throw std::runtime_error("fixture keygen");
    operation::Key key(raw, EVP_PKEY_free);
    std::unique_ptr<BIO, decltype(&BIO_free)> bio(BIO_new(BIO_s_mem()), BIO_free);
    if (PEM_write_bio_PrivateKey(bio.get(), raw, nullptr, nullptr, 0, nullptr, nullptr) != 1)
        throw std::runtime_error("fixture pem");
    char* data = nullptr;
    auto size = BIO_get_mem_data(bio.get(), &data);
    return {data, static_cast<std::size_t>(size)};
}
struct Session {
    std::string rsa = private_key(true), ec = private_key(false);
    operation::Timestamp now = 1700000000;
    std::string public_key() const { auto key = operation::read_private_key(rsa); return operation::public_pem(key.get()); }
    std::string token(const std::string& role = "admin", const std::string& audience = "admin",
                      int subject = 1,
                      const std::optional<std::string>& full_name = std::nullopt,
                      const std::optional<std::string>& username = std::nullopt) const {
        auto key = operation::read_private_key(ec);
        Json::Value cnf;
        cnf["jkt"] = operation::thumbprint(operation::public_jwk(key.get()));
        auto builder = jwt::create();
        builder.set_type("JWT").set_key_id("test").set_issuer("issuer")
            .set_subject(std::to_string(subject))
            .set_payload_claim("aud", jwt::claim(Json::Value(audience)))
            .set_payload_claim("role", jwt::claim(Json::Value(role)))
            .set_payload_claim("cnf", jwt::claim(cnf));
        if (full_name)
            builder.set_payload_claim("fullName", jwt::claim(Json::Value(*full_name)));
        if (username)
            builder.set_payload_claim("username", jwt::claim(Json::Value(*username)));
        return builder.set_issued_at(jwt::date(std::chrono::seconds(now)))
            .set_expires_at(jwt::date(std::chrono::seconds(now + 43200)))
            .sign(jwt::algorithm::rs256("", rsa));
    }
    std::string proof(const std::string& token, const std::string& method, const std::string& path,
                      const std::string& jti = "fixture-jti") const {
        auto key = operation::read_private_key(ec);
        return jwt::create().set_type("dpop+jwt").set_header_claim("jwk", jwt::claim(operation::public_jwk(key.get())))
            .set_payload_claim("iat", jwt::claim(Json::Value(Json::Int64(now))))
            .set_payload_claim("jti", jwt::claim(Json::Value(jti)))
            .set_payload_claim("htm", jwt::claim(Json::Value(method)))
            .set_payload_claim("htu", jwt::claim(Json::Value("https://example.test" + path)))
            .set_payload_claim("ath", jwt::claim(Json::Value(operation::sha256url(token))))
            .sign(jwt::algorithm::es256("", ec));
    }
};
}  // namespace fixture
