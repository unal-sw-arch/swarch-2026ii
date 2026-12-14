#include "postgres.h"
#include "repository.h"
#include <charconv>
namespace catalog {
void require_verified_database(const std::string& conninfo) {
    char* raw_error = nullptr;
    auto* raw = PQconninfoParse(conninfo.c_str(), &raw_error);
    std::unique_ptr<char, decltype(&PQfreemem)> error(raw_error, PQfreemem);
    std::unique_ptr<PQconninfoOption, decltype(&PQconninfoFree)> options(raw, PQconninfoFree);
    if (!options) throw std::invalid_argument("invalid CATALOG_DATABASE_URL");
    std::string sslmode, root, host, database;
    for (auto* item = options.get(); item->keyword; ++item) {
        if (!item->val) continue;
        std::string key(item->keyword);
        if (key == "sslmode") sslmode = item->val;
        if (key == "sslrootcert") root = item->val;
        if (key == "host") host = item->val;
        if (key == "dbname") database = item->val;
    }
    if (sslmode != "verify-full" || root.empty() || host.empty() || host.front() == '/' ||
        database != "prometeo_catalog")
        throw std::invalid_argument("catalog database requires prometeo_catalog, TLS verify-full, root CA and TCP host");
}
Database::Database(const std::string& conninfo) : conn_(nullptr, PQfinish) {
    const char* names[] = {"dbname", "connect_timeout", "options", nullptr};
    const char* values[] = {conninfo.c_str(), "5",
        "-c statement_timeout=5000 -c lock_timeout=3000 -c search_path=public", nullptr};
    conn_.reset(PQconnectdbParams(names, values, 1));
    if (!conn_ || PQstatus(conn_.get()) != CONNECTION_OK || !PQsslInUse(conn_.get()))
        throw AuthError(503, "DATABASE_UNAVAILABLE");
}
Result Database::query(const std::string& sql, const Params& params) {
    std::vector<const char*> values;
    for (const auto& value : params) {
        if (value && value->find('\0') != std::string::npos) throw AuthError(422, "VALIDATION_ERROR");
        values.push_back(value ? value->c_str() : nullptr);
    }
    Result result(PQexecParams(conn_.get(), sql.c_str(), values.size(), nullptr,
        values.data(), nullptr, nullptr, 0), PQclear);
    if (!result) throw AuthError(503, "DATABASE_UNAVAILABLE");
    if (PQresultStatus(result.get()) != PGRES_COMMAND_OK && PQresultStatus(result.get()) != PGRES_TUPLES_OK) {
        auto state = PQresultErrorField(result.get(), PG_DIAG_SQLSTATE);
        auto constraint = PQresultErrorField(result.get(), PG_DIAG_CONSTRAINT_NAME);
        throw DatabaseError(state ? state : "", constraint ? constraint : "");
    }
    return result;
}
int Database::insert(const std::string& sql, const Params& params) {
    auto result = query(sql + " RETURNING id", params);
    return integer(result, 0, 0);
}
std::string number(int value) { return std::to_string(value); }
int integer(const Result& result, int row, int column) {
    int value = 0;
    const char* text = PQgetvalue(result.get(), row, column);
    auto size = PQgetlength(result.get(), row, column);
    auto [end, error] = std::from_chars(text, text + size, value);
    if (PQgetisnull(result.get(), row, column) || error != std::errc{} || end != text + size)
        throw AuthError(503, "DATABASE_UNAVAILABLE");
    return value;
}
Json::Value nullable(const Result& result, int row, int column) {
    return PQgetisnull(result.get(), row, column) ? Json::Value(Json::nullValue) :
        Json::Value(PQgetvalue(result.get(), row, column));
}
Ids select_ids(Database& db, const std::string& sql, const Params& params) {
    auto result = db.query(sql, params); Ids ids;
    for (int row = 0; row < PQntuples(result.get()); ++row) ids.push_back(integer(result, row, 0));
    return ids;
}
PostgresRepository::PostgresRepository(std::string conninfo) : conninfo_(std::move(conninfo)) {
    require_verified_database(conninfo_);
}
bool PostgresRepository::healthy() {
    try { Database db(conninfo_); db.query("SELECT 1"); return true; }
    catch (const AuthError&) { return false; }
}
bool PostgresRepository::consume(const ValidatedProof& proof, Timestamp now) {
    Database db(conninfo_);
    db.query("BEGIN");
    db.query("DELETE FROM public.dpop_replays WHERE expires_at <= to_timestamp($1::bigint)", {std::to_string(now)});
    auto result = db.query("INSERT INTO public.dpop_replays(jkt,jti,expires_at) "
        "VALUES($1,$2,to_timestamp($3::bigint)) ON CONFLICT(jkt,jti) DO NOTHING RETURNING jti",
        {proof.jkt, proof.jti, std::to_string(proof.expires_at)});
    bool accepted = PQntuples(result.get()) == 1;
    db.query("COMMIT");
    return accepted;
}
Json::Value PostgresRepository::snapshot(int menu_id) {
    Database db(conninfo_);
    db.query("BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY");
    auto result = read_snapshot(db, menu_id);
    db.query("COMMIT");
    return result;
}
std::vector<Json::Value> PostgresRepository::bootstrap_products() {
    Database db(conninfo_);
    db.query("BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY");
    auto products = read_products_for_events(db);
    db.query("COMMIT");
    return products;
}
}
