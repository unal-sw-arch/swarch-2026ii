#include "postgres_repository.h"
#include <charconv>
#include <libpq-fe.h>
#include <memory>
#include <vector>
namespace identity {
namespace {
using Connection = std::unique_ptr<PGconn, decltype(&PQfinish)>;
using Result = std::unique_ptr<PGresult, decltype(&PQclear)>;
[[noreturn]] void unavailable() { throw AuthError(503, "DATABASE_UNAVAILABLE"); }
Result execute(PGconn* conn, const char* sql, const std::vector<std::string>& params = {}) {
    std::vector<const char*> values;
    for (const auto& value : params) values.push_back(value.c_str());
    Result result(PQexecParams(conn, sql, values.size(), nullptr, values.data(), nullptr, nullptr, 0), PQclear);
    if (!result || (PQresultStatus(result.get()) != PGRES_COMMAND_OK &&
            PQresultStatus(result.get()) != PGRES_TUPLES_OK)) unavailable();
    return result;
}
Connection connect(const std::string& conninfo) {
    // Explicit timeout and server-side query timeout, not libpq environment defaults.
    const char* names[] = {"dbname", "connect_timeout", "options", nullptr};
    const char* values[] = {conninfo.c_str(), "5", "-c statement_timeout=5000 -c lock_timeout=3000", nullptr};
    Connection conn(PQconnectdbParams(names, values, 1), PQfinish);
    if (!conn || PQstatus(conn.get()) != CONNECTION_OK || PQsslInUse(conn.get()) != 1) unavailable();
    return conn;
}
}
void require_verified_database(const std::string& conninfo) {
    char* raw_error = nullptr;
    auto* raw = PQconninfoParse(conninfo.c_str(), &raw_error);
    std::unique_ptr<char, decltype(&PQfreemem)> error(raw_error, PQfreemem);
    std::unique_ptr<PQconninfoOption, decltype(&PQconninfoFree)> options(raw, PQconninfoFree);
    if (!options) throw std::invalid_argument("invalid IDENTITY_DATABASE_URL");
    std::string sslmode, sslrootcert, host;
    for (auto* item = options.get(); item->keyword; ++item) {
        if (!item->val) continue;
        std::string key(item->keyword);
        if (key == "sslmode") sslmode = item->val;
        if (key == "sslrootcert") sslrootcert = item->val;
        if (key == "host") host = item->val;
    }
    if (sslmode != "verify-full" || sslrootcert.empty() || host.empty() || host.front() == '/')
        throw std::invalid_argument("database requires TLS verify-full, sslrootcert and TCP host");
}
std::optional<StoredUser> PostgresRepository::find(const std::string& username) {
    auto conn = connect(conninfo_);
    auto rows = execute(conn.get(),
        "SELECT id, name, role, username, password_hash FROM users "
        "WHERE username=$1 AND active=TRUE LIMIT 1", {username});
    if (PQntuples(rows.get()) == 0) return std::nullopt;
    for (int column = 0; column < 5; ++column)
        if (PQgetisnull(rows.get(), 0, column)) unavailable();
    int id = 0;
    std::string id_text = PQgetvalue(rows.get(), 0, 0);
    auto [end, err] = std::from_chars(id_text.data(), id_text.data() + id_text.size(), id);
    if (err != std::errc{} || end != id_text.data() + id_text.size() || id <= 0) unavailable();
    return StoredUser{{id, PQgetvalue(rows.get(), 0, 1), PQgetvalue(rows.get(), 0, 3),
        parse_role(PQgetvalue(rows.get(), 0, 2))}, PQgetvalue(rows.get(), 0, 4)};
}
bool PostgresRepository::consume(const ValidatedProof& proof, Timestamp now) {
    auto conn = connect(conninfo_);
    execute(conn.get(), "BEGIN");
    // Only called by AuthService after *all* cryptographic/business checks.
    execute(conn.get(), "DELETE FROM dpop_replays WHERE expires_at <= to_timestamp($1::bigint)",
        {std::to_string(now)});
    auto inserted = execute(conn.get(),
        "INSERT INTO dpop_replays(jkt,jti,expires_at) VALUES($1,$2,to_timestamp($3::bigint)) "
        "ON CONFLICT(jkt,jti) DO NOTHING RETURNING jti",
        {proof.jkt, proof.jti, std::to_string(proof.expires_at)});
    bool accepted = PQntuples(inserted.get()) == 1;
    execute(conn.get(), "COMMIT");
    return accepted;
}
bool PostgresRepository::healthy() const {
    try { auto conn = connect(conninfo_); execute(conn.get(), "SELECT 1"); return true; }
    catch (const AuthError&) { return false; }
}
}
