#include "postgres.h"
#include "repository.h"
#include <charconv>
#include <cmath>
#include <cstdlib>
#include <limits>
namespace operation {
void require_verified_database(const std::string& conninfo) {
    char* raw_error = nullptr;
    auto* raw = PQconninfoParse(conninfo.c_str(), &raw_error);
    std::unique_ptr<char, decltype(&PQfreemem)> error(raw_error, PQfreemem);
    std::unique_ptr<PQconninfoOption, decltype(&PQconninfoFree)> options(raw, PQconninfoFree);
    if (!options) throw std::invalid_argument("invalid OPERATION_DATABASE_URL");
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
        database != "prometeo_operation")
        throw std::invalid_argument("operation database requires prometeo_operation, TLS verify-full, root CA and TCP host");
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
std::string number(int value) { return std::to_string(value); }
std::string number(double value) {
    char buffer[64];
    auto [end, error] = std::to_chars(buffer, buffer + sizeof buffer, value,
        std::chars_format::general, std::numeric_limits<double>::max_digits10);
    if (error != std::errc{}) throw AuthError(422, "VALIDATION_ERROR");
    return {buffer, end};
}
int integer(const Result& result, int row, int column) {
    int value = 0;
    const char* text = PQgetvalue(result.get(), row, column);
    auto size = PQgetlength(result.get(), row, column);
    auto [end, error] = std::from_chars(text, text + size, value);
    if (PQgetisnull(result.get(), row, column) || error != std::errc{} || end != text + size)
        throw AuthError(503, "DATABASE_UNAVAILABLE");
    return value;
}
std::string text(const Result& result, int row, int column) {
    if (PQgetisnull(result.get(), row, column)) throw AuthError(503, "DATABASE_UNAVAILABLE");
    auto* value = PQgetvalue(result.get(), row, column);
    return {value, static_cast<std::size_t>(PQgetlength(result.get(), row, column))};
}
double decimal(const Result& result, int row, int column) {
    if (PQgetisnull(result.get(), row, column)) throw AuthError(503, "DATABASE_UNAVAILABLE");
    const char* value = PQgetvalue(result.get(), row, column);
    char* end = nullptr;
    double parsed = std::strtod(value, &end);
    if (end != value + PQgetlength(result.get(), row, column) || !std::isfinite(parsed))
        throw AuthError(503, "DATABASE_UNAVAILABLE");
    return parsed;
}
bool boolean(const Result& result, int row, int column) {
    auto value = text(result, row, column);
    if (value == "t") return true;
    if (value == "f") return false;
    throw AuthError(503, "DATABASE_UNAVAILABLE");
}
namespace {
long long big_integer(const Result& result, int row, int column);
Hall read_hall(const Result& result, int row) {
    return {integer(result, row, 0), text(result, row, 1),
        boolean(result, row, 2), boolean(result, row, 3), big_integer(result, row, 6)};
}
Table read_table(const Result& result, int row) {
    return {integer(result, row, 0), text(result, row, 1), decimal(result, row, 2),
        decimal(result, row, 3), decimal(result, row, 4), decimal(result, row, 5),
        decimal(result, row, 6)};
}
Wall read_wall(const Result& result, int row) {
    return {integer(result, row, 0), decimal(result, row, 1), decimal(result, row, 2),
        decimal(result, row, 3), decimal(result, row, 4), decimal(result, row, 5)};
}
long long touch_layout(Database& db, int hall_id) {
    auto result = db.query("UPDATE public.hall SET layout_version=layout_version+1,"
        "updated_at=now() WHERE id=$1 RETURNING layout_version", {number(hall_id)});
    return big_integer(result, 0, 0);
}
struct HallLock {
    long long layout_version, permissions_version, orders_version;
};
// Every hall mutation takes this lock before touching an entity. A single
// global order (hall, then entity) prevents 40P01 cycles between geometry
// commands and structural writes.
HallLock lock_hall(Database& db, int hall_id) {
    auto hall = db.query("SELECT layout_version,permissions_version,orders_version "
        "FROM public.hall WHERE id=$1 FOR UPDATE", {number(hall_id)});
    if (PQntuples(hall.get()) == 0) throw AuthError(404, "HALL_NOT_FOUND");
    return {big_integer(hall, 0, 0), big_integer(hall, 0, 1), big_integer(hall, 0, 2)};
}
bool changed(double next, double current) { return next != current; }
std::vector<std::string> changed_geometry(const Table& next, const Table& current) {
    std::vector<std::string> fields;
    if (changed(next.x, current.x)) fields.emplace_back("x");
    if (changed(next.y, current.y)) fields.emplace_back("y");
    if (changed(next.width, current.width)) fields.emplace_back("width");
    if (changed(next.height, current.height)) fields.emplace_back("height");
    if (changed(next.rotation, current.rotation)) fields.emplace_back("rotation");
    return fields;
}
std::vector<std::string> changed_geometry(const Wall& next, const Wall& current) {
    std::vector<std::string> fields;
    if (changed(next.x, current.x)) fields.emplace_back("x");
    if (changed(next.y, current.y)) fields.emplace_back("y");
    if (changed(next.width, current.width)) fields.emplace_back("width");
    if (changed(next.height, current.height)) fields.emplace_back("height");
    if (changed(next.rotation, current.rotation)) fields.emplace_back("rotation");
    return fields;
}
long long big_integer(const Result& result, int row, int column) {
    auto value = text(result, row, column);
    long long parsed = 0;
    auto [end, error] = std::from_chars(value.data(), value.data() + value.size(), parsed);
    if (error != std::errc{} || end != value.data() + value.size())
        throw AuthError(503, "DATABASE_UNAVAILABLE");
    return parsed;
}
std::string hall_summary_sql() {
    return "SELECT h.id,h.name,(h.hidden_at IS NOT NULL),"
        "EXISTS(SELECT 1 FROM public.employee_halls e "
        "WHERE e.hall_id=h.id AND e.user_id=$1),h.layout_version,h.permissions_version,"
        "h.orders_version FROM public.hall h";
}
}  // namespace
std::optional<Layout> read_layout(Database& db, int user_id, int hall_id,
    const std::function<void()>& snapshot_read) {
    auto hall = db.query(hall_summary_sql() + " WHERE h.id=$2", {number(user_id), number(hall_id)});
    if (PQntuples(hall.get()) == 0) return std::nullopt;
    Layout layout;
    layout.hall = read_hall(hall, 0);
    layout.layout_version = big_integer(hall, 0, 4);
    layout.permissions_version = big_integer(hall, 0, 5);
    layout.orders_version = big_integer(hall, 0, 6);
    if (snapshot_read) snapshot_read();
    auto tables = db.query(
        "SELECT id,identifier,x,y,width,height,rotation FROM public.hall_tables "
        "WHERE hall_id=$1 ORDER BY id", {number(hall_id)});
    for (int row = 0; row < PQntuples(tables.get()); ++row) {
        layout.tables.push_back({integer(tables, row, 0), text(tables, row, 1),
            decimal(tables, row, 2), decimal(tables, row, 3), decimal(tables, row, 4),
            decimal(tables, row, 5), decimal(tables, row, 6)});
    }
    auto walls = db.query(
        "SELECT id,x,y,width,height,rotation FROM public.hall_walls "
        "WHERE hall_id=$1 ORDER BY id", {number(hall_id)});
    for (int row = 0; row < PQntuples(walls.get()); ++row) {
        layout.walls.push_back({integer(walls, row, 0), decimal(walls, row, 1),
            decimal(walls, row, 2), decimal(walls, row, 3), decimal(walls, row, 4),
            decimal(walls, row, 5)});
    }
    auto groups = db.query(
        "SELECT g.id,g.visible_identifier,m.table_id FROM public.table_groups g "
        "LEFT JOIN public.table_group_members m ON m.group_id=g.id "
        "WHERE g.hall_id=$1 ORDER BY g.id,m.table_id", {number(hall_id)});
    for (int row = 0; row < PQntuples(groups.get()); ++row) {
        auto id = integer(groups, row, 0);
        if (layout.groups.empty() || layout.groups.back().id != id)
            layout.groups.push_back({id, text(groups, row, 1), {}});
        if (!PQgetisnull(groups.get(), row, 2))
            layout.groups.back().table_ids.push_back(integer(groups, row, 2));
    }
    return layout;
}
PostgresRepository::PostgresRepository(std::string conninfo,
    std::function<void()> snapshot_read)
    : conninfo_(std::move(conninfo)), snapshot_read_(std::move(snapshot_read)) {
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
std::vector<Hall> PostgresRepository::halls(int user_id) {
    Database db(conninfo_);
    db.query("BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY");
    auto result = db.query(hall_summary_sql() + " ORDER BY h.id", {number(user_id)});
    std::vector<Hall> halls;
    for (int row = 0; row < PQntuples(result.get()); ++row) halls.push_back(read_hall(result, row));
    db.query("COMMIT");
    return halls;
}
std::optional<Layout> PostgresRepository::layout(int user_id, int hall_id) {
    Database db(conninfo_);
    db.query("BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY");
    auto layout = read_layout(db, user_id, hall_id, snapshot_read_);
    db.query("COMMIT");
    return layout;
}
std::optional<Hall> PostgresRepository::hall_for_user(int user_id, int hall_id) {
    Database db(conninfo_);
    auto result = db.query(hall_summary_sql() + " WHERE h.id=$2",
        {number(user_id), number(hall_id)});
    if (PQntuples(result.get()) == 0) return std::nullopt;
    return read_hall(result, 0);
}
std::optional<HallVersions> PostgresRepository::versions(int user_id, int hall_id) {
    Database db(conninfo_);
    db.query("BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY");
    auto result = db.query(hall_summary_sql() + " WHERE h.id=$2",
        {number(user_id), number(hall_id)});
    std::optional<HallVersions> versions;
    if (PQntuples(result.get()) != 0)
        versions = HallVersions{read_hall(result, 0),
            big_integer(result, 0, 4), big_integer(result, 0, 5),
            big_integer(result, 0, 6)};
    db.query("COMMIT");
    return versions;
}
HallChange PostgresRepository::create_hall(const std::string& name) {
    Database db(conninfo_);
    try {
        auto result = db.query("INSERT INTO public.hall(name) VALUES($1) "
            "RETURNING id,name,(hidden_at IS NOT NULL),false,1,1,1", {name});
        return HallChange{read_hall(result, 0), 1, 1};
    } catch (const DatabaseError& error) {
        if (error.state == "23505") throw AuthError(409, "HALL_EXISTS");
        throw;
    }
}
std::optional<HallChange> PostgresRepository::update_hall_hidden(int hall_id, bool hidden) {
    Database db(conninfo_);
    db.query("BEGIN");
    auto current = db.query("SELECT id,name,(hidden_at IS NOT NULL),false,"
        "layout_version,permissions_version,orders_version FROM public.hall "
        "WHERE id=$1 FOR UPDATE", {number(hall_id)});
    if (PQntuples(current.get()) == 0) {
        db.query("COMMIT");
        return std::nullopt;
    }
    auto hall = read_hall(current, 0);
    auto layout_version = big_integer(current, 0, 4);
    auto permissions_version = big_integer(current, 0, 5);
    bool effective = hall.hidden != hidden;
    if (effective) {
        auto updated = db.query("UPDATE public.hall SET "
            "hidden_at=CASE WHEN $2::boolean THEN now() ELSE NULL END,"
            "permissions_version=permissions_version+1,updated_at=now() "
            "WHERE id=$1 RETURNING id,name,(hidden_at IS NOT NULL),false,"
            "layout_version,permissions_version,orders_version",
            {number(hall_id), hidden ? "true" : "false"});
        hall = read_hall(updated, 0);
        layout_version = big_integer(updated, 0, 4);
        permissions_version = big_integer(updated, 0, 5);
    }
    db.query("COMMIT");
    return HallChange{hall, layout_version, permissions_version, effective};
}
EmployeeChange PostgresRepository::assign_employee(int hall_id, int user_id) {
    Database db(conninfo_);
    db.query("BEGIN");
    auto lock = lock_hall(db, hall_id);
    auto inserted = db.query("INSERT INTO public.employee_halls(user_id,hall_id) "
        "VALUES($1,$2) ON CONFLICT(user_id,hall_id) DO NOTHING RETURNING user_id",
        {number(user_id), number(hall_id)});
    bool effective = PQntuples(inserted.get()) == 1;
    if (effective) {
        auto version = db.query("UPDATE public.hall SET "
            "permissions_version=permissions_version+1,updated_at=now() "
            "WHERE id=$1 RETURNING permissions_version", {number(hall_id)});
        lock.permissions_version = big_integer(version, 0, 0);
    }
    db.query("COMMIT");
    return EmployeeChange{effective, lock.layout_version, lock.permissions_version,
        lock.orders_version};
}
EmployeeChange PostgresRepository::remove_employee(int hall_id, int user_id) {
    Database db(conninfo_);
    db.query("BEGIN");
    auto lock = lock_hall(db, hall_id);
    auto removed = db.query("DELETE FROM public.employee_halls "
        "WHERE user_id=$1 AND hall_id=$2 RETURNING user_id", {number(user_id), number(hall_id)});
    bool effective = PQntuples(removed.get()) == 1;
    if (effective) {
        auto version = db.query("UPDATE public.hall SET "
            "permissions_version=permissions_version+1,updated_at=now() "
            "WHERE id=$1 RETURNING permissions_version", {number(hall_id)});
        lock.permissions_version = big_integer(version, 0, 0);
    }
    db.query("COMMIT");
    return EmployeeChange{effective, lock.layout_version, lock.permissions_version,
        lock.orders_version};
}
std::optional<std::vector<int>> PostgresRepository::employee_ids(int hall_id) {
    Database db(conninfo_);
    db.query("BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY");
    // The LEFT JOIN distinguishes an existing hall with no assignments (one
    // NULL row) from a missing hall (no rows) in a single scoped query.
    auto result = db.query("SELECT e.user_id FROM public.hall h "
        "LEFT JOIN public.employee_halls e ON e.hall_id=h.id "
        "WHERE h.id=$1 ORDER BY e.user_id", {number(hall_id)});
    std::optional<std::vector<int>> ids;
    if (PQntuples(result.get()) > 0) {
        std::vector<int> found;
        for (int row = 0; row < PQntuples(result.get()); ++row)
            if (!PQgetisnull(result.get(), row, 0))
                found.push_back(integer(result, row, 0));
        ids = std::move(found);
    }
    db.query("COMMIT");
    return ids;
}
std::vector<UserAssignments> PostgresRepository::employee_assignments() {
    Database db(conninfo_);
    db.query("BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY");
    // Unique (user_id, hall_id) rows; grouping preserves both ascending orders.
    auto result = db.query("SELECT user_id,hall_id FROM public.employee_halls "
        "ORDER BY user_id,hall_id");
    std::vector<UserAssignments> employees;
    for (int row = 0; row < PQntuples(result.get()); ++row) {
        int user_id = integer(result, row, 0);
        int hall_id = integer(result, row, 1);
        if (employees.empty() || employees.back().user_id != user_id)
            employees.push_back({user_id, {}});
        employees.back().hall_ids.push_back(hall_id);
    }
    db.query("COMMIT");
    return employees;
}
TableChange PostgresRepository::create_table(int hall_id, const TableDraft& draft) {
    Database db(conninfo_);
    db.query("BEGIN");
    auto lock = lock_hall(db, hall_id);
    try {
        auto result = db.query("INSERT INTO public.hall_tables"
            "(hall_id,identifier,x,y,width,height,rotation) "
            "VALUES($1,$2,$3,$4,$5,$6,$7) "
            "RETURNING id,identifier,x,y,width,height,rotation",
            {number(hall_id), draft.identifier, number(draft.x), number(draft.y),
             number(draft.width), number(draft.height), number(draft.rotation)});
        auto table = read_table(result, 0);
        auto version = touch_layout(db, hall_id);
        db.query("COMMIT");
        return TableChange{table, version, lock.permissions_version, true,
            lock.orders_version};
    } catch (const DatabaseError& error) {
        if (error.state == "23505") throw AuthError(409, "TABLE_EXISTS");
        throw;
    }
}
EntityChange PostgresRepository::delete_table(int hall_id, int table_id) {
    Database db(conninfo_);
    db.query("BEGIN");
    auto lock = lock_hall(db, hall_id);
    try {
        auto removed = db.query("DELETE FROM public.hall_tables "
            "WHERE id=$1 AND hall_id=$2 RETURNING id",
            {number(table_id), number(hall_id)});
        if (PQntuples(removed.get()) == 0) throw AuthError(404, "TABLE_NOT_FOUND");
        auto version = touch_layout(db, hall_id);
        db.query("COMMIT");
        return EntityChange{table_id, version, lock.permissions_version, true,
            lock.orders_version};
    } catch (const DatabaseError& error) {
        if (error.state == "23503") throw AuthError(409, "RESOURCE_IN_USE");
        throw;
    }
}
WallChange PostgresRepository::create_wall(int hall_id, const WallDraft& draft) {
    Database db(conninfo_);
    db.query("BEGIN");
    auto lock = lock_hall(db, hall_id);
    auto result = db.query("INSERT INTO public.hall_walls"
        "(hall_id,x,y,width,height,rotation) VALUES($1,$2,$3,$4,$5,$6) "
        "RETURNING id,x,y,width,height,rotation",
        {number(hall_id), number(draft.x), number(draft.y), number(draft.width),
         number(draft.height), number(draft.rotation)});
    auto wall = read_wall(result, 0);
    auto version = touch_layout(db, hall_id);
    db.query("COMMIT");
    return WallChange{wall, version, lock.permissions_version, true,
        lock.orders_version};
}
EntityChange PostgresRepository::delete_wall(int hall_id, int wall_id) {
    Database db(conninfo_);
    db.query("BEGIN");
    auto lock = lock_hall(db, hall_id);
    auto removed = db.query("DELETE FROM public.hall_walls "
        "WHERE id=$1 AND hall_id=$2 RETURNING id", {number(wall_id), number(hall_id)});
    if (PQntuples(removed.get()) == 0) throw AuthError(404, "WALL_NOT_FOUND");
    auto version = touch_layout(db, hall_id);
    db.query("COMMIT");
    return EntityChange{wall_id, version, lock.permissions_version, true,
        lock.orders_version};
}
GroupChange PostgresRepository::create_group(int hall_id, const std::string& visible_identifier) {
    Database db(conninfo_);
    db.query("BEGIN");
    auto lock = lock_hall(db, hall_id);
    try {
        auto result = db.query("INSERT INTO public.table_groups"
            "(hall_id,visible_identifier) VALUES($1,$2) RETURNING id,visible_identifier",
            {number(hall_id), visible_identifier});
        Group group{integer(result, 0, 0), text(result, 0, 1), {}};
        auto version = touch_layout(db, hall_id);
        db.query("COMMIT");
        return GroupChange{group, version, lock.permissions_version,
            lock.orders_version};
    } catch (const DatabaseError& error) {
        if (error.state == "23505") throw AuthError(409, "GROUP_EXISTS");
        throw;
    }
}
EntityChange PostgresRepository::delete_group(int hall_id, int group_id) {
    Database db(conninfo_);
    db.query("BEGIN");
    auto lock = lock_hall(db, hall_id);
    auto group = db.query("SELECT id FROM public.table_groups "
        "WHERE id=$1 AND hall_id=$2 FOR UPDATE", {number(group_id), number(hall_id)});
    if (PQntuples(group.get()) == 0) throw AuthError(404, "GROUP_NOT_FOUND");
    db.query("DELETE FROM public.table_group_members WHERE group_id=$1", {number(group_id)});
    db.query("DELETE FROM public.table_groups WHERE id=$1 AND hall_id=$2",
        {number(group_id), number(hall_id)});
    auto version = touch_layout(db, hall_id);
    db.query("COMMIT");
    return EntityChange{group_id, version, lock.permissions_version, true,
        lock.orders_version};
}
EntityChange PostgresRepository::add_table_to_group(int hall_id, int group_id, int table_id) {
    Database db(conninfo_);
    db.query("BEGIN");
    auto lock = lock_hall(db, hall_id);
    auto group = db.query("SELECT id FROM public.table_groups "
        "WHERE id=$1 AND hall_id=$2 FOR UPDATE", {number(group_id), number(hall_id)});
    if (PQntuples(group.get()) == 0) throw AuthError(404, "GROUP_NOT_FOUND");
    auto table = db.query("SELECT id FROM public.hall_tables "
        "WHERE id=$1 AND hall_id=$2 FOR UPDATE", {number(table_id), number(hall_id)});
    if (PQntuples(table.get()) == 0) throw AuthError(404, "TABLE_NOT_FOUND");
    try {
        auto inserted = db.query("INSERT INTO public.table_group_members(group_id,table_id) "
            "VALUES($1,$2) ON CONFLICT(group_id,table_id) DO NOTHING RETURNING table_id",
            {number(group_id), number(table_id)});
        bool effective = PQntuples(inserted.get()) == 1;
        auto version = effective ? touch_layout(db, hall_id) : lock.layout_version;
        db.query("COMMIT");
        return EntityChange{group_id, version, lock.permissions_version, effective,
            lock.orders_version};
    } catch (const DatabaseError& error) {
        if (error.state == "23505") throw AuthError(409, "RESOURCE_IN_USE");
        throw;
    }
}
EntityChange PostgresRepository::remove_table_from_group(int hall_id, int group_id, int table_id) {
    Database db(conninfo_);
    db.query("BEGIN");
    auto lock = lock_hall(db, hall_id);
    auto group = db.query("SELECT id FROM public.table_groups "
        "WHERE id=$1 AND hall_id=$2 FOR UPDATE", {number(group_id), number(hall_id)});
    if (PQntuples(group.get()) == 0) throw AuthError(404, "GROUP_NOT_FOUND");
    auto removed = db.query("DELETE FROM public.table_group_members "
        "WHERE group_id=$1 AND table_id=$2 RETURNING table_id",
        {number(group_id), number(table_id)});
    bool effective = PQntuples(removed.get()) == 1;
    auto version = effective ? touch_layout(db, hall_id) : lock.layout_version;
    db.query("COMMIT");
    return EntityChange{group_id, version, lock.permissions_version, effective,
        lock.orders_version};
}
std::optional<TableUpdate> PostgresRepository::update_table_geometry(
    int hall_id, int table_id, const GeometryPatch& patch) {
    Database db(conninfo_);
    db.query("BEGIN");
    // The hall row serializes every geometry command for this hall before the
    // entity is read, so concurrent PATCHes apply in order and never lose a
    // field or increment layout_version twice.
    auto lock = lock_hall(db, hall_id);
    auto layout_version = lock.layout_version;
    auto found = db.query("SELECT id,identifier,x,y,width,height,rotation "
        "FROM public.hall_tables WHERE id=$1 AND hall_id=$2",
        {number(table_id), number(hall_id)});
    if (PQntuples(found.get()) == 0) throw AuthError(404, "TABLE_NOT_FOUND");
    auto current = read_table(found, 0);
    Table next = current;
    if (patch.x) next.x = *patch.x;
    if (patch.y) next.y = *patch.y;
    if (patch.width) next.width = *patch.width;
    if (patch.height) next.height = *patch.height;
    if (patch.rotation) next.rotation = *patch.rotation;
    auto changed = changed_geometry(next, current);
    bool effective = !changed.empty();
    if (effective) {
        auto updated = db.query("UPDATE public.hall_tables "
            "SET x=$1,y=$2,width=$3,height=$4,rotation=$5 WHERE id=$6 AND hall_id=$7 "
            "RETURNING id,identifier,x,y,width,height,rotation",
            {number(next.x), number(next.y), number(next.width), number(next.height),
             number(next.rotation), number(table_id), number(hall_id)});
        current = read_table(updated, 0);
        layout_version = touch_layout(db, hall_id);
    }
    db.query("COMMIT");
    return TableUpdate{current, layout_version, lock.permissions_version, effective,
        std::move(changed), lock.orders_version};
}
std::optional<WallUpdate> PostgresRepository::update_wall_geometry(
    int hall_id, int wall_id, const GeometryPatch& patch) {
    Database db(conninfo_);
    db.query("BEGIN");
    auto lock = lock_hall(db, hall_id);
    auto layout_version = lock.layout_version;
    auto found = db.query("SELECT id,x,y,width,height,rotation "
        "FROM public.hall_walls WHERE id=$1 AND hall_id=$2",
        {number(wall_id), number(hall_id)});
    if (PQntuples(found.get()) == 0) throw AuthError(404, "WALL_NOT_FOUND");
    auto current = read_wall(found, 0);
    Wall next = current;
    if (patch.x) next.x = *patch.x;
    if (patch.y) next.y = *patch.y;
    if (patch.width) next.width = *patch.width;
    if (patch.height) next.height = *patch.height;
    if (patch.rotation) next.rotation = *patch.rotation;
    auto changed = changed_geometry(next, current);
    bool effective = !changed.empty();
    if (effective) {
        auto updated = db.query("UPDATE public.hall_walls "
            "SET x=$1,y=$2,width=$3,height=$4,rotation=$5 WHERE id=$6 AND hall_id=$7 "
            "RETURNING id,x,y,width,height,rotation",
            {number(next.x), number(next.y), number(next.width), number(next.height),
             number(next.rotation), number(wall_id), number(hall_id)});
        current = read_wall(updated, 0);
        layout_version = touch_layout(db, hall_id);
    }
    db.query("COMMIT");
    return WallUpdate{current, layout_version, lock.permissions_version, effective,
        std::move(changed), lock.orders_version};
}
void PostgresRepository::record_activity(const Activity& activity) {
    Database db(conninfo_);
    db.query("INSERT INTO public.activity_log"
        "(author_id,author_name,hall_id,type,modification) VALUES($1,$2,$3,$4,$5)",
        {number(activity.author_id), activity.author_name,
         activity.hall_id ? std::optional<std::string>(number(*activity.hall_id))
                          : std::nullopt,
         activity.type, activity.modification});
}
std::vector<Activity> PostgresRepository::activities(int limit) {
    Database db(conninfo_);
    auto result = db.query("SELECT id,author_id,author_name,hall_id,type,modification,"
        "to_char(created_at AT TIME ZONE 'UTC','YYYY-MM-DD\"T\"HH24:MI:SS\"Z\"') "
        "FROM public.activity_log ORDER BY created_at DESC,id DESC LIMIT $1",
        {number(limit)});
    std::vector<Activity> rows;
    rows.reserve(static_cast<std::size_t>(PQntuples(result.get())));
    for (int row = 0; row < PQntuples(result.get()); ++row) {
        Activity activity;
        activity.id = big_integer(result, row, 0);
        activity.author_id = integer(result, row, 1);
        activity.author_name = text(result, row, 2);
        if (!PQgetisnull(result.get(), row, 3)) activity.hall_id = integer(result, row, 3);
        activity.type = text(result, row, 4);
        activity.modification = text(result, row, 5);
        activity.created_at = text(result, row, 6);
        rows.push_back(std::move(activity));
    }
    return rows;
}
}  // namespace operation
