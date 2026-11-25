#include "dpop.h"
#include "jose.h"

namespace realtime {
ValidatedProof DpopVerifier::validate(const std::string& proof, const std::string& method,
    const std::string& external_url, const std::string& token,
    const std::string& expected_jkt) const {
    try {
        auto document = decode_jose(proof);
        const auto& header = document.header;
        const auto& payload = document.payload;
        require_jose(header["alg"] == "ES256" && header["typ"] == "dpop+jwt");
        // Bound the attacker-controlled NumericDate before the JOSE library
        // converts it to its internal clock duration.
        auto issued = time_claim(payload, "iat");
        auto now = clock_();
        require_jose(issued <= now && now - issued <= max_age_);
        auto pem = p256_public_pem(header["jwk"]);
        auto verifier = jwt::verify<JoseClock, JsonTraits>(JoseClock{clock_});
        verifier.allow_algorithm(jwt::algorithm::es256(pem)).verify(document.decoded);
        require_jose(string_claim(payload, "htm") == method &&
            string_claim(payload, "htu") == external_url);
        auto jti = string_claim(payload, "jti");
        require_jose(jti.size() <= 256);
        auto jkt = thumbprint(header["jwk"]);
        require_jose(jkt == expected_jkt);
        require_jose(string_claim(payload, "ath") == sha256url(token));
        return {jkt, jti, issued + max_age_};
    } catch (const std::exception&) {
        throw AuthError(401, "INVALID_DPOP_PROOF");
    }
}
}
