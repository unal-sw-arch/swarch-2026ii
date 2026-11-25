#include "dpop.h"
#include "jose.h"
namespace identity {
ValidatedProof DpopVerifier::validate(const std::string& proof, const std::string& method,
    const std::string& external_url, const std::optional<std::string>& token,
    const std::optional<std::string>& expected_jkt) const {
    try {
        auto document = decode_jose(proof);
        const auto& header = document.header;
        const auto& payload = document.payload;
        require_jose(header["alg"] == "ES256" && header["typ"] == "dpop+jwt");
        // Bound attacker-signed NumericDate before the JOSE library converts
        // it into system_clock's (typically nanosecond) duration.
        auto issued = time_claim(payload, "iat"), now = clock_();
        require_jose(issued <= now && now - issued <= max_age_);
        auto pem = p256_public_pem(header["jwk"]);
        auto verifier = jwt::verify<JoseClock, JsonTraits>(JoseClock{clock_});
        verifier.allow_algorithm(jwt::algorithm::es256(pem)).verify(document.decoded);
        require_jose(string_claim(payload, "htm") == method &&
            string_claim(payload, "htu") == external_url);
        auto jti = string_claim(payload, "jti");
        require_jose(jti.size() <= 256);
        auto jkt = thumbprint(header["jwk"]);
        if (expected_jkt) require_jose(jkt == *expected_jkt);
        if (token) require_jose(string_claim(payload, "ath") == sha256url(*token));
        else require_jose(!payload.isMember("ath"));
        return {jkt, jti, issued + max_age_ + 1};
    } catch (const std::exception&) { throw AuthError(401, "INVALID_DPOP_PROOF"); }
}
}
