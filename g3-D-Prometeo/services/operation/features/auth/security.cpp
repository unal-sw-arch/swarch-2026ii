#include "security.h"
#include "crypto.h"
#include <jwt-cpp/traits/open-source-parsers-jsoncpp/defaults.h>
#include <openssl/pem.h>
#include <charconv>
namespace operation {
namespace {
using Traits = jwt::traits::open_source_parsers_jsoncpp;
struct JoseClock { Clock clock; jwt::date now() const { return jwt::date(std::chrono::seconds(clock())); } };
void require(bool condition) { if (!condition) throw std::invalid_argument("invalid JOSE"); }
struct Document { Json::Value header, payload; jwt::decoded_jwt<Traits> decoded; };
Document decode(const std::string& value) {
    require(value.size() <= 16384);
    auto first = value.find('.'), last = value.rfind('.');
    require(first != std::string::npos && first != last && value.find('.', first + 1) == last);
    auto header = strict_json(unbase64url(value.substr(0, first)));
    auto payload = strict_json(unbase64url(value.substr(first + 1, last - first - 1)));
    unbase64url(value.substr(last + 1));
    require(header.isObject() && payload.isObject() && !header.isMember("crit") && !header.isMember("b64"));
    return {header, payload, jwt::decode(value)};
}
std::string text(const Json::Value& object, const char* name) {
    require(object[name].isString());
    auto value = object[name].asString();
    require(!value.empty() && value.find('\0') == std::string::npos);
    return value;
}
Timestamp date(const Json::Value& object, const char* name) {
    const auto& value = object[name];
    require((value.type() == Json::intValue || value.type() == Json::uintValue) && value.isInt64());
    auto time = value.asInt64();
    require(time >= 0 && time <= 253402257600LL);
    return time;
}
std::string trimmed_claim(const Json::Value& payload, const char* name) {
    const auto& value = payload[name];
    if (!value.isString()) return {};
    auto text = value.asString();
    if (text.find('\0') != std::string::npos) return {};
    auto first = text.find_first_not_of(" \t\r\n");
    if (first == std::string::npos) return {};
    auto last = text.find_last_not_of(" \t\r\n");
    return text.substr(first, last - first + 1);
}
// Activity authors are informational. A token issued without fullName/username
// must keep working, so missing or odd claims fall back to the subject instead
// of rejecting the session.
std::string author_name(const Json::Value& payload, int user_id) {
    for (const char* name : {"fullName", "username"}) {
        auto value = trimmed_claim(payload, name);
        if (!value.empty()) return value;
    }
    return "Usuario #" + std::to_string(user_id);
}
// Only the two approved client/role pairs are accepted: admin/admin and
// operational/waiter. Any other pairing is an invalid session.
Role paired_role(const Json::Value& payload) {
    auto audience = text(payload, "aud"), role = text(payload, "role");
    if (audience == "admin" && role == "admin") return Role::Admin;
    if (audience == "operational" && role == "waiter") return Role::Waiter;
    throw std::invalid_argument("unsupported audience/role pair");
}
}  // namespace
Security::Security(std::string public_key, std::string kid, std::string issuer,
    std::string origin, Clock clock, Timestamp max_age)
    : public_key_(std::move(public_key)), kid_(std::move(kid)), issuer_(std::move(issuer)),
      origin_(std::move(origin)), clock_(std::move(clock)), max_age_(max_age) {
    require(!kid_.empty() && !issuer_.empty() && max_age_ >= 1 && max_age_ <= 3600);
    std::unique_ptr<BIO, decltype(&BIO_free)> bio(
        BIO_new_mem_buf(public_key_.data(), public_key_.size()), BIO_free);
    Key key(PEM_read_bio_PUBKEY(bio.get(), nullptr, nullptr, nullptr), EVP_PKEY_free);
    require(key && EVP_PKEY_is_a(key.get(), "RSA") && EVP_PKEY_get_bits(key.get()) >= 2048);
    std::unique_ptr<EVP_PKEY_CTX, decltype(&EVP_PKEY_CTX_free)> ctx(
        EVP_PKEY_CTX_new(key.get(), nullptr), EVP_PKEY_CTX_free);
    require(ctx && EVP_PKEY_public_check(ctx.get()) == 1);
}
ValidatedProof Security::validate(const std::string& authorization, const std::string& proof,
    const std::string& method, const std::string& original_path) const {
    std::string token, expected_jkt, name;
    Role role = Role::Admin;
    int user_id = 0;
    try {
        require(authorization.starts_with("DPoP ") && authorization.size() > 5);
        token = authorization.substr(5);
        auto document = decode(token);
        auto& h = document.header; auto& p = document.payload;
        require(h["alg"] == "RS256" && h["typ"] == "JWT" && h["kid"] == kid_);
        auto issued = date(p, "iat"), expires = date(p, "exp"), now = clock_();
        require(issued <= now && expires > now && expires - issued == 43200);
        auto verifier = jwt::verify<JoseClock, Traits>(JoseClock{clock_});
        verifier.allow_algorithm(jwt::algorithm::rs256(public_key_)).verify(document.decoded);
        require(text(p, "iss") == issuer_);
        role = paired_role(p);
        auto subject = text(p, "sub");
        auto [end, error] = std::from_chars(subject.data(), subject.data() + subject.size(), user_id);
        require(error == std::errc{} && end == subject.data() + subject.size() &&
            user_id > 0 && subject == std::to_string(user_id));
        require(p["cnf"].isObject());
        expected_jkt = text(p["cnf"], "jkt");
        require(unbase64url(expected_jkt).size() == 32);
        name = author_name(p, user_id);
    } catch (const std::exception&) { throw AuthError(401, "INVALID_SESSION"); }
    try {
        auto document = decode(proof);
        auto& h = document.header; auto& p = document.payload;
        require(h["alg"] == "ES256" && h["typ"] == "dpop+jwt");
        auto issued = date(p, "iat"), now = clock_();
        require(issued <= now && now - issued <= max_age_);
        auto pem = p256_public_pem(h["jwk"]);
        auto verifier = jwt::verify<JoseClock, Traits>(JoseClock{clock_});
        verifier.allow_algorithm(jwt::algorithm::es256(pem)).verify(document.decoded);
        // Never trust Host or Forwarded. Use the configured external HTTPS origin
        // and the original, non-decoded request path; query/fragment excluded by RFC 9449.
        auto path = original_path.substr(0, original_path.find_first_of("?#"));
        require(path.starts_with("/api/v1/operation") && path.find('\0') == std::string::npos);
        require(text(p, "htm") == method && text(p, "htu") == origin_ + path);
        auto jti = text(p, "jti"), jkt = thumbprint(h["jwk"]);
        require(jti.size() <= 256 && jkt == expected_jkt && text(p, "ath") == sha256url(token));
        return {role, user_id, name, jkt, jti, issued + max_age_ + 1};
    } catch (const std::exception&) { throw AuthError(401, "INVALID_DPOP_PROOF"); }
}
}  // namespace operation
