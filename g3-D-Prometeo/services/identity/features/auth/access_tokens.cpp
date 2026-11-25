#include "access_tokens.h"
#include "jose.h"
#include <charconv>
namespace identity {
AccessTokens::AccessTokens(std::string pem, std::string key_id, std::string issuer, Clock clock)
    : private_pem_(std::move(pem)), key_id_(std::move(key_id)), issuer_(std::move(issuer)),
      clock_(std::move(clock)) {
    if (key_id_.empty() || issuer_.empty()) throw std::invalid_argument("issuer and kid are required");
    auto key = read_private_key(private_pem_);
    require_jose(EVP_PKEY_is_a(key.get(), "RSA") && EVP_PKEY_get_bits(key.get()) >= 2048);
    std::unique_ptr<EVP_PKEY_CTX, decltype(&EVP_PKEY_CTX_free)> context(
        EVP_PKEY_CTX_new(key.get(), nullptr), EVP_PKEY_CTX_free);
    require_jose(context && EVP_PKEY_private_check(context.get()) == 1);
    public_pem_ = public_pem(key.get());
    jwk_ = public_jwk(key.get());
    jwk_["kid"] = key_id_;
    jwk_["alg"] = "RS256";
    jwk_["use"] = "sig";
}
std::string AccessTokens::issue(const User& user, Client client, const std::string& jkt,
    const std::string& sid) const {
    require_role_client(user.role, client);
    require_jose(user.id > 0 && unbase64url(jkt).size() == 32 && unbase64url(sid).size() == 32);
    auto issued = clock_();
    Json::Value cnf;
    cnf["jkt"] = jkt;
    return jwt::create().set_type("JWT").set_key_id(key_id_).set_issuer(issuer_)
        .set_subject(std::to_string(user.id))
        .set_payload_claim("aud", jwt::claim(Json::Value(text(client))))
        .set_payload_claim("iat", jwt::claim(Json::Value(Json::Int64(issued))))
        .set_payload_claim("exp", jwt::claim(Json::Value(Json::Int64(issued + 43200))))
        .set_payload_claim("sid", jwt::claim(sid))
        .set_payload_claim("role", jwt::claim(Json::Value(text(user.role))))
        .set_payload_claim("username", jwt::claim(Json::Value(user.username)))
        .set_payload_claim("fullName", jwt::claim(Json::Value(user.full_name)))
        .set_payload_claim("cnf", jwt::claim(cnf))
        .sign(jwt::algorithm::rs256("", private_pem_));
}
Session AccessTokens::verify(const std::string& token, Client client) const {
    try {
        auto document = decode_jose(token);
        auto& header = document.header;
        auto& payload = document.payload;
        require_jose(header["alg"] == "RS256" && header["typ"] == "JWT" && header["kid"] == key_id_);
        auto issued = time_claim(payload, "iat"), expires = time_claim(payload, "exp"), now = clock_();
        require_jose(issued <= now && expires > now && expires - issued == 43200);
        auto verifier = jwt::verify<JoseClock, JsonTraits>(JoseClock{clock_});
        verifier.allow_algorithm(jwt::algorithm::rs256(public_pem_)).verify(document.decoded);
        require_jose(string_claim(payload, "iss") == issuer_ &&
            string_claim(payload, "aud") == text(client));
        auto subject = string_claim(payload, "sub");
        int id = 0;
        auto [end, error] = std::from_chars(subject.data(), subject.data() + subject.size(), id);
        require_jose(error == std::errc{} && end == subject.data() + subject.size() &&
            id > 0 && subject == std::to_string(id));
        auto role = parse_role(string_claim(payload, "role"));
        require_role_client(role, client);
        require_jose(payload["cnf"].isObject());
        auto jkt = string_claim(payload["cnf"], "jkt");
        auto sid = string_claim(payload, "sid");
        require_jose(unbase64url(jkt).size() == 32 && unbase64url(sid).size() == 32);
        return {{id, string_claim(payload, "fullName"), string_claim(payload, "username"), role},
            client, issued, expires, jkt, sid};
    } catch (const std::exception&) { throw AuthError(401, "INVALID_SESSION"); }
}
Json::Value AccessTokens::jwks() const {
    Json::Value result;
    result["keys"] = Json::Value(Json::arrayValue);
    result["keys"].append(jwk_);
    return result;
}
}
