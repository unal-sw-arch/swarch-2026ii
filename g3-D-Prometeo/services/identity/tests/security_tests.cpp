#include "features/auth/auth_service.h"
#include "features/auth/crypto.h"
#include "features/auth/password.h"
#include "test_keys.h"
#include <jwt-cpp/traits/open-source-parsers-jsoncpp/defaults.h>
#include <iostream>
#include <map>
#include <set>
#include <vector>

using namespace identity;
namespace {
void check(bool value, const std::string& message) {
    if (!value) throw std::runtime_error(message);
}
template<class F> void rejected(F fn, const std::string& code) {
    try { fn(); } catch (const AuthError& e) { check(e.what() == code, e.what()); return; }
    throw std::runtime_error("accepted invalid input; expected " + code);
}
struct Replays : ReplayRepository {
    std::map<std::pair<std::string, std::string>, Timestamp> entries;
    int calls = 0;
    bool consume(const ValidatedProof& proof, Timestamp now) override {
        ++calls;
        std::erase_if(entries, [now](const auto& entry) { return entry.second <= now; });
        return entries.emplace(std::pair{proof.jkt, proof.jti}, proof.expires_at).second;
    }
};
struct Users : UserRepository {
    std::optional<StoredUser> stored;
    std::optional<StoredUser> find(const std::string& username) override {
        return stored && stored->user.username == username ? stored : std::nullopt;
    }
};
Timestamp now = 1800000000;
const std::string origin = "https://localhost:8443";
const User admin{1, "Administrator", "admin", Role::admin};
const User waiter{2, "Daniel", "daguilastro", Role::waiter};
const std::string rsa = test::private_key(true);
const std::string ec = test::private_key();
Clock clock_fn = [] { return now; };

void valid_dpop() {
    DpopVerifier verifier(clock_fn, 60);
    auto proof = test::proof(ec, test::proof_claims(now));
    auto result = verifier.validate(proof, "POST", origin + "/api/v1/auth/login");
    check(result.jti == "proof-1" && result.jkt.size() == 43, "verified DPoP fields");
    check(result.expires_at == now + 61, "proof expires after freshness boundary");
}
void invalid_dpop() {
    DpopVerifier verifier(clock_fn, 60);
    auto validate = [&](const std::string& proof) {
        verifier.validate(proof, "POST", origin + "/api/v1/auth/login");
    };
    for (const auto& [field, value] : std::vector<std::pair<std::string, Json::Value>>{
            {"htm", "GET"}, {"htu", origin + "/other"}, {"htu", origin + "/api/v1/auth/login?a=1"},
            {"htu", origin + "/api/v1/auth/login#fragment"}, {"iat", Json::Int64(now - 61)},
            {"iat", Json::Int64(now + 1)}, {"iat", "1800000000"}, {"jti", 12},
            {"jti", ""}, {"ath", "unexpected-login-hash"}}) {
        auto claims = test::proof_claims(now);
        claims[field] = value;
        rejected([&] { validate(test::proof(ec, claims)); }, "INVALID_DPOP_PROOF");
    }
    auto claims = test::proof_claims(now);
    auto jwk = test::public_key(ec);
    jwk["d"] = "private-material";
    rejected([&] { validate(test::proof(ec, claims, jwk)); }, "INVALID_DPOP_PROOF");
    jwk = test::public_key(ec);
    jwk["x"] = "AA";
    rejected([&] { validate(test::proof(ec, claims, jwk)); }, "INVALID_DPOP_PROOF");
    rejected([&] { validate(test::proof(ec, claims, {}, "JWT")); }, "INVALID_DPOP_PROOF");
    auto altered = test::proof(ec, claims);
    altered[altered.rfind('.') + 2] = altered[altered.rfind('.') + 2] == 'A' ? 'B' : 'A';
    rejected([&] { validate(altered); }, "INVALID_DPOP_PROOF");
    auto hs = jwt::create().set_type("dpop+jwt")
        .set_header_claim("jwk", jwt::claim(test::public_key(ec)))
        .sign(jwt::algorithm::hs256("not-an-EC-key"));
    rejected([&] { validate(hs); }, "INVALID_DPOP_PROOF");
}
void thumbprint_vector() {
    // RFC 7638 canonical EC members, independent expected digest through OpenSSL.
    auto jwk = test::public_key(ec);
    auto canonical = "{\"crv\":\"P-256\",\"kty\":\"EC\",\"x\":\"" +
        jwk["x"].asString() + "\",\"y\":\"" + jwk["y"].asString() + "\"}";
    unsigned char digest[32];
    unsigned int length = 0;
    EVP_Digest(canonical.data(), canonical.size(), digest, &length, EVP_sha256(), nullptr);
    std::string expected(44, '\0');
    EVP_EncodeBlock(reinterpret_cast<unsigned char*>(expected.data()), digest, length);
    expected.pop_back();
    for (auto& c : expected) { if (c == '+') c = '-'; else if (c == '/') c = '_'; }
    check(thumbprint(jwk) == expected, "RFC 7638 EC thumbprint");
    check(sha256url("abc") == "ungWv48Bz-pBQUDeXa4iI7ADYaOWF3qctBD_YfIAFa0", "RFC4648 SHA256 encoding");
}
void tokens_and_clients() {
    AccessTokens tokens(rsa, "dev-1", "prometeo", clock_fn);
    auto token = tokens.issue(admin, Client::admin, thumbprint(test::public_key(ec)));
    auto decoded = jwt::decode(token);
    check(decoded.get_algorithm() == "RS256" && decoded.get_type() == "JWT" &&
        decoded.get_key_id() == "dev-1", "JWT header");
    auto session = tokens.verify(token, Client::admin);
    check(session.user.id == 1 && session.user.full_name == admin.full_name, "typed user");
    check(session.expires_at - session.issued_at == 43200, "fixed lifetime");
    rejected([&] { tokens.verify(token, Client::operational); }, "INVALID_SESSION");
    rejected([&] { tokens.issue(admin, Client::operational, session.jkt); }, "CLIENT_NOT_ALLOWED");
    rejected([&] { tokens.issue(waiter, Client::admin, session.jkt); }, "CLIENT_NOT_ALLOWED");
    auto operational = tokens.issue(waiter, Client::operational, session.jkt);
    check(tokens.verify(operational, Client::operational).user.role == Role::waiter, "waiter client");
    auto altered = token;
    altered[altered.rfind('.') + 2] = altered[altered.rfind('.') + 2] == 'A' ? 'B' : 'A';
    rejected([&] { tokens.verify(altered, Client::admin); }, "INVALID_SESSION");
    AccessTokens wrong_issuer(rsa, "dev-1", "another", clock_fn);
    rejected([&] { wrong_issuer.verify(token, Client::admin); }, "INVALID_SESSION");
    AccessTokens wrong_key(test::private_key(true), "dev-1", "prometeo", clock_fn);
    rejected([&] { wrong_key.verify(token, Client::admin); }, "INVALID_SESSION");
    now += 43200;
    rejected([&] { tokens.verify(token, Client::admin); }, "INVALID_SESSION");
    now -= 43200;
    auto jwks = tokens.jwks();
    check(jwks["keys"].size() == 1 && jwks["keys"][0]["kty"] == "RSA" &&
        !jwks["keys"][0].isMember("d"), "public JWKS only");
}
void malformed_signed_tokens() {
    AccessTokens tokens(rsa, "dev-1", "prometeo", clock_fn);
    auto original = jwt::decode(tokens.issue(admin, Client::admin, thumbprint(test::public_key(ec))));
    auto payload = strict_json(original.get_payload());
    auto mint = [&](Json::Value claims, const std::string& alg = "RS256") {
        auto builder = jwt::create().set_type("JWT").set_key_id("dev-1");
        for (const auto& key : claims.getMemberNames())
            builder.set_payload_claim(key, jwt::claim(claims[key]));
        if (alg == "HS256") return builder.sign(jwt::algorithm::hs256("secret"));
        return builder.sign(jwt::algorithm::rs256("", rsa));
    };
    for (const auto& [field, value] : std::vector<std::pair<std::string, Json::Value>>{
            {"sub", 1}, {"sub", "-1"}, {"iat", "1800000000"}, {"exp", "1800043200"},
            {"role", 1}, {"username", 1}, {"fullName", Json::nullValue},
            {"aud", Json::Value(Json::arrayValue)}, {"exp", Json::Int64(now + 43201)},
            {"iat", Json::Int64(now + 1)}, {"cnf", Json::Value(Json::objectValue)},
            {"iat", static_cast<double>(now)}, {"exp", static_cast<double>(now + 43200)}}) {
        auto claims = payload;
        claims[field] = value;
        rejected([&] { tokens.verify(mint(claims), Client::admin); }, "INVALID_SESSION");
    }
    rejected([&] { tokens.verify(mint(payload, "HS256"), Client::admin); }, "INVALID_SESSION");
}
void numeric_dates_after_2038() {
    auto future = [] { return Timestamp{2200000000}; };
    AccessTokens tokens(rsa, "future", "prometeo", future);
    auto token = tokens.issue(admin, Client::admin, thumbprint(test::public_key(ec)));
    check(tokens.verify(token, Client::admin).expires_at == 2200043200, "64-bit NumericDate");
    DpopVerifier dpop(future, 60);
    check(dpop.validate(test::proof(ec, test::proof_claims(future())), "POST",
        origin + "/api/v1/auth/login").jti == "proof-1", "64-bit proof NumericDate");
}
void ath_and_key_binding() {
    AccessTokens tokens(rsa, "dev-1", "prometeo", clock_fn);
    DpopVerifier verifier(clock_fn, 60);
    auto jkt = thumbprint(test::public_key(ec));
    auto token = tokens.issue(admin, Client::admin, jkt);
    auto claims = test::proof_claims(now, "session-proof", "GET", origin + "/api/v1/auth/session");
    claims["ath"] = sha256url(token);
    auto validate = [&](const std::string& pem, const Json::Value& value) {
        verifier.validate(test::proof(pem, value), "GET", origin + "/api/v1/auth/session", token, jkt);
    };
    validate(ec, claims);
    rejected([&] { validate(test::private_key(), claims); }, "INVALID_DPOP_PROOF");
    claims["ath"] = sha256url(token + "stolen");
    rejected([&] { validate(ec, claims); }, "INVALID_DPOP_PROOF");
    claims.removeMember("ath");
    rejected([&] { validate(ec, claims); }, "INVALID_DPOP_PROOF");
}
void passwords() {
    // Independent vector generated with node:crypto.scrypt (origin parameters).
    const std::string hash =
        "scrypt$131072$8$1$MDEyMzQ1Njc4OWFiY2RlZg==$"
        "B4PuNq585xyXcAj7jK43AB8O5atlIEARSgXZYjmvDhicq2qGduUuvyj10Ozy7mSv0uyEwPX6JlgVZED8Vyggbw==";
    check(verify_password("1234567890@Bc", hash), "compatible Node scrypt");
    check(!verify_password("1234567890@bc", hash), "password case preserved");
    check(!verify_password("1234567890@Bc ", hash), "password whitespace preserved");
    check(!verify_password("test", "scrypt$999999999$8$1$AA==$AA=="), "bounded scrypt parameters");
}
void key_configuration() {
    auto rejects = [](auto operation) {
        try { operation(); } catch (const std::exception&) { return; }
        throw std::runtime_error("accepted invalid server key configuration");
    };
    rejects([] { AccessTokens invalid(ec, "key", "issuer", clock_fn); });
    rejects([] {
        auto key = read_private_key(rsa);
        AccessTokens invalid(public_pem(key.get()), "key", "issuer", clock_fn);
    });
    rejects([] { AccessTokens invalid("not a PEM", "key", "issuer", clock_fn); });
    rejects([] { AccessTokens invalid(rsa, "", "issuer", clock_fn); });
    rejects([] { AccessTokens invalid(rsa, "key", "", clock_fn); });
}
void username_normalization() {
    check(normalize_username(" \tADMIN\r\n") == "admin", "ASCII username trim/lower");
    check(normalize_username("\u00a0ADMIN\uFEFF") == "admin", "Unicode username trim");
    check(normalize_username("\u00c1DMIN") == "\u00e1dmin", "Unicode username lowercase");
    check(normalize_username("ADM\u0130N") == "admi\u0307n", "Unicode full case mapping");
    rejected([] { normalize_username(std::string("\xff", 1)); }, "VALIDATION_ERROR");
}
void service_replay_and_devices() {
    AccessTokens tokens(rsa, "dev-1", "prometeo", clock_fn);
    DpopVerifier dpop(clock_fn, 60);
    Users users;
    users.stored = StoredUser{admin, test::password_hash("admin")};
    Replays replays;
    AuthService service(tokens, dpop, users, replays, clock_fn, origin);
    auto proof = test::proof(ec, test::proof_claims(now));
    auto login = service.login("  ADMIN  ", "admin", Client::admin, proof);
    check(login.session.user.username == "admin", "normalized username");
    rejected([&] { service.login("admin", "admin", Client::admin, proof); }, "DPOP_REPLAY");
    auto device2 = test::private_key();
    auto login2 = service.login("admin", "admin", Client::admin,
        test::proof(device2, test::proof_claims(now)));
    check(login.session.jkt != login2.session.jkt, "independent installations");
    auto claims = test::proof_claims(now, "restore", "GET", origin + "/api/v1/auth/session");
    claims["ath"] = sha256url(login.token);
    auto session_proof = test::proof(ec, claims);
    auto session = service.authenticate("DPoP " + login.token, session_proof, "admin",
        "GET", "/api/v1/auth/session?ignored=1#ignored");
    check(session.expires_at == login.session.expires_at, "no rolling expiration");
    rejected([&] { service.authenticate("DPoP " + login.token, session_proof, "admin",
        "GET", "/api/v1/auth/session"); }, "DPOP_REPLAY");
    auto calls = replays.calls;
    rejected([&] { service.authenticate("Bearer " + login.token, session_proof, "admin",
        "GET", "/api/v1/auth/session"); }, "INVALID_SESSION");
    rejected([&] { service.authenticate("DPoP " + login.token, session_proof, "",
        "GET", "/api/v1/auth/session"); }, "INVALID_SESSION");
    rejected([&] { service.login("admin", "wrong", Client::admin,
        test::proof(ec, test::proof_claims(now, "wrong-password"))); }, "INVALID_CREDENTIALS");
    rejected([&] { service.login("admin", "admin", Client::operational,
        test::proof(ec, test::proof_claims(now, "wrong-client"))); }, "CLIENT_NOT_ALLOWED");
    check(replays.calls == calls, "no replay writes before complete validation");
    claims = test::proof_claims(now, "logout", "POST", origin + "/api/v1/auth/logout");
    claims["ath"] = sha256url(login.token);
    service.authenticate("DPoP " + login.token, test::proof(ec, claims), "admin",
        "POST", "/api/v1/auth/logout");
    check(tokens.verify(login2.token, Client::admin).user.id == 1, "logout does not revoke other device");
    users.stored = StoredUser{waiter, test::password_hash("1234567890@Bc")};
    auto waiter_login = service.login("  DAGUILASTRO ", "1234567890@Bc", Client::operational,
        test::proof(ec, test::proof_claims(now, "waiter-login")));
    check(waiter_login.session.user.role == Role::waiter, "operational fixture service login");
    rejected([&] { service.login("daguilastro", "1234567890@Bc", Client::admin,
        test::proof(ec, test::proof_claims(now, "waiter-wrong-client"))); }, "CLIENT_NOT_ALLOWED");
    rejected([&] { service.login("nobody", "admin", Client::admin,
        test::proof(ec, test::proof_claims(now, "missing-user"))); }, "INVALID_CREDENTIALS");
}
}
int main() {
    int failures = 0;
    for (const auto& [name, run] : std::vector<std::pair<std::string, void(*)()>>{
            {"valid DPoP", valid_dpop}, {"invalid DPoP", invalid_dpop},
            {"RFC7638 thumbprint", thumbprint_vector}, {"RS256/expiry/roles", tokens_and_clients},
            {"typed signed claims", malformed_signed_tokens}, {"NumericDate after 2038", numeric_dates_after_2038},
            {"ath/key binding", ath_and_key_binding},
            {"scrypt compatibility", passwords}, {"private server key config", key_configuration},
            {"username Unicode normalization", username_normalization},
            {"replay/multidevice/service", service_replay_and_devices}}) {
        try { run(); std::cout << "PASS " << name << '\n'; }
        catch (const std::exception& e) { ++failures; std::cerr << "FAIL " << name << ": " << e.what() << '\n'; }
    }
    return failures ? 1 : 0;
}
