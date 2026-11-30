#pragma once
#include "domain.h"
#include <libpq-fe.h>
#include <memory>
#include <optional>
#include <functional>
namespace operation {
using Result = std::unique_ptr<PGresult, decltype(&PQclear)>;
using Params = std::vector<std::optional<std::string>>;
struct DatabaseError : AuthError {
    std::string state, constraint;
    DatabaseError(std::string state, std::string constraint)
        : AuthError(503, "DATABASE_UNAVAILABLE"), state(std::move(state)), constraint(std::move(constraint)) {}
};
class Database {
public:
    explicit Database(const std::string& conninfo);
    Result query(const std::string& sql, const Params& params = {});
private:
    std::unique_ptr<PGconn, decltype(&PQfinish)> conn_;
};
std::string number(int value);
std::string number(double value);
int integer(const Result& result, int row, int column);
std::string text(const Result& result, int row, int column);
double decimal(const Result& result, int row, int column);
bool boolean(const Result& result, int row, int column);
std::optional<Layout> read_layout(Database& db, int user_id, int hall_id,
    const std::function<void()>& snapshot_read = {});
}  // namespace operation
