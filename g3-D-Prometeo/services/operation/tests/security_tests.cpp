#include "features/auth/security.h"
#include "features/auth/crypto.h"
#include <iostream>
#include <openssl/pem.h>
#include <openssl/rsa.h>
#include <jwt-cpp/traits/open-source-parsers-jsoncpp/defaults.h>
using namespace operation;
namespace {
void check(bool ok) { if (!ok) throw std::runtime_error("check failed"); }
std::string key(bool rsa) {
    std::unique_ptr<EVP_PKEY_CTX, decltype(&EVP_PKEY_CTX_free)> ctx(
        EVP_PKEY_CTX_new_id(rsa ? EVP_PKEY_RSA : EVP_PKEY_EC, nullptr), EVP_PKEY_CTX_free);
    check(ctx && EVP_PKEY_keygen_init(ctx.get()) == 1);
    if (rsa) check(EVP_PKEY_CTX_set_rsa_keygen_bits(ctx.get(), 2048) == 1);
    else check(EVP_PKEY_CTX_set_ec_paramgen_curve_nid(ctx.get(), NID_X9_62_prime256v1) == 1);
    EVP_PKEY* raw = nullptr;
    check(EVP_PKEY_keygen(ctx.get(), &raw) == 1);
    Key generated(raw, EVP_PKEY_free);
    std::unique_ptr<BIO, decltype(&BIO_free)> bio(BIO_new(BIO_s_mem()), BIO_free);
    check(PEM_write_bio_PrivateKey(bio.get(), raw, nullptr, nullptr, 0, nullptr, nullptr) == 1);
    char* data = nullptr;
    auto size = BIO_get_mem_data(bio.get(), &data);
    return {data, static_cast<size_t>(size)};
}
template<class F> void rejects(F action, const std::string& code) {
    try { action(); } catch (const AuthError& error) { check(error.what() == code); return; }
    throw std::runtime_error("accepted invalid request");
}
}  // namespace
int main() {
    try {
        auto rsa = key(true), ec = key(false), other = key(false);
        auto rsa_key = read_private_key(rsa), ec_key = read_private_key(ec);
        auto jwk = public_jwk(ec_key.get());
        auto jkt = thumbprint(jwk);
        Timestamp now = 1700000000;
        Security security(public_pem(rsa_key.get()), "test", "issuer", "https://example.test",
            [&] { return now; }, 60);
        auto token = [&](std::string role = "admin", std::string aud = "admin",
                         Timestamp issued = 1700000000, std::string kid = "test",
                         std::string subject = "1") {
            Json::Value cnf; cnf["jkt"] = jkt;
            return jwt::create().set_type("JWT").set_key_id(kid).set_issuer("issuer").set_subject(subject)
                .set_payload_claim("role", jwt::claim(Json::Value(role)))
                .set_payload_claim("aud", jwt::claim(Json::Value(aud)))
                .set_payload_claim("cnf", jwt::claim(cnf))
                .set_issued_at(jwt::date(std::chrono::seconds(issued)))
                .set_expires_at(jwt::date(std::chrono::seconds(issued + 43200)))
                .sign(jwt::algorithm::rs256("", rsa));
        };
        auto access = token(), waiter_access = token("waiter", "operational", now, "test", "7");
        Json::Value payload;
        payload["iat"] = Json::Int64(now); payload["jti"] = "unique";
        payload["htm"] = "GET"; payload["htu"] = "https://example.test/api/v1/operation/halls";
        payload["ath"] = sha256url(access);
        auto proof = [&](Json::Value claims, std::string signing = "") {
            return jwt::create().set_type("dpop+jwt").set_header_claim("jwk", jwt::claim(jwk))
                .set_payload_claim("iat", jwt::claim(claims["iat"]))
                .set_payload_claim("jti", jwt::claim(claims["jti"]))
                .set_payload_claim("htm", jwt::claim(claims["htm"]))
                .set_payload_claim("htu", jwt::claim(claims["htu"]))
                .set_payload_claim("ath", jwt::claim(claims["ath"]))
                .sign(jwt::algorithm::es256("", signing.empty() ? ec : signing));
        };
        auto valid = proof(payload);
        auto admin_proof = security.validate("DPoP " + access, valid, "GET", "/api/v1/operation/halls");
        check(admin_proof.role == Role::Admin && admin_proof.user_id == 1 && admin_proof.jkt == jkt);
        auto waiter_payload = payload;
        waiter_payload["ath"] = sha256url(waiter_access);
        auto waiter_proof = security.validate("DPoP " + waiter_access, proof(waiter_payload), "GET",
            "/api/v1/operation/halls");
        check(waiter_proof.role == Role::Waiter && waiter_proof.user_id == 7);
        // Author names come from fullName, then username, then the subject. A
        // token without either keeps working instead of failing validation.
        auto named = [&](Json::Value full_name, Json::Value username) {
            Json::Value cnf; cnf["jkt"] = jkt;
            auto builder = jwt::create();
            builder.set_type("JWT").set_key_id("test").set_issuer("issuer").set_subject("1")
                .set_payload_claim("role", jwt::claim(Json::Value("admin")))
                .set_payload_claim("aud", jwt::claim(Json::Value("admin")))
                .set_payload_claim("cnf", jwt::claim(cnf));
            if (!full_name.isNull())
                builder.set_payload_claim("fullName", jwt::claim(full_name));
            if (!username.isNull())
                builder.set_payload_claim("username", jwt::claim(username));
            return builder.set_issued_at(jwt::date(std::chrono::seconds(now)))
                .set_expires_at(jwt::date(std::chrono::seconds(now + 43200)))
                .sign(jwt::algorithm::rs256("", rsa));
        };
        auto author = [&](const std::string& access_token) {
            auto claims = payload;
            claims["ath"] = sha256url(access_token);
            return security.validate("DPoP " + access_token, proof(claims), "GET",
                "/api/v1/operation/halls").author_name;
        };
        check(author(named(Json::Value("Ana Pérez"), Json::Value("ana"))) == "Ana Pérez");
        check(author(named(Json::nullValue, Json::Value("ana"))) == "ana");
        check(author(named(Json::Value("   "), Json::Value("ana"))) == "ana");
        check(author(named(Json::nullValue, Json::nullValue)) == "Usuario #1");
        // Query is not part of RFC 9449 htu.
        check(security.validate("DPoP " + access, valid, "GET", "/api/v1/operation/halls?q=1").jti == "unique");
        rejects([&] { security.validate("Bearer " + access, valid, "GET", "/api/v1/operation/halls"); }, "INVALID_SESSION");
        for (const auto& invalid : {
                 token("waiter", "admin"), token("admin", "operational"),
                 token("admin", "admin", now + 1), token("admin", "admin", now, "wrong"),
                 token("admin", "admin", now, "test", "0"), token("admin", "admin", now, "test", "01")})
            rejects([&] { security.validate("DPoP " + invalid, valid, "GET", "/api/v1/operation/halls"); },
                "INVALID_SESSION");
        for (const auto* field : {"iat", "jti", "htm", "htu", "ath"}) {
            auto bad = payload;
            if (std::string(field) == "iat") bad[field] = Json::Int64(now - 61);
            else bad[field] = "wrong";
            if (std::string(field) == "jti") bad[field] = "";
            rejects([&] { security.validate("DPoP " + access, proof(bad), "GET", "/api/v1/operation/halls"); },
                "INVALID_DPOP_PROOF");
        }
        rejects([&] { security.validate("DPoP " + access, proof(payload, other), "GET", "/api/v1/operation/halls"); },
            "INVALID_DPOP_PROOF");
        rejects([&] { security.validate("DPoP " + access, valid, "HEAD", "/api/v1/operation/halls"); },
            "INVALID_DPOP_PROOF");
        // The signed path must belong to operation, never catalog or another prefix.
        rejects([&] { security.validate("DPoP " + access, valid, "GET", "/api/v1/catalog/halls"); },
            "INVALID_DPOP_PROOF");
        for (Timestamp issued : {now + 1, now - 60, Timestamp(253402257601LL)}) {
            auto claims = payload; claims["iat"] = Json::Int64(issued);
            if (issued == now - 60)
                check(security.validate("DPoP " + access, proof(claims), "GET", "/api/v1/operation/halls").jti == "unique");
            else
                rejects([&] { security.validate("DPoP " + access, proof(claims), "GET", "/api/v1/operation/halls"); },
                    "INVALID_DPOP_PROOF");
        }
        auto other_key = read_private_key(other);
        auto unbound = jwt::create().set_type("dpop+jwt").set_header_claim("jwk", jwt::claim(public_jwk(other_key.get())))
            .set_payload_claim("iat", jwt::claim(payload["iat"])).set_payload_claim("jti", jwt::claim(payload["jti"]))
            .set_payload_claim("htm", jwt::claim(payload["htm"])).set_payload_claim("htu", jwt::claim(payload["htu"]))
            .set_payload_claim("ath", jwt::claim(payload["ath"])).sign(jwt::algorithm::es256("", other));
        rejects([&] { security.validate("DPoP " + access, unbound, "GET", "/api/v1/operation/halls"); },
            "INVALID_DPOP_PROOF");
        auto old_jwk = jwk;
        jwk["d"] = "private";
        rejects([&] { security.validate("DPoP " + access, proof(payload), "GET", "/api/v1/operation/halls"); },
            "INVALID_DPOP_PROOF");
        jwk = old_jwk;
        now += 43200;
        rejects([&] { security.validate("DPoP " + access, valid, "GET", "/api/v1/operation/halls"); }, "INVALID_SESSION");
        std::cout << "security passed\n";
    } catch (const std::exception& error) { std::cerr << error.what() << '\n'; return 1; }
}
