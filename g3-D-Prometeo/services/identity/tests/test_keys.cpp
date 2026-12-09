#include "test_keys.h"
#include "features/auth/crypto.h"
#include <jwt-cpp/traits/open-source-parsers-jsoncpp/defaults.h>
#include <openssl/pem.h>
#include <openssl/core_names.h>
#include <openssl/rsa.h>
#include <stdexcept>

namespace test {
std::string private_key(bool rsa) {
    using Context = std::unique_ptr<EVP_PKEY_CTX, decltype(&EVP_PKEY_CTX_free)>;
    Context ctx(EVP_PKEY_CTX_new_id(rsa ? EVP_PKEY_RSA : EVP_PKEY_EC, nullptr), EVP_PKEY_CTX_free);
    if (!ctx || EVP_PKEY_keygen_init(ctx.get()) != 1) throw std::runtime_error("keygen init");
    if (rsa) EVP_PKEY_CTX_set_rsa_keygen_bits(ctx.get(), 2048);
    else EVP_PKEY_CTX_set_ec_paramgen_curve_nid(ctx.get(), NID_X9_62_prime256v1);
    EVP_PKEY* raw = nullptr;
    if (EVP_PKEY_keygen(ctx.get(), &raw) != 1) throw std::runtime_error("keygen");
    identity::Key key(raw, EVP_PKEY_free);
    std::unique_ptr<BIO, decltype(&BIO_free)> bio(BIO_new(BIO_s_mem()), BIO_free);
    if (PEM_write_bio_PrivateKey(bio.get(), key.get(), nullptr, nullptr, 0, nullptr, nullptr) != 1)
        throw std::runtime_error("pem");
    char* data = nullptr;
    auto size = BIO_get_mem_data(bio.get(), &data);
    return {data, static_cast<size_t>(size)};
}
Json::Value public_key(const std::string& pem) {
    std::unique_ptr<BIO, decltype(&BIO_free)> bio(BIO_new_mem_buf(pem.data(), pem.size()), BIO_free);
    identity::Key key(PEM_read_bio_PrivateKey(bio.get(), nullptr, nullptr, nullptr), EVP_PKEY_free);
    Json::Value jwk;
    jwk["kty"] = "EC";
    jwk["crv"] = "P-256";
    for (const auto& [field, param] : {
            std::pair{"x", OSSL_PKEY_PARAM_EC_PUB_X}, {"y", OSSL_PKEY_PARAM_EC_PUB_Y}}) {
        BIGNUM* raw = nullptr;
        if (EVP_PKEY_get_bn_param(key.get(), param, &raw) != 1) throw std::runtime_error("coordinate");
        std::unique_ptr<BIGNUM, decltype(&BN_free)> bn(raw, BN_free);
        std::string bytes(32, '\0');
        BN_bn2binpad(bn.get(), reinterpret_cast<unsigned char*>(bytes.data()), 32);
        // Independent RFC 4648 encoding for fixture construction.
        std::string encoded(44, '\0');
        EVP_EncodeBlock(reinterpret_cast<unsigned char*>(encoded.data()),
            reinterpret_cast<const unsigned char*>(bytes.data()), 32);
        while (encoded.back() == '=') encoded.pop_back();
        for (auto& c : encoded) { if (c == '+') c = '-'; else if (c == '/') c = '_'; }
        jwk[field] = encoded;
    }
    return jwk;
}
std::string proof(const std::string& pem, Json::Value payload, Json::Value jwk, const std::string& type) {
    if (jwk.isNull()) jwk = public_key(pem);
    auto builder = jwt::create().set_type(type).set_header_claim("jwk", jwt::claim(jwk));
    for (const auto& key : payload.getMemberNames()) builder.set_payload_claim(key, jwt::claim(payload[key]));
    return builder.sign(jwt::algorithm::es256("", pem));
}
Json::Value proof_claims(std::int64_t now, const std::string& jti,
    const std::string& method, const std::string& url) {
    Json::Value payload;
    payload["iat"] = Json::Int64(now);
    payload["jti"] = jti;
    payload["htm"] = method;
    payload["htu"] = url;
    return payload;
}
std::string password_hash(const std::string& password) {
    std::string salt = "0123456789abcdef";
    unsigned char key[64];
    if (EVP_PBE_scrypt(password.data(), password.size(),
        reinterpret_cast<const unsigned char*>(salt.data()), salt.size(),
        131072, 8, 1, 256 * 1024 * 1024, key, sizeof(key)) != 1)
        throw std::runtime_error("scrypt fixture");
    unsigned char encoded[89];
    EVP_EncodeBlock(encoded, key, sizeof(key));
    return "scrypt$131072$8$1$MDEyMzQ1Njc4OWFiY2RlZg==$" + std::string(reinterpret_cast<char*>(encoded));
}
}
