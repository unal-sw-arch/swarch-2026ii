#include "repository.h"
#include "postgres.h"
#include "product_events.h"
#include <algorithm>
#include <regex>
#include <set>
namespace catalog {
namespace {
using NullableId = std::optional<std::string>;
void require(bool condition, const char* code) { if (!condition) throw AuthError(422, code); }
bool exists(Database& db, const std::string& table, int id) {
    return id && !select_ids(db, "SELECT id FROM " + table + " WHERE id=$1", {number(id)}).empty();
}
void found(Database& db, const std::string& table, int id, const char* code) {
    if (!exists(db, table, id)) throw AuthError(404, code);
}
Json::Value wrap(const char* name, Json::Value value) {
    Json::Value result; result[name] = std::move(value); return result;
}
NullableId parent_id(const Json::Value& body, const char* code) {
    if (body["parentCategoryId"].isNull()) return {};
    int id = positive_id(body["parentCategoryId"]); require(id > 0, code); return number(id);
}
std::optional<std::string> description(const Json::Value& value) {
    return value.isNull() ? std::nullopt : std::optional(value.asString());
}
Reply ingredient_category(Database& db, const Json::Value& body) {
    auto name = required_text(body["name"], 2, 80, "INVALID_INGREDIENT_CATEGORY");
    int id = 0;
    try { id = db.insert("INSERT INTO ingredient_categories(name) VALUES($1)", {name}); }
    catch (const DatabaseError& e) {
        if (e.state == "23505") throw AuthError(409, "INGREDIENT_CATEGORY_NAME_TAKEN");
        throw;
    }
    Json::Value category; category["id"] = id; category["name"] = name;
    category["ingredients"] = Json::Value(Json::arrayValue);
    return {201, wrap("category", category)};
}
Reply ingredient(Database& db, const Json::Value& body) {
    auto name = required_text(body["name"], 2, 80, "INVALID_INGREDIENT");
    auto desc = optional_text(body["description"], 500, "INVALID_INGREDIENT");
    int category = positive_id(body["categoryId"]);
    require(exists(db, "ingredient_categories", category), "INVALID_INGREDIENT");
    int id = 0;
    try { id = db.insert("INSERT INTO ingredients(name,description,category_id) VALUES($1,$2,$3)", {name,description(desc),number(category)}); }
    catch (const DatabaseError& e) {
        if (e.state == "23505") throw AuthError(409, "INGREDIENT_NAME_TAKEN");
        throw;
    }
    Json::Value item; item["id"] = id; item["name"] = name; item["description"] = desc; item["categoryId"] = category;
    return {201, wrap("ingredient", item)};
}
Reply menu(Database& db, const Json::Value& body) {
    auto name = required_text(body["name"], 2, 80, "INVALID_MENU");
    const auto& assignments = body["hallAssignments"]; require(assignments.isArray(), "INVALID_MENU");
    std::set<int> halls;
    for (const auto& item : assignments) {
        require(item.isObject(), "INVALID_MENU");
        int hall = positive_id(item["hallId"]);
        require(item.isObject() && hall && item["isPrimary"].isBool() && halls.insert(hall).second, "INVALID_MENU");
    }
    int id = 0;
    try {
        id = db.insert("INSERT INTO menu(name) VALUES($1)", {name});
        for (const auto& item : assignments)
            db.query("INSERT INTO menu_halls(menu_id,hall_id,is_primary) VALUES($1,$2,$3)",
                {number(id),number(positive_id(item["hallId"])),item["isPrimary"].asBool() ? "true" : "false"});
    } catch (const DatabaseError& e) {
        if (e.state == "23505") throw AuthError(409,
            e.constraint == "menu_halls_one_primary_per_hall_idx" ? "PRIMARY_MENU_TAKEN" : "MENU_NAME_TAKEN");
        throw;
    }
    return {201, wrap("menu", read_snapshot(db, id)["menus"][0])};
}
Reply create_category(Database& db, int menu, const Json::Value& body) {
    found(db, "menu", menu, "MENU_NOT_FOUND");
    auto name = required_text(body["name"], 2, 60, "INVALID_CATEGORY");
    auto parent = parent_id(body, "INVALID_CATEGORY");
    bool special = body["isSpecial"].isBool() && body["isSpecial"].asBool();
    if (parent) {
        auto row = db.query("SELECT is_special FROM menu_categories WHERE id=$1 AND menu_id=$2", {*parent,number(menu)});
        require(PQntuples(row.get()) == 1, "INVALID_PARENT_CATEGORY");
        special = std::string(PQgetvalue(row.get(), 0, 0)) == "t";
    }
    auto position = select_ids(db, "SELECT COALESCE(MAX(position)+1,0) FROM menu_categories "
        "WHERE menu_id=$1 AND parent_category_id IS NOT DISTINCT FROM $2::integer", {number(menu),parent}).at(0);
    int id = db.insert("INSERT INTO menu_categories(menu_id,name,parent_category_id,is_special,position) "
        "VALUES($1,$2,$3,$4,$5)", {number(menu),name,parent,special ? "true" : "false",number(position)});
    Json::Value category; category["id"] = id; category["menuId"] = menu; category["name"] = name;
    category["parentCategoryId"] = parent ? Json::Value(path_id(*parent)) : Json::Value(Json::nullValue);
    category["isSpecial"] = special; category["products"] = Json::Value(Json::arrayValue);
    category["subcategories"] = Json::Value(Json::arrayValue);
    return {201, wrap("category", category)};
}
Reply category_order(Database& db, int menu, const Json::Value& body) {
    found(db, "menu", menu, "MENU_NOT_FOUND");
    auto parent = parent_id(body, "INVALID_CATEGORY_ORDER");
    auto ids = id_list(body["categoryIds"], "INVALID_CATEGORY_ORDER");
    auto current = select_ids(db, "SELECT id FROM menu_categories WHERE menu_id=$1 "
        "AND parent_category_id IS NOT DISTINCT FROM $2::integer", {number(menu),parent});
    require(same_ids(current, ids), "INVALID_CATEGORY_ORDER");
    // Unique positions are immediate constraints. Move every sibling beyond the
    // old range before assigning the final dense permutation (all under lock).
    db.query("UPDATE menu_categories SET position=position+(SELECT COALESCE(MAX(position),0)+1 "
        "FROM menu_categories WHERE menu_id=$1 AND parent_category_id IS NOT DISTINCT FROM $2::integer) "
        "WHERE menu_id=$1 AND parent_category_id IS NOT DISTINCT FROM $2::integer", {number(menu),parent});
    for (std::size_t i = 0; i < ids.size(); ++i)
        db.query("UPDATE menu_categories SET position=$1 WHERE id=$2", {std::to_string(i),number(ids[i])});
    return {200, wrap("categoryIds", ids_json(ids))};
}
Reply rename_category(Database& db, int id, const Json::Value& body) {
    auto row = db.query("SELECT menu_id FROM menu_categories WHERE id=$1", {number(id)});
    if (!id || !PQntuples(row.get())) throw AuthError(404, "CATEGORY_NOT_FOUND");
    auto name = required_text(body["name"], 2, 60, "INVALID_CATEGORY");
    db.query("UPDATE menu_categories SET name=$1 WHERE id=$2", {name,number(id)});
    Json::Value category; category["id"] = id; category["menuId"] = integer(row, 0, 0); category["name"] = name;
    return {200, wrap("category", category)};
}
void validate_product(Database& db, int menu, const ProductInput& product) {
    require(!select_ids(db, "SELECT id FROM menu_categories WHERE id=$1 AND menu_id=$2",
        {number(product.category_id),number(menu)}).empty(), "INVALID_PRODUCT");
    for (int ingredient : product.ingredients) require(exists(db, "ingredients", ingredient), "INVALID_PRODUCT");
    auto halls = select_ids(db, "SELECT hall_id FROM menu_halls WHERE menu_id=$1 AND NOT is_primary", {number(menu)});
    for (int hall : product.halls)
        require(std::find(halls.begin(), halls.end(), hall) != halls.end(), "INVALID_PRODUCT");
}
void product_relations(Database& db, int id, const ProductInput& product) {
    for (int ingredient : product.ingredients)
        db.query("INSERT INTO product_ingredients(product_id,ingredient_id) VALUES($1,$2)", {number(id),number(ingredient)});
    for (int hall : product.halls)
        db.query("INSERT INTO product_halls(product_id,hall_id) VALUES($1,$2)", {number(id),number(hall)});
}
Reply create_product(Database& db, int menu, const Json::Value& body) {
    found(db, "menu", menu, "MENU_NOT_FOUND");
    auto product = parse_product(body); validate_product(db, menu, product);
    auto position = select_ids(db, "SELECT COALESCE(MAX(position)+1,0) FROM category_product_positions WHERE category_id=$1", {number(product.category_id)}).at(0);
    int id = db.insert("INSERT INTO products(name,description,value,menu_id,category_id) VALUES($1,$2,$3,$4,$5)",
        {product.name,description(product.description),std::to_string(product.value),number(menu),number(product.category_id)});
    db.query("INSERT INTO category_product_positions(category_id,product_id,position) VALUES($1,$2,$3)",
        {number(product.category_id),number(id),number(position)});
    product_relations(db, id, product);
    Reply reply{201, wrap("product", read_product(db, id))};
    reply.product_events.push_back(read_product_projection(db, id));
    return reply;
}
Reply update_product(Database& db, int id, const Json::Value& body) {
    auto current = db.query("SELECT menu_id,category_id FROM products WHERE id=$1 AND is_active", {number(id)});
    if (!id || !PQntuples(current.get())) throw AuthError(404, "PRODUCT_NOT_FOUND");
    auto product = parse_product(body, integer(current, 0, 1));
    validate_product(db, integer(current, 0, 0), product);
    db.query("UPDATE products SET name=$1,description=$2,value=$3 WHERE id=$4",
        {product.name,description(product.description),std::to_string(product.value),number(id)});
    db.query("DELETE FROM product_ingredients WHERE product_id=$1", {number(id)});
    db.query("DELETE FROM product_halls WHERE product_id=$1", {number(id)});
    product_relations(db, id, product);
    Reply reply{200, wrap("product", read_product(db, id))};
    reply.product_events.push_back(read_product_projection(db, id));
    return reply;
}
Reply product_order(Database& db, int category, const Json::Value& body) {
    found(db, "menu_categories", category, "CATEGORY_NOT_FOUND");
    auto ids = id_list(body["productIds"], "INVALID_PRODUCT_ORDER");
    require(same_ids(select_ids(db, "SELECT id FROM products WHERE category_id=$1 AND is_active", {number(category)}), ids), "INVALID_PRODUCT_ORDER");
    db.query("DELETE FROM category_product_positions WHERE category_id=$1", {number(category)});
    for (std::size_t i = 0; i < ids.size(); ++i)
        db.query("INSERT INTO category_product_positions(category_id,product_id,position) VALUES($1,$2,$3)",
            {number(category),number(ids[i]),std::to_string(i)});
    return {200, wrap("productIds", ids_json(ids))};
}
Reply delete_product(Database& db, int id) {
    auto result = db.query("UPDATE products SET is_active=false WHERE id=$1 AND is_active RETURNING id", {number(id)});
    if (!id || !PQntuples(result.get())) throw AuthError(404, "PRODUCT_NOT_FOUND");
    // La baja lógica publica active=false con la proyección ya actualizada.
    Reply reply{204, Json::nullValue};
    reply.product_events.push_back(read_product_projection(db, id));
    return reply;
}
Reply hall_menus(Database& db, int hall, const Json::Value& body) {
    if (!hall) throw AuthError(404, "HALL_NOT_FOUND");
    int primary = positive_id(body["primaryMenuId"]);
    const auto& secondary = body["secondaryMenus"];
    require(primary && secondary.isArray() && exists(db, "menu", primary), "INVALID_MENU_ASSIGNMENTS");
    std::set<int> seen{primary};
    std::vector<std::pair<int, Ids>> parsed;
    for (const auto& item : secondary) {
        require(item.isObject(), "INVALID_MENU_ASSIGNMENTS");
        int menu = positive_id(item["menuId"]);
        require(item.isObject() && menu && seen.insert(menu).second && exists(db, "menu", menu), "INVALID_MENU_ASSIGNMENTS");
        auto ids = id_list(item["productIds"], "INVALID_MENU_ASSIGNMENTS");
        auto current = select_ids(db, "SELECT id FROM products WHERE menu_id=$1 AND is_active", {number(menu)});
        for (int id : ids) require(std::find(current.begin(), current.end(), id) != current.end(), "INVALID_MENU_ASSIGNMENTS");
        parsed.emplace_back(menu, ids);
    }
    // Productos cuya proyección depende de este salón antes del cambio.
    auto previous_primary = select_ids(db, "SELECT p.id FROM products p "
        "JOIN menu_halls mh ON mh.menu_id=p.menu_id AND mh.is_primary WHERE mh.hall_id=$1",
        {number(hall)});
    auto previous_assigned = select_ids(db, "SELECT product_id FROM product_halls WHERE hall_id=$1",
        {number(hall)});
    db.query("DELETE FROM product_halls WHERE hall_id=$1", {number(hall)});
    db.query("DELETE FROM menu_halls WHERE hall_id=$1", {number(hall)});
    db.query("INSERT INTO menu_halls(menu_id,hall_id,is_primary) VALUES($1,$2,true)", {number(primary),number(hall)});
    Json::Value result; result["primaryMenuId"] = primary; result["secondaryMenus"] = Json::Value(Json::arrayValue);
    Ids current_assigned;
    for (const auto& [menu, ids] : parsed) {
        db.query("INSERT INTO menu_halls(menu_id,hall_id,is_primary) VALUES($1,$2,false)", {number(menu),number(hall)});
        for (int id : ids) {
            db.query("INSERT INTO product_halls(product_id,hall_id) VALUES($1,$2)", {number(id),number(hall)});
            current_assigned.push_back(id);
        }
        Json::Value item; item["menuId"] = menu; item["productIds"] = ids_json(ids); result["secondaryMenus"].append(item);
    }
    auto current_primary = select_ids(db, "SELECT id FROM products WHERE menu_id=$1", {number(primary)});
    Reply reply{200, result};
    for (int id : affected_product_ids(previous_primary, previous_assigned,
                                       current_primary, current_assigned))
        reply.product_events.push_back(read_product_projection(db, id));
    return reply;
}
Reply route(Database& db, const std::string& method, const std::string& path, const Json::Value& body) {
    if (method == "POST" && path == "/ingredient-categories") return ingredient_category(db, body);
    if (method == "POST" && path == "/ingredients") return ingredient(db, body);
    if (method == "POST" && path == "/menus") return menu(db, body);
    std::smatch match;
    if (std::regex_match(path, match, std::regex(R"(/menus/([^/]+)/(categories|products|category-order))"))) {
        int id = path_id(match[1]); auto operation = match[2].str();
        if (method == "POST" && operation == "categories") return create_category(db, id, body);
        if (method == "POST" && operation == "products") return create_product(db, id, body);
        if (method == "PUT" && operation == "category-order") return category_order(db, id, body);
    }
    if (std::regex_match(path, match, std::regex(R"(/categories/([^/]+)(/product-order)?)"))) {
        int id = path_id(match[1]);
        if (method == "PATCH" && !match[2].matched) return rename_category(db, id, body);
        if (method == "PUT" && match[2].matched) return product_order(db, id, body);
    }
    if (std::regex_match(path, match, std::regex(R"(/products/([^/]+))"))) {
        int id = path_id(match[1]);
        if (method == "PATCH") return update_product(db, id, body);
        if (method == "DELETE") return delete_product(db, id);
    }
    if (method == "PUT" && std::regex_match(path, match, std::regex(R"(/halls/([^/]+)/menus)")))
        return hall_menus(db, path_id(match[1]), body);
    throw AuthError(404, "NOT_FOUND");
}
}
Reply PostgresRepository::mutate(const std::string& method, const std::string& path, const Json::Value& body) {
    Database db(conninfo_);
    db.query("BEGIN");
    // All admin writes share assignment/order invariants. The single transaction
    // writer is database-scoped and works across service instances, not a mutex.
    db.query("SELECT pg_advisory_xact_lock(17852026,1)");
    auto reply = route(db, method, path, body);
    db.query("COMMIT");
    // Connection destruction rolls back automatically on every exception.
    return reply;
}
}
