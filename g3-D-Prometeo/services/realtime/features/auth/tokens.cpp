#include "tokens.h"
#include "jose.h"
#include <charconv>

namespace realtime {
Tokens::Tokens(std::string public_pem, std::string key_id, std::string issuer, Clock clock)
    : public_pem_(std::move(public_pem)), key_id_(std::move(key_id)),
      issuer_(std::move(issuer)), clock_(std::move(clock)) {
    if (key_id_.empty() || issuer_.empty()) throw std::invalid_argument("issuer and kid required");
    auto key = read_public_key(public_pem_);
    require_jose(EVP_PKEY_is_a(key.get(), "RSA") && EVP_PKEY_get_bits(key.get()) >= 2048);
    std::unique_ptr<EVP_PKEY_CTX, decltype(&EVP_PKEY_CTX_free)> context(
        EVP_PKEY_CTX_new(key.get(), nullptr), EVP_PKEY_CTX_free);
    require_jose(context && EVP_PKEY_public_check(context.get()) == 1);
}

AccessSession Tokens::verify(const std::string& token) const {
    try {
        auto document = decode_jose(token);
        auto& header = document.header;
        auto& payload = document.payload;
        require_jose(header["alg"] == "RS256" && header["typ"] == "JWT" &&
            header["kid"] == key_id_);
        auto issued = time_claim(payload, "iat");
        auto expires = time_claim(payload, "exp");
        auto now = clock_();
        require_jose(issued <= now && expires > now && expires - issued == 43200);
        auto verifier = jwt::verify<JoseClock, JsonTraits>(JoseClock{clock_});
        verifier.allow_algorithm(jwt::algorithm::rs256(public_pem_)).verify(document.decoded);
        require_jose(string_claim(payload, "iss") == issuer_);
        auto client = parse_client(string_claim(payload, "aud"));
        auto role = parse_role(string_claim(payload, "role"));
        require_role_client(role, client);
        auto subject = string_claim(payload, "sub");
        int id = 0;
        auto [end, error] = std::from_chars(subject.data(), subject.data() + subject.size(), id);
        require_jose(error == std::errc{} && end == subject.data() + subject.size() &&
            id > 0 && subject == std::to_string(id));
        require_jose(payload["cnf"].isObject());
        auto jkt = string_claim(payload["cnf"], "jkt");
        auto sid = string_claim(payload, "sid");
        require_jose(unbase64url(jkt).size() == 32 && unbase64url(sid).size() == 32);
        return {id, string_claim(payload, "username"), string_claim(payload, "fullName"),
            role, client, issued, expires, jkt, sid};
    } catch (const std::exception&) {
        throw AuthError(401, "INVALID_SESSION");
    }
}
}
