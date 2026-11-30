#include "postgres_employee_repository.h"
#include <charconv>
#include <libpq-fe.h>
#include <memory>
#include <vector>
namespace identity {
namespace {
using Connection = std::unique_ptr<PGconn, decltype(&PQfinish)>;
using Result = std::unique_ptr<PGresult, decltype(&PQclear)>;
// Serializes decisions that depend on the global set of active administrators
// (last-admin checks), including across service processes.
constexpr int kEmployeeAdminLock = 724001;
[[noreturn]] void unavailable() { throw AuthError(503, "DATABASE_UNAVAILABLE"); }
Result execute(PGconn* conn, const char* sql, const std::vector<const char*>& params = {}) {
    Result result(PQexecParams(conn, sql, params.size(), nullptr, params.data(),
        nullptr, nullptr, 0), PQclear);
    if (!result || (PQresultStatus(result.get()) != PGRES_COMMAND_OK &&
            PQresultStatus(result.get()) != PGRES_TUPLES_OK)) unavailable();
    return result;
}
Connection connect(const std::string& conninfo) {
    const char* names[] = {"dbname", "connect_timeout", "options", nullptr};
    const char* values[] = {conninfo.c_str(), "5",
        "-c statement_timeout=5000 -c lock_timeout=3000", nullptr};
    Connection conn(PQconnectdbParams(names, values, 1), PQfinish);
    if (!conn || PQstatus(conn.get()) != CONNECTION_OK || PQsslInUse(conn.get()) != 1)
        unavailable();
    return conn;
}
std::string text_column(PGresult* rows, int row, int column) {
    if (PQgetisnull(rows, row, column)) unavailable();
    return PQgetvalue(rows, row, column);
}
int int_column(PGresult* rows, int row, int column) {
    auto value = text_column(rows, row, column);
    int parsed = 0;
    auto [end, error] = std::from_chars(value.data(), value.data() + value.size(), parsed);
    if (error != std::errc{} || end != value.data() + value.size() || parsed <= 0)
        unavailable();
    return parsed;
}
Role role_column(PGresult* rows, int row, int column) {
    auto value = text_column(rows, row, column);
    if (value == "admin") return Role::admin;
    if (value == "waiter") return Role::waiter;
    unavailable();
}
bool boolean_column(PGresult* rows, int row, int column) {
    auto value = text_column(rows, row, column);
    if (value == "t") return true;
    if (value == "f") return false;
    unavailable();
}
Employee read_employee(PGresult* rows, int row) {
    return {int_column(rows, row, 0), text_column(rows, row, 1),
        text_column(rows, row, 2), role_column(rows, row, 3),
        boolean_column(rows, row, 4)};
}
constexpr const char* kEmployeeColumns = "SELECT id,name,username,role,active FROM users";
bool has_other_active_admin(PGconn* conn, int id) {
    auto id_text = std::to_string(id);
    auto rows = execute(conn,
        "SELECT EXISTS(SELECT 1 FROM users WHERE role='admin' AND active=TRUE AND id<>$1)",
        {id_text.c_str()});
    return boolean_column(rows.get(), 0, 0);
}
void lock_employees(PGconn* conn) {
    auto key = std::to_string(kEmployeeAdminLock);
    execute(conn, "SELECT pg_advisory_xact_lock($1)", {key.c_str()});
}
}  // namespace
std::vector<Employee> PostgresEmployeeRepository::list() {
    auto conn = connect(conninfo_);
    auto rows = execute(conn.get(), (std::string(kEmployeeColumns) + " ORDER BY id").c_str());
    std::vector<Employee> employees;
    for (int row = 0; row < PQntuples(rows.get()); ++row)
        employees.push_back(read_employee(rows.get(), row));
    return employees;
}
Employee PostgresEmployeeRepository::create(const NewEmployee& employee) {
    auto conn = connect(conninfo_);
    auto role = text(employee.role);
    const char* params[] = {employee.full_name.c_str(), role.c_str(),
        employee.username.c_str(), employee.password_hash.c_str()};
    Result rows(PQexecParams(conn.get(),
        "INSERT INTO users(name,role,username,password_hash,active) "
        "VALUES($1,$2,$3,$4,TRUE) RETURNING id,name,username,role,active",
        4, nullptr, params, nullptr, nullptr, 0), PQclear);
    if (!rows) unavailable();
    if (PQresultStatus(rows.get()) != PGRES_TUPLES_OK) {
        auto state = PQresultErrorField(rows.get(), PG_DIAG_SQLSTATE);
        if (state && std::string(state) == "23505")
            throw AuthError(409, "USERNAME_EXISTS");
        unavailable();
    }
    if (PQntuples(rows.get()) != 1) unavailable();
    return read_employee(rows.get(), 0);
}
std::optional<Employee> PostgresEmployeeRepository::update(int id, const EmployeeUpdate& patch,
    Timestamp revoked_at) {
    auto conn = connect(conninfo_);
    auto id_text = std::to_string(id);
    auto role = patch.role ? text(*patch.role) : std::string{};
    bool role_changed = false;
    if (patch.role) {
        execute(conn.get(), "BEGIN");
        lock_employees(conn.get());
        auto current = execute(conn.get(),
            "SELECT role,active FROM users WHERE id=$1", {id_text.c_str()});
        if (PQntuples(current.get()) != 1 || !boolean_column(current.get(), 0, 1)) {
            execute(conn.get(), "ROLLBACK");
            return std::nullopt;
        }
        auto current_role = role_column(current.get(), 0, 0);
        if (current_role == Role::admin && *patch.role == Role::waiter &&
            !has_other_active_admin(conn.get(), id)) {
            execute(conn.get(), "ROLLBACK");
            throw AuthError(409, "LAST_ADMIN");
        }
        role_changed = current_role != *patch.role;
    }
    const char* params[] = {id_text.c_str(),
        patch.full_name ? patch.full_name->c_str() : nullptr,
        patch.role ? role.c_str() : nullptr,
        patch.password_hash ? patch.password_hash->c_str() : nullptr};
    auto rows = execute(conn.get(),
        "UPDATE users SET name=COALESCE($2,name),role=COALESCE($3,role),"
        "password_hash=COALESCE($4,password_hash) "
        "WHERE id=$1 AND active=TRUE RETURNING id,name,username,role,active",
        {params[0], params[1], params[2], params[3]});
    std::optional<Employee> employee;
    if (PQntuples(rows.get()) == 1) employee = read_employee(rows.get(), 0);
    if (role_changed && employee) {
        // A demotion or promotion must not keep an old session with the former
        // role claims alive until JWT expiry.
        auto revoked = std::to_string(revoked_at);
        execute(conn.get(),
            "UPDATE sessions SET revoked_at=COALESCE(revoked_at,to_timestamp($2::bigint)) "
            "WHERE user_id=$1", {id_text.c_str(), revoked.c_str()});
    }
    if (patch.role) execute(conn.get(), "COMMIT");
    return employee;
}
Deactivation PostgresEmployeeRepository::deactivate(int id, Timestamp revoked_at) {
    auto conn = connect(conninfo_);
    execute(conn.get(), "BEGIN");
    lock_employees(conn.get());
    auto id_text = std::to_string(id);
    auto current = execute(conn.get(),
        "SELECT role,active FROM users WHERE id=$1", {id_text.c_str()});
    if (PQntuples(current.get()) != 1 || !boolean_column(current.get(), 0, 1)) {
        execute(conn.get(), "ROLLBACK");
        return Deactivation::not_found;
    }
    if (role_column(current.get(), 0, 0) == Role::admin &&
        !has_other_active_admin(conn.get(), id)) {
        execute(conn.get(), "ROLLBACK");
        return Deactivation::last_admin;
    }
    execute(conn.get(), "UPDATE users SET active=FALSE WHERE id=$1", {id_text.c_str()});
    auto revoked = std::to_string(revoked_at);
    execute(conn.get(),
        "UPDATE sessions SET revoked_at=COALESCE(revoked_at,to_timestamp($2::bigint)) "
        "WHERE user_id=$1",
        {id_text.c_str(), revoked.c_str()});
    execute(conn.get(), "COMMIT");
    return Deactivation::deactivated;
}
}  // namespace identity
