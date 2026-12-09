#include "features/auth/crypto.h"
#include "features/sessions/session_service.h"
#include <iostream>
#include <set>
using namespace identity;
namespace {
void check(bool value, const char* message) { if (!value) throw std::runtime_error(message); }
const std::string sid = "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA";
const std::string jkt = "BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB";
const User admin{1, "Administrator", "admin", Role::admin};
StoredSession stored() { return {sid, 1, Client::admin, jkt, 100, 200, std::nullopt}; }
Session presented() { return {admin, Client::admin, 100, 200, jkt, sid}; }
void identifiers_are_csprng_base64url() {
    auto first = SessionService::new_identifier(), second = SessionService::new_identifier();
    check(first.size() == 43 && unbase64url(first).size() == 32, "43-char base64url sid");
    check(second.size() == 43 && unbase64url(second).size() == 32, "43-char base64url sid");
    check(first != second, "fresh random identifier");
}
void validity_requires_matching_active_row() {
    check(session_is_active(stored(), presented(), 150), "active row");
    check(session_is_active(stored(), presented(), 199), "last valid second");
    check(!session_is_active(stored(), presented(), 200), "expired at boundary");
    check(!session_is_active(stored(), presented(), 201), "expired after boundary");
    auto revoked = stored();
    revoked.revoked_at = 120;
    check(!session_is_active(revoked, presented(), 150), "revoked row");
    auto wrong_user = stored();
    wrong_user.user_id = 2;
    check(!session_is_active(wrong_user, presented(), 150), "sub mismatch");
    auto wrong_client = stored();
    wrong_client.client = Client::operational;
    check(!session_is_active(wrong_client, presented(), 150), "aud mismatch");
    auto wrong_jkt = stored();
    wrong_jkt.jkt = "CCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCC";
    check(!session_is_active(wrong_jkt, presented(), 150), "jkt mismatch");
    auto wrong_sid = stored();
    wrong_sid.sid = "DDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDD";
    check(!session_is_active(wrong_sid, presented(), 150), "sid mismatch");
    auto wrong_issued = stored();
    wrong_issued.issued_at = 101;
    check(!session_is_active(wrong_issued, presented(), 150), "iat mismatch");
    auto wrong_expiry = stored();
    wrong_expiry.expires_at = 201;
    check(!session_is_active(wrong_expiry, presented(), 150), "exp mismatch");
    check(!session_is_active(stored(), presented(), 99), "issued in future");
}
}
int main() {
    int failures = 0;
    for (const auto& [name, run] : std::vector<std::pair<std::string, void(*)()>>{
            {"CSPRNG sid", identifiers_are_csprng_base64url},
            {"session validity", validity_requires_matching_active_row}}) {
        try { run(); std::cout << "PASS " << name << '\n'; }
        catch (const std::exception& e) { ++failures; std::cerr << "FAIL " << name << ": " << e.what() << '\n'; }
    }
    return failures ? 1 : 0;
}
