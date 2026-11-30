#include "postgres_session_repository.h"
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
std::string text_column(PGresult* rows, int row, int column) {
    if (PQgetisnull(rows, row, column)) unavailable();
    return PQgetvalue(rows, row, column);
}
Timestamp timestamp_column(PGresult* rows, int row, int column) {
    auto value = text_column(rows, row, column);
    Timestamp parsed = 0;
    auto [end, error] = std::from_chars(value.data(), value.data() + value.size(), parsed);
    if (error != std::errc{} || end != value.data() + value.size()) unavailable();
    return parsed;
}
Client client_column(PGresult* rows, int row, int column) {
    auto value = text_column(rows, row, column);
    if (value == "admin") return Client::admin;
    if (value == "operational") return Client::operational;
    unavailable();
}
}
bool PostgresSessionRepository::create(const Session& session) {
    auto conn = connect(conninfo_);
    auto rows = execute(conn.get(),
        "INSERT INTO sessions(sid,user_id,client,jkt,issued_at,expires_at) "
        "VALUES($1,$2,$3,$4,to_timestamp($5::bigint),to_timestamp($6::bigint)) "
        "ON CONFLICT (sid) DO NOTHING RETURNING sid",
        {session.sid, std::to_string(session.user.id), text(session.client), session.jkt,
            std::to_string(session.issued_at), std::to_string(session.expires_at)});
    return PQntuples(rows.get()) == 1;
}
std::optional<StoredSession> PostgresSessionRepository::load(const std::string& sid) {
    auto conn = connect(conninfo_);
    auto rows = execute(conn.get(),
        "SELECT sid,user_id,client,jkt,"
        "extract(epoch FROM issued_at)::bigint,extract(epoch FROM expires_at)::bigint,"
        "extract(epoch FROM revoked_at)::bigint "
        "FROM sessions WHERE sid=$1", {sid});
    if (PQntuples(rows.get()) == 0) return std::nullopt;
    auto user_text = text_column(rows.get(), 0, 1);
    int user_id = 0;
    auto [end, error] = std::from_chars(user_text.data(), user_text.data() + user_text.size(), user_id);
    if (error != std::errc{} || end != user_text.data() + user_text.size() || user_id <= 0) unavailable();
    std::optional<Timestamp> revoked;
    if (!PQgetisnull(rows.get(), 0, 6)) revoked = timestamp_column(rows.get(), 0, 6);
    return StoredSession{text_column(rows.get(), 0, 0), user_id, client_column(rows.get(), 0, 2),
        text_column(rows.get(), 0, 3), timestamp_column(rows.get(), 0, 4),
        timestamp_column(rows.get(), 0, 5), revoked};
}
void PostgresSessionRepository::revoke(const std::string& sid, Timestamp revoked_at) {
    auto conn = connect(conninfo_);
    execute(conn.get(),
        "UPDATE sessions SET revoked_at=COALESCE(revoked_at,to_timestamp($2::bigint)) WHERE sid=$1",
        {sid, std::to_string(revoked_at)});
}
}
