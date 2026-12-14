#include "features/sessions/revocation_event.h"
#include "features/sessions/revocation_publisher.h"
#include <iostream>
using namespace identity;
namespace {
void check(bool value, const char* message) { if (!value) throw std::runtime_error(message); }
const User admin{1, "Administrator", "admin", Role::admin};
Session admin_session() {
    return {admin, Client::admin, 100, 200, "secret-jkt", std::string(43, 'A')};
}
void exact_envelope() {
    auto session = admin_session();
    auto event = session_revoked_event(session, 1700000000);
    check(event.size() == 4, "exactly four fields");
    check(event["sid"].isString() && event["sid"].asString() == session.sid, "revoked sid");
    check(event["userId"].isInt() && event["userId"].asInt() == 1, "integer userId");
    check(event["client"].isString() && event["client"].asString() == "admin", "admin client");
    check(event["revokedAt"].asString() == "2023-11-14T22:13:20Z", "RFC3339 UTC revokedAt");
    check(!event.isMember("token") && !event.isMember("jkt") &&
          !event.isMember("accessToken"), "no credentials in envelope");
    session.user.id = 7;
    session.client = Client::operational;
    auto operational = session_revoked_event(session, 1800000000);
    check(operational["userId"].asInt() == 7 &&
          operational["client"].asString() == "operational", "operational client");
    check(operational["revokedAt"].asString() == "2027-01-15T08:00:00Z", "epoch boundary");
}
void disabled_publisher_is_inert() {
    NullRevocationPublisher publisher;
    auto event = session_revoked_event(admin_session(), 1700000000);
    publisher.publish(event);
    check(&null_revocation_publisher() == &null_revocation_publisher(), "stable disabled publisher");
}
}
int main() {
    int failures = 0;
    for (const auto& [name, run] : std::vector<std::pair<std::string, void(*)()>>{
            {"session revocation envelope", exact_envelope},
            {"disabled revocation publisher", disabled_publisher_is_inert}}) {
        try { run(); std::cout << "PASS " << name << '\n'; }
        catch (const std::exception& e) { ++failures; std::cerr << "FAIL " << name << ": " << e.what() << '\n'; }
    }
    return failures ? 1 : 0;
}
