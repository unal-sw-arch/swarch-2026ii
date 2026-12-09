#pragma once
#include "features/auth/crypto.h"
#include "features/auth/domain.h"
#include "features/auth/authenticator.h"
#include "features/identity/session_status.h"
#include <jwt-cpp/traits/open-source-parsers-jsoncpp/defaults.h>
#include <openssl/evp.h>
#include <openssl/pem.h>
#include <openssl/rsa.h>
#include <map>
#include <stdexcept>
#include <string>

namespace fixture {
inline std::string private_key(bool rsa) {
    std::unique_ptr<EVP_PKEY_CTX, decltype(&EVP_PKEY_CTX_free)> ctx(
        EVP_PKEY_CTX_new_id(rsa ? EVP_PKEY_RSA : EVP_PKEY_EC, nullptr), EVP_PKEY_CTX_free);
    if (!ctx || EVP_PKEY_keygen_init(ctx.get()) != 1) throw std::runtime_error("fixture keygen");
    if (rsa) EVP_PKEY_CTX_set_rsa_keygen_bits(ctx.get(), 2048);
    else EVP_PKEY_CTX_set_ec_paramgen_curve_nid(ctx.get(), NID_X9_62_prime256v1);
    EVP_PKEY* raw = nullptr;
    if (EVP_PKEY_keygen(ctx.get(), &raw) != 1) throw std::runtime_error("fixture keygen");
    realtime::Key key(raw, EVP_PKEY_free);
    std::unique_ptr<BIO, decltype(&BIO_free)> bio(BIO_new(BIO_s_mem()), BIO_free);
    if (PEM_write_bio_PrivateKey(bio.get(), raw, nullptr, nullptr, 0, nullptr, nullptr) != 1)
        throw std::runtime_error("fixture pem");
    char* data = nullptr;
    auto size = BIO_get_mem_data(bio.get(), &data);
    return {data, static_cast<std::size_t>(size)};
}

struct TokenOptions {
    std::string aud = "admin";
    std::string role = "admin";
    std::string username = "admin";
    std::string full_name = "Admin";
    std::string kid = "test";
    std::string issuer = "issuer";
    std::string sub = "1";
    std::string sid;
    bool include_sid = true;
    bool include_cnf = true;
    std::string jkt;
    std::int64_t iat = 1700000000;
    std::int64_t expires = 1700043200;
};

struct ProofOptions {
    std::string method = "GET";
    std::string htu = "wss://example.test/api/v1/realtime";
    std::int64_t iat = 1700000000;
    std::string jti = "fixture-jti";
    bool include_jti = true;
    bool include_ath = true;
    std::string typ = "dpop+jwt";
    bool include_private_jwk = false;
};

struct Fixture {
    std::string rsa = private_key(true), ec = private_key(false);
    std::int64_t now = 1700000000;

    std::string sid() const {
        std::string bytes(32, '\x01');
        return realtime::base64url(bytes);
    }
    std::string jkt() const {
        auto key = realtime::read_private_key(ec);
        return realtime::thumbprint(realtime::public_jwk(key.get()));
    }
    std::string public_key() const {
        auto key = realtime::read_private_key(rsa);
        return realtime::public_pem(key.get());
    }
    std::string token() const { return token(TokenOptions{}); }
    std::string token(TokenOptions options) const {
        return token(options, rsa);
    }
    std::string token(TokenOptions options, const std::string& signing_rsa) const {
        if (options.sid.empty()) options.sid = sid();
        if (!options.include_cnf) options.jkt.clear();
        else if (options.jkt.empty()) options.jkt = jkt();
        Json::Value cnf;
        cnf["jkt"] = options.jkt;
        auto builder = jwt::create().set_type("JWT").set_key_id(options.kid)
            .set_issuer(options.issuer).set_subject(options.sub)
            .set_payload_claim("aud", jwt::claim(Json::Value(options.aud)))
            .set_payload_claim("iat", jwt::claim(Json::Value(Json::Int64(options.iat))))
            .set_payload_claim("exp", jwt::claim(Json::Value(Json::Int64(options.expires))))
            .set_payload_claim("role", jwt::claim(Json::Value(options.role)))
            .set_payload_claim("username", jwt::claim(Json::Value(options.username)))
            .set_payload_claim("fullName", jwt::claim(Json::Value(options.full_name)))
            .set_payload_claim("cnf", jwt::claim(cnf));
        if (options.include_sid)
            builder.set_payload_claim("sid", jwt::claim(Json::Value(options.sid)));
        return builder.sign(jwt::algorithm::rs256("", signing_rsa));
    }
    std::string proof(const std::string& token) const {
        return proof(token, ProofOptions{});
    }
    std::string proof(const std::string& token, ProofOptions options) const {
        return proof(token, options, ec);
    }
    std::string proof(const std::string& token, ProofOptions options,
        const std::string& signing_ec, const std::string& jwk_ec = {}) const {
        auto key = realtime::read_private_key(jwk_ec.empty() ? signing_ec : jwk_ec);
        auto jwk = realtime::public_jwk(key.get());
        if (options.include_private_jwk) jwk["d"] = realtime::base64url(std::string(32, '\x02'));
        auto builder = jwt::create().set_type(options.typ)
            .set_header_claim("jwk", jwt::claim(jwk))
            .set_payload_claim("iat", jwt::claim(Json::Value(Json::Int64(options.iat))))
            .set_payload_claim("htm", jwt::claim(Json::Value(options.method)))
            .set_payload_claim("htu", jwt::claim(Json::Value(options.htu)));
        if (options.include_jti)
            builder.set_payload_claim("jti", jwt::claim(Json::Value(options.jti)));
        if (options.include_ath)
            builder.set_payload_claim("ath", jwt::claim(Json::Value(realtime::sha256url(token))));
        return builder.sign(jwt::algorithm::es256("", signing_ec));
    }
};

struct FakeStatus : realtime::SessionStatusClient {
    std::optional<realtime::IdentitySession> value;
    // Network tests that keep an admin and a waiter connected at the same time
    // select the session by sid; security tests keep using `value`.
    std::map<std::string, realtime::IdentitySession> by_sid;
    int calls = 0;
    std::optional<realtime::IdentitySession> lookup(const std::string& sid) override {
        ++calls;
        if (auto found = by_sid.find(sid); found != by_sid.end()) return found->second;
        return value;
    }
};

inline realtime::IdentitySession active_session(const Fixture& fixture, TokenOptions options) {
    if (options.sid.empty()) options.sid = fixture.sid();
    return {1, options.username, options.aud, options.expires};
}
}
