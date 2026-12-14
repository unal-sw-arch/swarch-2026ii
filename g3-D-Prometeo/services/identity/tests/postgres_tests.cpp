#include "features/auth/postgres_repository.h"
#include "features/auth/crypto.h"
#include "features/auth/password.h"
#include "features/employees/postgres_employee_repository.h"
#include "features/sessions/postgres_session_repository.h"
#include "features/sessions/session_service.h"
#include <cstdlib>
#include <future>
#include <iostream>
#include <libpq-fe.h>
#include <memory>
#include <openssl/rand.h>
using namespace identity;
namespace {
struct DirectConnection {
    PGconn* handle = nullptr;
    ~DirectConnection() { if (handle) PQfinish(handle); }
};
int create_temporary_user(PGconn* connection, const std::string& username) {
    const char* values[] = {username.c_str()};
    auto result = PQexecParams(connection,
        "INSERT INTO users(name,role,username,password_hash) "
        "VALUES('P2a session integration','admin',$1,'not-a-hash') RETURNING id",
        1, nullptr, values, nullptr, nullptr, 0);
    if (!result || PQresultStatus(result) != PGRES_TUPLES_OK || PQntuples(result) != 1) {
        if (result) PQclear(result);
        throw std::runtime_error("temporary user insert");
    }
    int id = std::stoi(PQgetvalue(result, 0, 0));
    PQclear(result);
    return id;
}
void delete_temporary_user(PGconn* connection, int id) {
    auto id_text = std::to_string(id);
    const char* values[] = {id_text.c_str()};
    for (const auto* sql : {"DELETE FROM sessions WHERE user_id=$1", "DELETE FROM users WHERE id=$1"}) {
        auto result = PQexecParams(connection, sql, 1, nullptr, values, nullptr, nullptr, 0);
        bool succeeded = result && PQresultStatus(result) == PGRES_COMMAND_OK;
        if (result) PQclear(result);
        if (!succeeded) throw std::runtime_error("temporary fixture cleanup incomplete");
    }
}
}
int main() {
    const char* url = std::getenv("IDENTITY_TEST_DATABASE_URL");
    const char* opt_in = std::getenv("IDENTITY_ALLOW_DATABASE_TESTS");
    if (!url || !opt_in || std::string(opt_in) != "1") {
        std::cout << "PENDING PostgreSQL integration: isolated migrated TLS database and explicit opt-in required\n";
        return 77;
    }
    try {
        require_verified_database(url);
        PostgresRepository first(url), second(url);
        if (!first.healthy()) throw std::runtime_error("database health");
        unsigned char random[16];
        if (RAND_bytes(random, sizeof(random)) != 1) throw std::runtime_error("random test id");
        constexpr char hex[] = "0123456789abcdef";
        std::string id = "identity-integration-";
        for (auto byte : random) { id += hex[byte >> 4]; id += hex[byte & 15]; }
        auto now = std::time(nullptr);
        ValidatedProof proof{id, id, now + 61};
        auto a = std::async(std::launch::async, [&] { return first.consume(proof, now); });
        auto b = std::async(std::launch::async, [&] { return second.consume(proof, now); });
        if (static_cast<int>(a.get()) + static_cast<int>(b.get()) != 1)
            throw std::runtime_error("atomic concurrent replay conflict");
        PostgresRepository reopened(url);
        if (reopened.consume(proof, now)) throw std::runtime_error("replay persistence across connections");
        // An expired record may be reused, never a still-valid proof.
        ValidatedProof expired{id, id + "-expired", now - 1};
        if (!first.consume(expired, now)) throw std::runtime_error("expired setup");
        expired.expires_at = now + 61;
        if (!second.consume(expired, now)) throw std::runtime_error("expired row purge");
        // Sessions: two independent rows, collision reported, revocation idempotent.
        auto random_url = [] {
            unsigned char bytes[32];
            if (RAND_bytes(bytes, sizeof(bytes)) != 1) throw std::runtime_error("session sid");
            return base64url({reinterpret_cast<const char*>(bytes), sizeof(bytes)});
        };
        DirectConnection direct{PQconnectdb(url)};
        if (!direct.handle || PQstatus(direct.handle) != CONNECTION_OK ||
            PQsslInUse(direct.handle) != 1) throw std::runtime_error("session direct connection");
        auto user_id = create_temporary_user(direct.handle, id + "-user");
        try {
            PostgresSessionRepository sessions(url);
            auto jkt = random_url();
            Session first_session{{user_id, "P2a", id, Role::admin}, Client::admin,
                static_cast<Timestamp>(now), static_cast<Timestamp>(now) + 43200, jkt, random_url()};
            Session second_session = first_session;
            second_session.sid = random_url();
            if (!sessions.create(first_session) || !sessions.create(second_session))
                throw std::runtime_error("session insert");
            if (sessions.create(first_session)) throw std::runtime_error("session sid conflict");
            auto loaded = sessions.load(first_session.sid);
            if (!loaded || loaded->user_id != user_id || loaded->client != Client::admin ||
                loaded->jkt != jkt || loaded->issued_at != first_session.issued_at ||
                loaded->expires_at != first_session.expires_at || loaded->revoked_at)
                throw std::runtime_error("session load");
            sessions.revoke(first_session.sid, first_session.issued_at + 5);
            sessions.revoke(first_session.sid, first_session.issued_at + 9);
            loaded = sessions.load(first_session.sid);
            auto other = sessions.load(second_session.sid);
            if (!loaded || loaded->revoked_at != first_session.issued_at + 5 ||
                !other || other->revoked_at)
                throw std::runtime_error("session revoke idempotence");
            Session invalid = first_session;
            invalid.sid = random_url();
            invalid.user.id = 2000000000;
            try {
                sessions.create(invalid);
                throw std::runtime_error("session accepted missing user");
            } catch (const AuthError& error) {
                if (error.status != 503) throw;
            }
        } catch (...) {
            try { delete_temporary_user(direct.handle, user_id); }
            catch (const std::exception&) {
                std::cerr << "FAIL temporary fixture cleanup incomplete; inspect isolated database\n";
            }
            throw;
        }
        delete_temporary_user(direct.handle, user_id);
        // Employees: logical deactivation keeps the row, filters login and
        // revokes sessions in the same transaction.
        PostgresEmployeeRepository employees(url);
        auto employee_username = id + "-employee";
        std::vector<int> employee_ids;
        auto employee = employees.create({"Integration Employee", employee_username,
            Role::waiter, hash_password("123456789012")});
        employee_ids.push_back(employee.id);
        auto other_admin = employees.create({"Integration Admin", id + "-admin",
            Role::admin, hash_password("123456789012")});
        employee_ids.push_back(other_admin.id);
        int employee_id = employee.id;
        try {
            auto listed = employees.list();
            bool found = false;
            for (const auto& row : listed) {
                if (row.id == employee_id) {
                    found = row.username == employee_username && row.active &&
                        row.role == Role::waiter;
                }
            }
            if (!found) throw std::runtime_error("employee list");
            PostgresRepository logins(url);
            if (!logins.find(employee_username)) throw std::runtime_error("active login lookup");
            auto employee_sid = random_url();
            Session employee_session{{employee_id, "Integration", employee_username, Role::waiter},
                Client::operational, static_cast<Timestamp>(now),
                static_cast<Timestamp>(now) + 43200, random_url(), employee_sid};
            PostgresSessionRepository sessions(url);
            if (!sessions.create(employee_session)) throw std::runtime_error("employee session");
            auto updated = employees.update(employee_id,
                {{std::string("Renamed Employee")}, Role::admin, std::nullopt},
                static_cast<Timestamp>(now));
            if (!updated || updated->full_name != "Renamed Employee" ||
                updated->role != Role::admin || updated->username != employee_username)
                throw std::runtime_error("employee update");
            auto revoked = sessions.load(employee_sid);
            if (!revoked || !revoked->revoked_at)
                throw std::runtime_error("role change session revocation");
            if (employees.deactivate(employee_id, static_cast<Timestamp>(now)) !=
                Deactivation::deactivated)
                throw std::runtime_error("employee deactivation");
            auto after_deactivation = sessions.load(employee_sid);
            if (!after_deactivation || !after_deactivation->revoked_at)
                throw std::runtime_error("employee session revocation");
            if (logins.find(employee_username))
                throw std::runtime_error("inactive login lookup");
            bool retained = false;
            for (const auto& row : employees.list())
                if (row.id == employee_id) retained = !row.active;
            if (!retained) throw std::runtime_error("logical deactivation row");
            if (employees.deactivate(employee_id, static_cast<Timestamp>(now)) !=
                Deactivation::not_found)
                throw std::runtime_error("inactive employee deactivation");
        } catch (...) {
            for (int created : employee_ids) {
                try { delete_temporary_user(direct.handle, created); }
                catch (const std::exception&) {
                    std::cerr << "FAIL employee fixture cleanup incomplete; inspect isolated database\n";
                }
            }
            throw;
        }
        for (int created : employee_ids) delete_temporary_user(direct.handle, created);
        std::cout << "PASS PostgreSQL atomic replay/persistence/purge/TLS/sessions/employees\n";
    } catch (const std::exception&) {
        std::cerr << "FAIL PostgreSQL integration (details redacted)\n";
        return 1;
    }
}
