#include "features/auth/auth_service.h"
#include "features/auth/crypto.h"
#include "features/auth/password.h"
#include "features/employees/domain.h"
#include "features/employees/employee_service.h"
#include "features/employees/http_controller.h"
#include "features/sessions/session_service.h"
#include "test_keys.h"
#include <iostream>
#include <map>
#include <set>
#include <vector>
using namespace identity;
namespace {
void check(bool value, const std::string& message) {
    if (!value) throw std::runtime_error(message);
}
template<class F> void rejected(F fn, const std::string& code, int status = 0) {
    try { fn(); } catch (const AuthError& error) {
        check(error.what() == code, error.what());
        if (status) check(error.status == status, "unexpected status");
        return;
    }
    throw std::runtime_error("accepted invalid input; expected " + code);
}
Json::Value body(const std::string& json) { return strict_json(json); }

// In-memory mirror of the persistence contract: active filter on login, logical
// deactivation with session revocation, and the last-admin invariant.
struct Store : UserRepository, ReplayRepository, SessionRepository, EmployeeRepository {
    struct Row {
        Employee employee;
        std::string password_hash;
    };
    std::map<int, Row> rows;
    std::set<std::string> used;
    std::map<std::string, StoredSession> sessions;
    int creates = 0, updates = 0, deactivations = 0;

