#include "projection.h"
#include "features/halls/postgres.h"
#include "features/halls/repository.h"
#include <json/json.h>
namespace operation {
namespace {
std::string ingredients_json(const std::vector<CatalogIngredient>& ingredients) {
    Json::Value values(Json::arrayValue);
    for (const auto& ingredient : ingredients) {
        Json::Value item;
        item["id"] = ingredient.id;
        item["name"] = ingredient.name;
        values.append(item);
    }
    Json::StreamWriterBuilder writer;
    writer["indentation"] = "";
    return Json::writeString(writer, values);
}
}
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
        "(id,name,value,active,menu_id,category_id,hall_ids,updated_at,"
        "description,category_name,category_special,ingredients) "
        "VALUES($1,$2,$3,$4,$5,$6,$7::integer[],now(),$8,$9,$10,$11::jsonb) "
        "ON CONFLICT(id) DO UPDATE SET name=EXCLUDED.name,value=EXCLUDED.value,"
        "active=EXCLUDED.active,menu_id=EXCLUDED.menu_id,"
        "category_id=EXCLUDED.category_id,hall_ids=EXCLUDED.hall_ids,"
        "description=EXCLUDED.description,"
        "category_name=EXCLUDED.category_name,"
        "category_special=EXCLUDED.category_special,"
        "ingredients=EXCLUDED.ingredients,updated_at=now()",
        {number(product.id), product.name, std::to_string(product.value),
         product.active ? "true" : "false", number(product.menu_id),
         number(product.category_id), hall_ids_literal(product.hall_ids),
         product.description, product.category_name,
         product.category_special ? "true" : "false",
         ingredients_json(product.ingredients)});
}
}  // namespace operation
