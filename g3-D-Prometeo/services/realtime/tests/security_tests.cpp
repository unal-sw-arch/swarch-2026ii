#include "fixtures.h"
#include "features/auth/authenticator.h"
#include <iostream>
#include <string>

using namespace realtime;

namespace {
void check(bool ok, const std::string& message) {
    if (!ok) throw std::runtime_error(message);
}

struct Harness {
    fixture::Fixture fixture;
    Tokens tokens{fixture.public_key(), "test", "issuer", [this] { return fixture.now; }};
    DpopVerifier dpop{[this] { return fixture.now; }, 60};
    ReplayGuard replay{[this] { return fixture.now; }, 60};
    fixture::FakeStatus status;
    Authenticator auth{tokens, dpop, replay, status, "wss://example.test",
        [this] { return fixture.now; }};

    std::string header(const std::string& token) const { return "DPoP " + token; }
    RealtimeSession accept(const std::string& authorization, const std::string& proof) {
        return auth.authenticate(authorization, proof, kWsPath);
    }
    void reject(const std::string& authorization, const std::string& proof,
        const std::string& message) {
        try {
            accept(authorization, proof);
        } catch (const AuthError&) {
            return;
        }
        throw std::runtime_error(message);
    }
};

void valid_pairs() {
    Harness admin;
    admin.status.value = fixture::active_session(admin.fixture, {});
    auto token = admin.fixture.token();
    auto session = admin.accept(admin.header(token), admin.fixture.proof(token));
    check(session.user_id == 1 && session.username == "admin" &&
          session.role == Role::admin && session.client == Client::admin, "admin session");

    Harness operational;
    fixture::TokenOptions options;
    options.aud = "operational";
    options.role = "waiter";
    options.username = "waiter";
    options.full_name = "Waiter";
    operational.status.value = fixture::active_session(operational.fixture, options);
    token = operational.fixture.token(options);
    session = operational.accept(operational.header(token), operational.fixture.proof(token));
    check(session.role == Role::waiter && session.client == Client::operational,
          "operational session");
}

void invalid_tokens() {
    Harness h;
    h.status.value = fixture::active_session(h.fixture, {});
    auto token = h.fixture.token();
    h.reject("Bearer " + token, h.fixture.proof(token), "Bearer must not be accepted");
    h.reject("", h.fixture.proof(token), "missing authorization must fail");
    h.reject(h.header(token), "", "missing proof must fail");

    fixture::TokenOptions wrong_signer;
    auto other_rsa = fixture::private_key(true);
    auto forged = h.fixture.token(wrong_signer, other_rsa);
    h.reject(h.header(forged), h.fixture.proof(forged), "wrong RS256 signature must fail");

    fixture::TokenOptions role_mismatch;
    role_mismatch.role = "waiter";
    h.reject(h.header(h.fixture.token(role_mismatch)),
        h.fixture.proof(h.fixture.token(role_mismatch)), "aud/role mismatch must fail");

    fixture::TokenOptions unknown_audience;
    unknown_audience.aud = "cloud";
    h.reject(h.header(h.fixture.token(unknown_audience)),
        h.fixture.proof(h.fixture.token(unknown_audience)), "unknown audience must fail");

    fixture::TokenOptions expired;
    expired.iat = h.fixture.now - 44000;
    expired.expires = h.fixture.now - 800;
    h.reject(h.header(h.fixture.token(expired)), h.fixture.proof(h.fixture.token(expired)),
        "expired token must fail");

    fixture::TokenOptions wrong_duration;
    wrong_duration.expires = wrong_duration.iat + 60;
    h.reject(h.header(h.fixture.token(wrong_duration)),
        h.fixture.proof(h.fixture.token(wrong_duration)), "non-12h token must fail");

    fixture::TokenOptions wrong_kid;
    wrong_kid.kid = "other";
    h.reject(h.header(h.fixture.token(wrong_kid)), h.fixture.proof(h.fixture.token(wrong_kid)),
        "wrong kid must fail");

    fixture::TokenOptions wrong_issuer;
    wrong_issuer.issuer = "other";
    h.reject(h.header(h.fixture.token(wrong_issuer)),
        h.fixture.proof(h.fixture.token(wrong_issuer)), "wrong issuer must fail");

    fixture::TokenOptions no_cnf;
    no_cnf.include_cnf = false;
    h.reject(h.header(h.fixture.token(no_cnf)), h.fixture.proof(h.fixture.token(no_cnf)),
        "missing cnf must fail");

    fixture::TokenOptions no_sid;
    no_sid.include_sid = false;
    h.reject(h.header(h.fixture.token(no_sid)), h.fixture.proof(h.fixture.token(no_sid)),
        "missing sid must fail");

    fixture::TokenOptions short_sid;
    short_sid.sid = "short";
    h.reject(h.header(h.fixture.token(short_sid)), h.fixture.proof(h.fixture.token(short_sid)),
        "short sid must fail");

    fixture::TokenOptions bad_subject;
    bad_subject.sub = "0";
    h.reject(h.header(h.fixture.token(bad_subject)),
        h.fixture.proof(h.fixture.token(bad_subject)), "non-positive subject must fail");
}

void invalid_proofs() {
    Harness h;
    h.status.value = fixture::active_session(h.fixture, {});
    auto token = h.fixture.token();

    fixture::ProofOptions wrong_url;
    wrong_url.htu = "wss://attacker.test/api/v1/realtime";
    h.reject(h.header(token), h.fixture.proof(token, wrong_url), "wrong htu must fail");

    fixture::ProofOptions wrong_method;
    wrong_method.method = "POST";
    h.reject(h.header(token), h.fixture.proof(token, wrong_method), "wrong htm must fail");

    fixture::TokenOptions other_options;
    other_options.full_name = "Other";
    auto other_token = h.fixture.token(other_options);
    h.reject(h.header(token), h.fixture.proof(other_token), "wrong ath must fail");

    fixture::ProofOptions stale;
    stale.iat = h.fixture.now - 61;
    h.reject(h.header(token), h.fixture.proof(token, stale), "stale proof must fail");

    fixture::ProofOptions future;
    future.iat = h.fixture.now + 1;
    h.reject(h.header(token), h.fixture.proof(token, future), "future proof must fail");

    fixture::ProofOptions no_jti;
    no_jti.include_jti = false;
    h.reject(h.header(token), h.fixture.proof(token, no_jti), "missing jti must fail");

    auto other_ec = fixture::private_key(false);
    fixture::ProofOptions options;
    h.reject(h.header(token), h.fixture.proof(token, options, other_ec),
        "proof from another installation must fail");

    fixture::ProofOptions private_jwk;
    private_jwk.include_private_jwk = true;
    h.reject(h.header(token), h.fixture.proof(token, private_jwk), "private jwk must fail");

    fixture::ProofOptions bad_signature;
    h.reject(h.header(token), h.fixture.proof(token, bad_signature, other_ec, h.fixture.ec),
        "invalid ES256 signature must fail");
}

void identity_failures() {
    Harness h;
    auto token = h.fixture.token();
    auto proof = h.fixture.proof(token);
    h.reject(h.header(token), proof, "unavailable identity must fail");
    check(h.status.calls == 1, "identity consulted after valid proof");

    auto active = fixture::active_session(h.fixture, {});
    h.status.value = active;
    h.reject(h.header(token), proof, "replayed proof must fail");
    check(h.status.calls == 1, "replay rejected before identity lookup");

    Harness client_mismatch;
    client_mismatch.status.value = active;
    client_mismatch.status.value->client = "operational";
    token = client_mismatch.fixture.token();
    client_mismatch.reject(client_mismatch.header(token), client_mismatch.fixture.proof(token),
        "client mismatch must fail");

    Harness user_mismatch;
    user_mismatch.status.value = active;
    user_mismatch.status.value->user_id = 2;
    token = user_mismatch.fixture.token();
    user_mismatch.reject(user_mismatch.header(token), user_mismatch.fixture.proof(token),
        "user mismatch must fail");

    Harness username_mismatch;
    username_mismatch.status.value = active;
    username_mismatch.status.value->username = "other";
    token = username_mismatch.fixture.token();
    username_mismatch.reject(username_mismatch.header(token),
        username_mismatch.fixture.proof(token), "username mismatch must fail");

    Harness expiry_mismatch;
    expiry_mismatch.status.value = active;
    expiry_mismatch.status.value->expires_at += 1;
    token = expiry_mismatch.fixture.token();
    expiry_mismatch.reject(expiry_mismatch.header(token),
        expiry_mismatch.fixture.proof(token), "expiry mismatch must fail");

    Harness expired_session;
    expired_session.status.value = active;
    expired_session.status.value->expires_at = expired_session.fixture.now;
    token = expired_session.fixture.token();
    expired_session.reject(expired_session.header(token),
        expired_session.fixture.proof(token), "expired identity session must fail");
}

void path_binding() {
    Harness h;
    h.status.value = fixture::active_session(h.fixture, {});
    auto token = h.fixture.token();
    try {
        h.auth.authenticate(h.header(token), h.fixture.proof(token), "/api/v1/other");
    } catch (const AuthError&) {
        return;
    }
    throw std::runtime_error("unexpected path must fail");
}
}

int main() {
    try {
        valid_pairs();
        invalid_tokens();
        invalid_proofs();
        identity_failures();
        path_binding();
        std::cout << "security passed\n";
    } catch (const std::exception& error) {
        std::cerr << error.what() << '\n';
        return 1;
    }
}
