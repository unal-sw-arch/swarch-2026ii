#include "postgres_repository.h"
#include "features/halls/postgres.h"
#include <charconv>
#include <libpq-fe.h>
namespace operation {
namespace {
long long big_integer(const Result& result, int row, int column) {
    long long value = 0;
    const char* text = PQgetvalue(result.get(), row, column);
    auto size = PQgetlength(result.get(), row, column);
    auto [end, error] = std::from_chars(text, text + size, value);
    if (PQgetisnull(result.get(), row, column) || error != std::errc{} ||
        end != text + size) throw AuthError(503, "DATABASE_UNAVAILABLE");
    return value;
}
}  // namespace
std::optional<PermissionSnapshot> PostgresPermissionRepository::lookup(
    int user_id, int hall_id) {
    Database db(conninfo_);
    auto result = db.query(
        "SELECT (h.hidden_at IS NOT NULL),h.layout_version,h.permissions_version,"
        "EXISTS(SELECT 1 FROM public.employee_halls e "
        "WHERE e.hall_id=h.id AND e.user_id=$2) "
        "FROM public.hall h WHERE h.id=$1",
        {number(hall_id), number(user_id)});
    if (PQntuples(result.get()) == 0) return std::nullopt;
    return PermissionSnapshot{boolean(result, 0, 3), boolean(result, 0, 0),
        big_integer(result, 0, 1), big_integer(result, 0, 2)};
}
}  // namespace operation
