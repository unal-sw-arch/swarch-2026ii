#include "postgres.h"
#include "product_events.h"
#include <map>
#include <string>
namespace catalog {
namespace {
std::string text(const Result& rows, int row, int column) { return PQgetvalue(rows.get(), row, column); }
bool boolean(const Result& rows, int row, int column) { return text(rows, row, column) == "t"; }
struct CategoryProjection {
    std::string path;
    bool special = false;
};
// Category path from the root to the category, joined with the same separator
// the legacy editor used. `is_special` comes from the category row itself.
std::map<int, CategoryProjection> read_categories(Database& db) {
    auto rows = db.query(
        "WITH RECURSIVE paths AS ("
        " SELECT id,parent_category_id,name::text AS path"
        " FROM public.menu_categories WHERE parent_category_id IS NULL"
        " UNION ALL"
        " SELECT c.id,c.parent_category_id,p.path || ' \u203a ' || c.name"
        " FROM public.menu_categories c JOIN paths p ON c.parent_category_id=p.id"
        ") SELECT p.id,p.path,c.is_special FROM paths p "
        "JOIN public.menu_categories c ON c.id=p.id");
    std::map<int, CategoryProjection> categories;
    for (int row = 0; row < PQntuples(rows.get()); ++row)
        categories[integer(rows, row, 0)] = {text(rows, row, 1), boolean(rows, row, 2)};
    return categories;
}
// The event contract caps product descriptions at 500 bytes. The catalog API
// still accepts up to 1000, so the projection truncates without splitting a
// UTF-8 sequence instead of emitting an out-of-contract body.
Json::Value event_description(const Result& rows, int row, int column) {
    if (PQgetisnull(rows.get(), row, column)) return Json::Value(Json::nullValue);
    auto value = text(rows, row, column);
    if (value.size() <= 500) return value;
    std::size_t end = 500;
    while (end > 0 && (static_cast<unsigned char>(value[end]) & 0xc0) == 0x80) --end;
    return value.substr(0, end);
}
std::map<int, Json::Value> read_product_ingredients(Database& db) {
    auto rows = db.query("SELECT pi.product_id,i.id,i.name FROM public.product_ingredients pi "
        "JOIN public.ingredients i ON i.id=pi.ingredient_id "
        "ORDER BY pi.product_id,i.id");
    std::map<int, Json::Value> ingredients;
    for (int row = 0; row < PQntuples(rows.get()); ++row) {
        Json::Value item;
        item["id"] = integer(rows, row, 1);
        item["name"] = text(rows, row, 2);
        auto& values = ingredients[integer(rows, row, 0)];
        if (!values.isArray()) values = Json::Value(Json::arrayValue);
        values.append(item);
    }
    return ingredients;
}
Json::Value event_product(const Result& rows, int row, Ids hall_ids,
    const Json::Value& description, const CategoryProjection& category,
    const Json::Value& ingredients) {
    Json::Value product;
    product["id"] = integer(rows, row, 0);
    product["name"] = text(rows, row, 1);
    product["value"] = Json::Int64(std::stoll(text(rows, row, 3)));
    product["active"] = boolean(rows, row, 6);
    product["menuId"] = integer(rows, row, 4);
    product["categoryId"] = integer(rows, row, 5);
    product["hallIds"] = ids_json(hall_ids);
    product["description"] = description;
    product["categoryName"] = category.path;
    product["categorySpecial"] = category.special;
    product["ingredients"] = ingredients;
    return product;
}
Json::Value product_row(const Result& rows, int row) {
    Json::Value product;
    product["id"] = integer(rows, row, 0); product["name"] = text(rows, row, 1);
    product["description"] = nullable(rows, row, 2);
    // PostgreSQL bigint represents integer pesos, never floating currency.
    product["value"] = Json::Int64(std::stoll(text(rows, row, 3)));
    product["menuId"] = integer(rows, row, 4); product["categoryId"] = integer(rows, row, 5);
    product["isActive"] = boolean(rows, row, 6);
    product["ingredientIds"] = Json::Value(Json::arrayValue);
    product["hallIds"] = Json::Value(Json::arrayValue);
    return product;
}
Json::Value category_tree(int id, const std::map<int, Json::Value>& categories,
                         const std::map<int, Ids>& children) {
    auto category = categories.at(id);
    auto found = children.find(id);
    if (found != children.end())
        for (int child : found->second) category["subcategories"].append(category_tree(child, categories, children));
    return category;
}
}
Json::Value read_product(Database& db, int id) {
    auto rows = db.query("SELECT id,name,description,value,menu_id,category_id,is_active FROM products WHERE id=$1", {number(id)});
    if (!PQntuples(rows.get())) throw AuthError(404, "PRODUCT_NOT_FOUND");
    auto product = product_row(rows, 0);
    product["ingredientIds"] = ids_json(select_ids(db, "SELECT ingredient_id FROM product_ingredients WHERE product_id=$1 ORDER BY ingredient_id", {number(id)}));
    product["hallIds"] = ids_json(select_ids(db, "SELECT hall_id FROM product_halls WHERE product_id=$1 ORDER BY hall_id", {number(id)}));
    return product;
}
Json::Value read_snapshot(Database& db, int menu_id) {
    Params params;
    if (menu_id) params.push_back(number(menu_id));
    std::string filter = menu_id ? " WHERE menu_id=$1" : "";
    auto menus = db.query("SELECT id,name FROM menu" + std::string(menu_id ? " WHERE id=$1" : "") +
        " ORDER BY lower(name COLLATE \"C\"),id", params);
    auto assignments = db.query("SELECT menu_id,hall_id,is_primary FROM menu_halls" + filter + " ORDER BY hall_id,menu_id", params);
    auto rows = db.query("SELECT id,menu_id,name,parent_category_id,is_special FROM menu_categories" + filter +
        " ORDER BY menu_id,parent_category_id IS NOT NULL,parent_category_id,position,lower(name COLLATE \"C\"),id", params);
    std::map<int, Json::Value> categories;
    std::map<int, Ids> children, roots;
    for (int row = 0; row < PQntuples(rows.get()); ++row) {
        int id = integer(rows, row, 0), owner = integer(rows, row, 1);
        Json::Value category;
        category["id"] = id; category["menuId"] = owner; category["name"] = text(rows, row, 2);
        category["parentCategoryId"] = PQgetisnull(rows.get(), row, 3) ? Json::Value(Json::nullValue) : Json::Value(integer(rows, row, 3));
        category["isSpecial"] = boolean(rows, row, 4);
        category["products"] = Json::Value(Json::arrayValue); category["subcategories"] = Json::Value(Json::arrayValue);
        categories.emplace(id, category);
        if (category["parentCategoryId"].isNull()) roots[owner].push_back(id);
        else children[category["parentCategoryId"].asInt()].push_back(id);
    }
    auto products = db.query("SELECT p.id,p.name,p.description,p.value,p.menu_id,p.category_id,p.is_active "
        "FROM products p LEFT JOIN category_product_positions ordering ON ordering.category_id=p.category_id AND ordering.product_id=p.id " +
        std::string(menu_id ? "WHERE p.menu_id=$1 AND p.is_active " : "WHERE p.is_active ") +
        "ORDER BY p.menu_id,p.category_id,ordering.position IS NULL,ordering.position,lower(p.name COLLATE \"C\"),p.id", params);
    auto ingredients_rel = db.query("SELECT product_id,ingredient_id FROM product_ingredients ORDER BY product_id,ingredient_id");
    auto halls_rel = db.query("SELECT product_id,hall_id FROM product_halls ORDER BY product_id,hall_id");
    std::map<int, Ids> ingredient_ids, hall_ids;
    for (int row = 0; row < PQntuples(ingredients_rel.get()); ++row)
        ingredient_ids[integer(ingredients_rel, row, 0)].push_back(integer(ingredients_rel, row, 1));
    for (int row = 0; row < PQntuples(halls_rel.get()); ++row)
        hall_ids[integer(halls_rel, row, 0)].push_back(integer(halls_rel, row, 1));
    for (int row = 0; row < PQntuples(products.get()); ++row) {
        auto product = product_row(products, row);
        int id = product["id"].asInt(), category = product["categoryId"].asInt();
        product["ingredientIds"] = ids_json(ingredient_ids[id]); product["hallIds"] = ids_json(hall_ids[id]);
        if (categories.contains(category)) categories.at(category)["products"].append(product);
    }
    Json::Value result;
    result["menus"] = Json::Value(Json::arrayValue);
    for (int row = 0; row < PQntuples(menus.get()); ++row) {
        int id = integer(menus, row, 0);
        Json::Value menu;
        menu["id"] = id; menu["name"] = text(menus, row, 1);
        menu["hallAssignments"] = Json::Value(Json::arrayValue); menu["categories"] = Json::Value(Json::arrayValue);
        for (int a = 0; a < PQntuples(assignments.get()); ++a) {
            if (integer(assignments, a, 0) != id) continue;
            Json::Value assignment; assignment["hallId"] = integer(assignments, a, 1);
            assignment["isPrimary"] = boolean(assignments, a, 2); menu["hallAssignments"].append(assignment);
        }
        for (int root : roots[id]) menu["categories"].append(category_tree(root, categories, children));
        result["menus"].append(menu);
    }
    result["ingredients"] = Json::Value(Json::arrayValue); result["ingredientCategories"] = Json::Value(Json::arrayValue);
    auto ingredients = db.query("SELECT id,name,description,category_id FROM ingredients ORDER BY lower(name COLLATE \"C\"),id");
    for (int row = 0; row < PQntuples(ingredients.get()); ++row) {
        Json::Value item; item["id"] = integer(ingredients, row, 0); item["name"] = text(ingredients, row, 1);
        item["description"] = nullable(ingredients, row, 2); item["categoryId"] = integer(ingredients, row, 3);
        result["ingredients"].append(item);
    }
    auto ingredient_categories = db.query("SELECT id,name FROM ingredient_categories ORDER BY lower(name COLLATE \"C\"),id");
    for (int row = 0; row < PQntuples(ingredient_categories.get()); ++row) {
        Json::Value item; item["id"] = integer(ingredient_categories, row, 0); item["name"] = text(ingredient_categories, row, 1);
        item["ingredients"] = Json::Value(Json::arrayValue);
        for (const auto& ingredient : result["ingredients"])
            if (ingredient["categoryId"] == item["id"]) item["ingredients"].append(ingredient);
        result["ingredientCategories"].append(item);
    }
    return result;
}
Json::Value read_product_projection(Database& db, int id) {
    auto rows = db.query("SELECT id,name,description,value,menu_id,category_id,is_active "
        "FROM products WHERE id=$1", {number(id)});
    if (!PQntuples(rows.get())) throw AuthError(404, "PRODUCT_NOT_FOUND");
    auto primary = select_ids(db,
        "SELECT hall_id FROM menu_halls WHERE menu_id=$1 AND is_primary",
        {number(integer(rows, 0, 4))});
    auto assigned = select_ids(db, "SELECT hall_id FROM product_halls WHERE product_id=$1",
        {number(id)});
    auto categories = read_categories(db);
    auto found = categories.find(integer(rows, 0, 5));
    auto category = found == categories.end() ? CategoryProjection{} : found->second;
    Json::Value ingredients = read_product_ingredients(db)[id];
    if (!ingredients.isArray()) ingredients = Json::Value(Json::arrayValue);
    return event_product(rows, 0, effective_hall_ids(primary, assigned),
        event_description(rows, 0, 2), category, ingredients);
}
std::vector<Json::Value> read_products_for_events(Database& db) {
    auto rows = db.query("SELECT id,name,description,value,menu_id,category_id,is_active "
        "FROM products ORDER BY id");
    auto categories = read_categories(db);
    auto ingredients = read_product_ingredients(db);
    std::map<int, Json::Value> products;
    for (int row = 0; row < PQntuples(rows.get()); ++row) {
        auto found = categories.find(integer(rows, row, 5));
        auto category = found == categories.end() ? CategoryProjection{} : found->second;
        Json::Value product_ingredients = ingredients[integer(rows, row, 0)];
        if (!product_ingredients.isArray())
            product_ingredients = Json::Value(Json::arrayValue);
        auto product = event_product(rows, row, {}, event_description(rows, row, 2),
            category, product_ingredients);
        products.emplace(product["id"].asInt(), product);
    }
    // Unión por producto en una sola consulta: menú primario del salón y
    // asignaciones secundarias del producto, sin duplicados y ordenada.
    auto halls = db.query("SELECT p.id,h.hall_id FROM products p JOIN LATERAL ("
        "SELECT mh.hall_id FROM menu_halls mh WHERE mh.menu_id=p.menu_id AND mh.is_primary "
        "UNION SELECT ph.hall_id FROM product_halls ph WHERE ph.product_id=p.id"
        ") h ON true ORDER BY p.id,h.hall_id");
    std::map<int, Ids> hall_ids;
    for (int row = 0; row < PQntuples(halls.get()); ++row)
        hall_ids[integer(halls, row, 0)].push_back(integer(halls, row, 1));
    std::vector<Json::Value> result;
    for (auto& [id, product] : products) {
        product["hallIds"] = ids_json(hall_ids[id]);
        result.push_back(product);
    }
    return result;
}
}
