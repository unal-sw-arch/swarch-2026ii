#include "features/auth/auth_service.h"
#include "features/auth/crypto.h"
#include "test_keys.h"
#include <iostream>
#include <set>
#include <vector>

using namespace identity;
namespace {
void check(bool valid, const char* message) {
    if (!valid) throw std::runtime_error(message);
}
template<class F> void rejected(F operation, const std::string& code) {
    try { operation(); }
    catch (const AuthError& error) {
        check(error.status == 401 && error.what() == code, "unexpected rejection");
        return;
    }
    throw std::runtime_error("accepted request expected to fail");
}
struct Sessions : SessionRepository {
    std::optional<StoredSession> row;
    int reads = 0;
    bool create(const Session& session) override {
        row = StoredSession{session.sid, session.user.id, session.client, session.jkt,
            session.issued_at, session.expires_at, std::nullopt};
        return true;
    }
    std::optional<StoredSession> load(const std::string& sid) override {
        ++reads;
        return row && row->sid == sid ? row : std::nullopt;
    }
    void revoke(const std::string& sid, Timestamp now) override {
        check(row && row->sid == sid, "revoking unknown sid");
        if (!row->revoked_at) row->revoked_at = now;
    }
};
struct Users : UserRepository {
    std::optional<StoredUser> find(const std::string&) override { return std::nullopt; }
};
struct Replays : ReplayRepository {
    std::set<std::string> used;
    std::string paused_jti;
    std::function<void()> while_paused;
    bool consume(const ValidatedProof& proof, Timestamp) override {
        // Deterministic fake scheduling barrier: AuthService has already read
        // and accepted the active row, but this request cannot finish until
        // the nested request completes. No threads, sleeps or timing guesses.
        if (proof.jti == paused_jti && while_paused) {
            auto resume_after = std::move(while_paused);
            while_paused = {};
            resume_after();
        }
        return used.insert(proof.jti).second;
    }
};
struct Fixture {
    const Timestamp now = 1800000000;
    const std::string origin = "https://localhost:8443";
    const std::string ec = test::private_key();
    Clock clock = [this] { return now; };
    AccessTokens tokens{test::private_key(true), "interleaving", "prometeo", clock};
    DpopVerifier dpop{clock, 60};
    Users users;
    Sessions repository;
    Replays replays;
    SessionService sessions{repository, clock};
    AuthService service{tokens, dpop, users, replays, sessions, clock, origin};
    std::string token;
    Fixture() {
        token = tokens.issue({1, "admin", "admin", Role::admin}, Client::admin,
            thumbprint(test::public_key(ec)), SessionService::new_identifier());
        repository.create(tokens.verify(token, Client::admin));
    }
    std::string proof(const std::string& jti, bool logout = false) {
        auto claims = test::proof_claims(now, jti, logout ? "POST" : "GET",
            origin + (logout ? "/api/v1/auth/logout" : "/api/v1/auth/session"));
        claims["ath"] = sha256url(token);
        return test::proof(ec, claims);
    }
    Session restore(const std::string& jti) {
        return service.authenticate("DPoP " + token, proof(jti), "admin",
            "GET", "/api/v1/auth/session");
    }
    Session logout(const std::string& jti) {
        return service.logout("DPoP " + token, proof(jti, true), "admin",
            "POST", "/api/v1/auth/logout");
    }
};
void active_read_can_finish_after_logout() {
    Fixture f;
    bool logout_completed = false;
    f.replays.paused_jti = "pending-get";
    f.replays.while_paused = [&] {
        check(f.repository.reads == 1, "pending request did not read active session first");
        f.logout("logout");
        check(f.repository.row->revoked_at == f.now, "logout has not revoked the row");
        logout_completed = true;
    };
    auto restored = f.restore("pending-get");
    check(logout_completed && restored.user.id == 1, "authorized request was cancelled");
    rejected([&] { f.restore("new-get"); }, "INVALID_SESSION");
}
void overlapping_logouts_can_both_finish() {
    Fixture f;
    bool second_completed = false;
    f.replays.paused_jti = "pending-logout";
    f.replays.while_paused = [&] {
        f.logout("second-logout");
        second_completed = true;
    };
    f.logout("pending-logout");
    check(second_completed && f.repository.row->revoked_at == f.now,
        "overlapping logout did not finish idempotently");
    rejected([&] { f.logout("sequential-logout"); }, "INVALID_SESSION");
}
void active_read_does_not_bypass_replay_validation() {
    Fixture f;
    f.replays.used.insert("already-used");
    f.replays.paused_jti = "already-used";
    bool logout_completed = false;
    f.replays.while_paused = [&] {
        f.logout("logout");
        logout_completed = true;
    };
    rejected([&] { f.restore("already-used"); }, "DPOP_REPLAY");
    check(logout_completed, "interleaving did not reach logout");
    rejected([&] { f.restore("new-get"); }, "INVALID_SESSION");
}
}
int main() {
    int failures = 0;
    for (const auto& [name, run] : std::vector<std::pair<std::string, void(*)()>>{
            {"authorized read finishes after logout", active_read_can_finish_after_logout},
            {"two overlapping logouts finish", overlapping_logouts_can_both_finish},
            {"active read still requires replay validation", active_read_does_not_bypass_replay_validation}}) {
        try { run(); std::cout << "PASS " << name << '\n'; }
        catch (const std::exception& error) {
            ++failures;
            std::cerr << "FAIL " << name << ": " << error.what() << '\n';
        }
    }
    return failures ? 1 : 0;
}
