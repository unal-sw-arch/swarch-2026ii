#pragma once
#include "domain.h"
#include <libpq-fe.h>
#include <memory>
namespace catalog {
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
    int insert(const std::string& sql, const Params& params = {});
private:
    std::unique_ptr<PGconn, decltype(&PQfinish)> conn_;
};
std::string number(int value);
int integer(const Result& result, int row, int column);
Json::Value nullable(const Result& result, int row, int column);
Ids select_ids(Database& db, const std::string& sql, const Params& params = {});
Json::Value read_snapshot(Database& db, int menu_id);
Json::Value read_product(Database& db, int id);
// Proyección del evento `product.upserted`: solo campos del contrato y
// `hallIds` efectivos (menú primario + asignaciones del producto).
Json::Value read_product_projection(Database& db, int id);
std::vector<Json::Value> read_products_for_events(Database& db);
}