    void seed(Employee employee, std::string password_hash) {
        rows[employee.id] = {employee, std::move(password_hash)};
    }
    int active_admins(int excluding) const {
        int count = 0;
        for (const auto& [id, row] : rows)
            if (id != excluding && row.employee.active && row.employee.role == Role::admin)
                ++count;
        return count;
    }
    std::optional<StoredUser> find(const std::string& username) override {
        for (const auto& [id, row] : rows)
            if (row.employee.active && row.employee.username == username)
                return StoredUser{{row.employee.id, row.employee.full_name,
                    row.employee.username, row.employee.role}, row.password_hash};
        return std::nullopt;
    }
    bool consume(const ValidatedProof& proof, Timestamp now) override {
        return used.insert(proof.jkt + ":" + proof.jti).second;
    }
    bool create(const Session& session) override {
        if (sessions.contains(session.sid)) return false;
        sessions[session.sid] = {session.sid, session.user.id, session.client, session.jkt,
            session.issued_at, session.expires_at, std::nullopt};
        return true;
    }
    std::optional<StoredSession> load(const std::string& sid) override {
        auto found = sessions.find(sid);
        if (found == sessions.end()) return std::nullopt;
        return found->second;
    }
    void revoke(const std::string& sid, Timestamp revoked_at) override {
        auto& row = sessions.at(sid);
        if (!row.revoked_at) row.revoked_at = revoked_at;
    }
    std::vector<Employee> list() override {
        std::vector<Employee> result;
        for (const auto& [id, row] : rows) result.push_back(row.employee);
        return result;
    }
    Employee create(const NewEmployee& employee) override {
        for (const auto& [id, row] : rows)
            if (row.employee.username == employee.username)
                throw AuthError(409, "USERNAME_EXISTS");
        int id = rows.empty() ? 1 : rows.rbegin()->first + 1;
        Employee created{id, employee.full_name, employee.username, employee.role, true};
        rows[id] = {created, employee.password_hash};
        ++creates;
        return created;
    }
    std::optional<Employee> update(int id, const EmployeeUpdate& patch,
        Timestamp revoked_at) override {
        auto found = rows.find(id);
        if (found == rows.end() || !found->second.employee.active) return std::nullopt;
        if (patch.role && found->second.employee.role == Role::admin &&
            *patch.role == Role::waiter && active_admins(id) == 0)
            throw AuthError(409, "LAST_ADMIN");
        bool role_changed = patch.role && found->second.employee.role != *patch.role;
        if (patch.full_name) found->second.employee.full_name = *patch.full_name;
        if (patch.role) found->second.employee.role = *patch.role;
        if (patch.password_hash) found->second.password_hash = *patch.password_hash;
        if (role_changed) {
            for (auto& [sid, session] : sessions)
                if (session.user_id == id && !session.revoked_at)
                    session.revoked_at = revoked_at;
        }
        ++updates;
        return found->second.employee;
    }
    Deactivation deactivate(int id, Timestamp revoked_at) override {
        auto found = rows.find(id);
        if (found == rows.end() || !found->second.employee.active)
            return Deactivation::not_found;
        if (found->second.employee.role == Role::admin && active_admins(id) == 0)
            return Deactivation::last_admin;
        found->second.employee.active = false;
        for (auto& [sid, session] : sessions)
            if (session.user_id == id && !session.revoked_at) session.revoked_at = revoked_at;
        ++deactivations;
        return Deactivation::deactivated;
    }
};
Timestamp now = 1800000000;
const std::string origin = "https://localhost:8443";
const std::string admin_password = "admin";
const std::string waiter_password = "1234567890@Bc";
const std::string rsa = test::private_key(true);
const std::string ec = test::private_key();
Clock clock_fn = [] { return now; };

void validation() {
    auto draft = parse_employee_draft(body(
        R"({"fullName":"Ana Perez","username":"  ANA  ","password":"123456789012","role":"admin"})"));
    validate_employee_draft(draft);
    check(draft.username == "ana" && draft.role == Role::admin, "normalized username");
    for (const auto& json : {
            R"({"fullName":"Ana","username":"ana","password":"123456789012"})",
            R"({"fullName":"Ana","username":"ana","password":"123456789012","role":"cashier"})",
            R"({"fullName":"Ana","username":"ana","password":"123456789012","role":"admin","extra":1})",
            R"({"fullName":7,"username":"ana","password":"123456789012","role":"admin"})"}) {
        rejected([&] { parse_employee_draft(body(json)); }, "VALIDATION_ERROR", 422);
    }
    for (const auto& [json, code] : std::vector<std::pair<std::string, std::string>>{
            {R"({"fullName":"A","username":"ana","password":"123456789012","role":"admin"})", "VALIDATION_ERROR"},
            {R"({"fullName":"Ana","username":"ab","password":"123456789012","role":"admin"})", "VALIDATION_ERROR"},
            {R"({"fullName":"Ana","username":"ana","password":"12345678901","role":"admin"})", "VALIDATION_ERROR"},
            {R"({"fullName":"Ana","username":"ana","password":"123456789012","role":"admin"})", "OK"}}) {
        auto parsed = parse_employee_draft(body(json));
        if (code == "OK") validate_employee_draft(parsed);
        else rejected([&] { validate_employee_draft(parsed); }, code, 422);
    }
    rejected([] { parse_employee_patch(Json::Value(Json::objectValue)); }, "VALIDATION_ERROR", 422);
    rejected([] {
        parse_employee_patch(body(R"({"username":"other"})"));
    }, "VALIDATION_ERROR", 422);
    rejected([] {
        parse_employee_patch(body(R"({"fullName":"Ana","role":"cashier"})"));
    }, "VALIDATION_ERROR", 422);
    auto patch = parse_employee_patch(body(R"({"fullName":"Ana Maria","role":"waiter"})"));
    check(patch.full_name && patch.role && !patch.password, "patch fields");
    auto password_patch = parse_employee_patch(body(R"({"password":"123456789012"})"));
    validate_employee_patch(password_patch);
    rejected([] {
        auto too_short = parse_employee_patch(body(R"({"password":"12345678901"})"));
        validate_employee_patch(too_short);
    }, "VALIDATION_ERROR", 422);
}
void hashing() {
    auto hash = hash_password("1234567890@Bc");
    check(hash.starts_with("scrypt$131072$8$1$"), "source scrypt format");
    check(hash.size() == std::string("scrypt$131072$8$1$").size() + 24 + 1 + 88,
        "salt 16 and key 64 base64");
    check(verify_password("1234567890@Bc", hash), "hash round trip");
    check(!verify_password("1234567890@bc", hash), "password case preserved");
    check(hash_password("1234567890@Bc") != hash, "fresh salt per hash");
    for (const auto& invalid : {std::string{}, std::string(4097, 'x')}) {
        try { hash_password(invalid); throw std::runtime_error("hashed invalid password"); }
        catch (const std::invalid_argument&) {}
    }
}
struct Fixture {
    Store store;
    AccessTokens tokens{rsa, "dev-1", "prometeo", clock_fn};
    DpopVerifier dpop{clock_fn, 60};
    SessionService sessions{store, clock_fn};
    AuthService auth{tokens, dpop, store, store, sessions, clock_fn, origin};
    EmployeeService employees{store, clock_fn};
    Fixture() {
        store.seed({1, "Administrator", "admin", Role::admin, true},
            test::password_hash(admin_password));
        store.seed({2, "Daniel", "daguilastro", Role::waiter, true},
            test::password_hash(waiter_password));
    }
};
void service_rules() {
    Fixture fixture;
    check(fixture.employees.list().size() == 2, "initial listing");
    EmployeeDraft draft{"Ana Perez", "  ANA  ", "123456789012", Role::waiter};
    auto created = fixture.employees.create(draft);
    check(created.id == 3 && created.username == "ana" && created.active, "created employee");
    check(verify_password("123456789012", fixture.store.rows.at(3).password_hash),
        "create stores a verifiable hash");
    check(fixture.employees.list().back().id == 3, "listing ordered by id");
    rejected([&] {
        fixture.employees.create({"Other", "ana", "123456789012", Role::waiter});
    }, "USERNAME_EXISTS", 409);
    auto updated = fixture.employees.update(3,
        parse_employee_patch(body(R"({"fullName":"Ana Maria","role":"admin","password":"abcdefghijkl"})")));
    check(updated.full_name == "Ana Maria" && updated.role == Role::admin &&
        updated.username == "ana", "updated mutable fields");
    check(verify_password("abcdefghijkl", fixture.store.rows.at(3).password_hash),
        "password update rehashes");
    rejected([&] {
        fixture.employees.update(999, parse_employee_patch(body(R"({"fullName":"Nobody"})")));
    }, "EMPLOYEE_NOT_FOUND", 404);
    rejected([&] { fixture.employees.deactivate(1, 1); }, "SELF_DEACTIVATION", 409);
    rejected([&] { fixture.employees.deactivate(99, 999); }, "EMPLOYEE_NOT_FOUND", 404);
    fixture.employees.deactivate(1, 3);
    check(!fixture.store.rows.at(3).employee.active, "deactivation is logical");
    check(fixture.employees.list().size() == 3, "inactive rows are retained");
    rejected([&] {
        fixture.employees.update(3, parse_employee_patch(body(R"({"fullName":"Gone"})")));
    }, "EMPLOYEE_NOT_FOUND", 404);
    rejected([&] { fixture.employees.deactivate(1, 3); }, "EMPLOYEE_NOT_FOUND", 404);
}
void last_admin_and_inactive_login() {
    Fixture fixture;
    // Concurrent-deactivation equivalent: the requester is no longer an active
    // administrator, so the target is the last one.
    rejected([&] { fixture.employees.deactivate(99, 1); }, "LAST_ADMIN", 409);
    rejected([&] {
        fixture.employees.update(1, parse_employee_patch(body(R"({"role":"waiter"})")));
    }, "LAST_ADMIN", 409);
    fixture.employees.deactivate(1, 2);
    rejected([&] {
        fixture.auth.login("daguilastro", waiter_password, Client::operational,
            test::proof(ec, test::proof_claims(now, "inactive-login")));
    }, "INVALID_CREDENTIALS", 401);
}
void role_change_revokes_sessions() {
    Fixture fixture;
    fixture.store.seed({4, "Second Admin", "second", Role::admin, true},
        test::password_hash(admin_password));
    auto login = fixture.auth.login("admin", admin_password, Client::admin,
        test::proof(ec, test::proof_claims(now, "role-login")));
    auto updated = fixture.employees.update(1,
        parse_employee_patch(body(R"({"role":"waiter"})")));
    check(updated.role == Role::waiter, "role changed");
    check(fixture.store.sessions.at(login.session.sid).revoked_at == now,
        "role change revokes existing sessions in the same operation");
    auto claims = test::proof_claims(now, "role-after", "GET", origin + "/api/v1/auth/session");
    claims["ath"] = sha256url(login.token);
    rejected([&] {
        fixture.auth.authenticate("DPoP " + login.token, test::proof(ec, claims),
            "admin", "GET", "/api/v1/auth/session");
    }, "INVALID_SESSION", 401);
    // Re-sending the same role is a no-op and must not revoke the new session.
    auto again = fixture.auth.login("second", admin_password, Client::admin,
        test::proof(ec, test::proof_claims(now, "role-login-2")));
    fixture.employees.update(4, parse_employee_patch(body(R"({"role":"admin"})")));
    check(fixture.store.sessions.at(again.session.sid).revoked_at == std::nullopt,
        "unchanged role keeps sessions");
}
void deactivation_revokes_sessions() {
    Fixture fixture;
    auto login = fixture.auth.login("daguilastro", waiter_password, Client::operational,
        test::proof(ec, test::proof_claims(now, "waiter-login")));
    check(fixture.store.sessions.at(login.session.sid).revoked_at == std::nullopt,
        "session active before deactivation");
    fixture.employees.deactivate(1, 2);
    check(fixture.store.sessions.at(login.session.sid).revoked_at == now,
        "deactivation revokes every session in the same operation");
    auto claims = test::proof_claims(now, "after-deactivation", "GET",
        origin + "/api/v1/auth/session");
    claims["ath"] = sha256url(login.token);
    rejected([&] {
        fixture.auth.authenticate("DPoP " + login.token, test::proof(ec, claims),
            "operational", "GET", "/api/v1/auth/session");
    }, "INVALID_SESSION", 401);
}
std::string proof_for(const std::string& token, const std::string& jti,
    const std::string& method, const std::string& path) {
    auto claims = test::proof_claims(now, jti, method, origin + path);
    claims["ath"] = sha256url(token);
    return test::proof(ec, claims);
}
drogon::HttpRequestPtr request(const std::string& token, const std::string& client,
    const std::string& method, const std::string& path, const std::string& json = {}) {
    static int counter = 0;
    auto req = drogon::HttpRequest::newHttpRequest();
    req->setMethod(method == "GET" ? drogon::Get : method == "POST" ? drogon::Post :
        method == "PATCH" ? drogon::Patch : drogon::Delete);
    req->setPath(path);
    req->addHeader("authorization", "DPoP " + token);
    req->addHeader("x-prometeo-client", client);
    req->addHeader("dpop", proof_for(token, "http-" + std::to_string(++counter), method, path));
    if (!json.empty()) {
        req->addHeader("content-type", "application/json");
        req->setBody(json);
    }
    return req;
}
void expect(const drogon::HttpResponsePtr& response, int status, const std::string& code = "") {
    if (static_cast<int>(response->statusCode()) != status)
        throw std::runtime_error("unexpected status " +
            std::to_string(response->statusCode()));
    check(response->getHeader("cache-control") == "no-store", "no-store");
    if (!code.empty()) {
        auto json = strict_json(std::string(response->body()));
        check(json.size() == 1 && json["error"] == code, "redacted error");
    }
}
void http_contract() {
    Fixture fixture;
    WorkerPool pool;
    EmployeeHttpController controller(fixture.auth, fixture.employees, pool);
    auto admin = fixture.auth.login("admin", admin_password, Client::admin,
        test::proof(ec, test::proof_claims(now, "http-admin-login")));
    auto waiter = fixture.auth.login("daguilastro", waiter_password, Client::operational,
        test::proof(ec, test::proof_claims(now, "http-waiter-login")));
    const std::string base = "/api/v1/identity/admin/employees";
    auto no_auth = drogon::HttpRequest::newHttpRequest();
    no_auth->setPath(base);
    expect(controller.handle(no_auth), 401, "INVALID_SESSION");
    expect(controller.handle(request(waiter.token, "operational", "GET", base)),
        403, "ADMIN_REQUIRED");
    auto listed = controller.handle(request(admin.token, "admin", "GET", base));
    expect(listed, 200);
    auto listing = *listed->getJsonObject();
    check(listing["employees"].size() == 2 &&
        listing["employees"][0]["id"] == 1 && listing["employees"][1]["id"] == 2,
        "ordered listing");
    check(listing["employees"][0].isMember("active") &&
        listing["employees"][0]["fullName"] == "Administrator", "employee shape");
    auto created = controller.handle(request(admin.token, "admin", "POST", base,
        R"({"fullName":"Ana Perez","username":" ANA ","password":"123456789012","role":"waiter"})"));
    expect(created, 201);
    auto employee = (*created->getJsonObject())["employee"];
    check(employee["id"] == 3 && employee["username"] == "ana" &&
        employee["role"] == "waiter" && employee["active"].asBool(), "created shape");
    expect(controller.handle(request(admin.token, "admin", "POST", base,
        R"({"fullName":"Other","username":"ana","password":"123456789012","role":"waiter"})")),
        409, "USERNAME_EXISTS");
    for (const auto& invalid : {
            R"({"fullName":"A","username":"abc","password":"123456789012","role":"waiter"})",
            R"({"fullName":"Ana","username":"ab","password":"123456789012","role":"waiter"})",
            R"({"fullName":"Ana","username":"abc","password":"12345678901","role":"waiter"})",
            R"({"fullName":"Ana","username":"abc","password":"123456789012","role":"cashier"})",
            R"({"fullName":"Ana","username":"abc","password":"123456789012","role":"waiter","x":1})"}) {
        expect(controller.handle(request(admin.token, "admin", "POST", base, invalid)),
            422, "VALIDATION_ERROR");
    }
    expect(controller.handle(request(admin.token, "admin", "POST", base, "{")),
        400, "INVALID_JSON");
    auto patched = controller.handle(request(admin.token, "admin", "PATCH", base + "/3",
        R"({"fullName":"Ana Maria","password":"abcdefghijkl"})"));
    expect(patched, 200);
    check((*patched->getJsonObject())["employee"]["fullName"] == "Ana Maria" &&
        (*patched->getJsonObject())["employee"]["role"] == "waiter", "patched shape");
    expect(controller.handle(request(admin.token, "admin", "PATCH", base + "/3",
        R"({"username":"other"})")), 422, "VALIDATION_ERROR");
    expect(controller.handle(request(admin.token, "admin", "PATCH", base + "/999",
        R"({"fullName":"Nobody"})")), 404, "EMPLOYEE_NOT_FOUND");
    expect(controller.handle(request(admin.token, "admin", "PATCH", base + "/zero",
        R"({"fullName":"Nobody"})")), 404, "EMPLOYEE_NOT_FOUND");
    // The only active administrator cannot be demoted by PATCH either.
    expect(controller.handle(request(admin.token, "admin", "PATCH", base + "/1",
        R"({"role":"waiter"})")), 409, "LAST_ADMIN");
    expect(controller.handle(request(admin.token, "admin", "DELETE", base + "/1")),
        409, "SELF_DEACTIVATION");
    auto removed = controller.handle(request(admin.token, "admin", "DELETE", base + "/2"));
    expect(removed, 204);
    check(removed->body().empty(), "delete body");
    check(!fixture.store.rows.at(2).employee.active, "http delete is logical");
    check(fixture.store.sessions.at(waiter.session.sid).revoked_at == now,
        "http delete revokes sessions");
    auto after = controller.handle(request(admin.token, "admin", "GET", base));
    expect(after, 200);
    auto rows = (*after->getJsonObject())["employees"];
    check(rows.size() == 3 && rows[0]["id"] == 1 && rows[1]["id"] == 2 &&
        !rows[1]["active"].asBool() && rows[2]["id"] == 3 && rows[2]["active"].asBool(),
        "listing includes inactive");
    expect(controller.handle(request(admin.token, "admin", "DELETE", base + "/2")),
        404, "EMPLOYEE_NOT_FOUND");
}
}
int main() {
    int failures = 0;
    for (const auto& [name, run] : std::vector<std::pair<std::string, void(*)()>>{
            {"employee validation", validation}, {"scrypt hash round trip", hashing},
            {"service listing/create/update/deactivate", service_rules},
            {"last admin and inactive login", last_admin_and_inactive_login},
            {"role change revokes sessions", role_change_revokes_sessions},
            {"deactivation revokes sessions", deactivation_revokes_sessions},
            {"HTTP admin employee contract", http_contract}}) {
        try { run(); std::cout << "PASS " << name << '\n'; }
        catch (const std::exception& e) { ++failures; std::cerr << "FAIL " << name << ": " << e.what() << '\n'; }
    }
    return failures ? 1 : 0;
}
