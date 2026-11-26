#include "projection.h"
#include "features/halls/postgres.h"
#include "features/halls/repository.h"
namespace operation {
std::string hall_ids_literal(const std::vector<int>& hall_ids) {
    std::string literal = "{";
    for (std::size_t index = 0; index < hall_ids.size(); ++index) {
        if (index != 0) literal.push_back(',');
        literal += std::to_string(hall_ids[index]);
    }
    literal.push_back('}');
    return literal;
}
PostgresCatalogProjection::PostgresCatalogProjection(std::string conninfo)
    : conninfo_(std::move(conninfo)) {
    require_verified_database(conninfo_);
}
void PostgresCatalogProjection::upsert(const CatalogProduct& product) {
    Database db(conninfo_);
    db.query("INSERT INTO public.catalog_products"
        "(id,name,value,active,menu_id,category_id,hall_ids,updated_at) "
        "VALUES($1,$2,$3,$4,$5,$6,$7::integer[],now()) "
        "ON CONFLICT(id) DO UPDATE SET name=EXCLUDED.name,value=EXCLUDED.value,"
        "active=EXCLUDED.active,menu_id=EXCLUDED.menu_id,"
        "category_id=EXCLUDED.category_id,hall_ids=EXCLUDED.hall_ids,"
        "updated_at=now()",
        {number(product.id), product.name, std::to_string(product.value),
         product.active ? "true" : "false", number(product.menu_id),
         number(product.category_id), hall_ids_literal(product.hall_ids)});
}
}  // namespace operation
