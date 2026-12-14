#include "features/catalog/repository.h"
#include "features/catalog/postgres.h"
#include "features/auth/crypto.h"
#include <cstdlib>
#include <algorithm>
#include <future>
#include <iostream>
using namespace catalog;
void check(bool condition) { if (!condition) throw std::runtime_error("assertion failed"); }
template<class F> void rejects(F f, int status, const std::string& code) {
    try { f(); } catch (const AuthError& e) { check(e.status == status && e.what() == code); return; }
    throw std::runtime_error("accepted invalid request");
}
int main() {
    const auto* conninfo = std::getenv("CATALOG_TEST_DATABASE_URL");
    if (!conninfo) { std::cout << "SKIP: isolated TLS PostgreSQL not configured\n"; return 77; }
    try {
        PostgresRepository repo(conninfo);
        check(repo.healthy());
        PostgresRepository wrong_host(std::string(conninfo)+" host=wrong.invalid hostaddr=127.0.0.1");
        check(!wrong_host.healthy());
        PostgresRepository missing_ca(std::string(conninfo)+" sslrootcert=/missing-ca.crt");
        check(!missing_ca.healthy());
        // This suite requires its own fresh disposable database, never operational data.
        check(repo.snapshot()["menus"].empty());
        auto category = repo.mutate("POST","/ingredient-categories",strict_json(R"({"name":"Verduras"})")).body["category"];
        check(category["id"].asInt() > 0);
        rejects([&] { repo.mutate("POST","/ingredient-categories",strict_json(R"({"name":"Verduras"})")); },409,"INGREDIENT_CATEGORY_NAME_TAKEN");
        Json::Value input; input["name"] = "Tomate"; input["categoryId"] = category["id"];
        auto ingredient = repo.mutate("POST","/ingredients",input).body["ingredient"];
        auto menu = repo.mutate("POST","/menus",strict_json(R"({"name":"Principal","hallAssignments":[]})")).body["menu"];
        auto menu2 = repo.mutate("POST","/menus",strict_json(R"({"name":"Secundario","hallAssignments":[]})")).body["menu"];
        int menu_id = menu["id"].asInt(), secondary_id = menu2["id"].asInt();
        auto category_path = "/menus/" + number(menu_id) + "/categories";
        auto first = repo.mutate("POST",category_path,strict_json(R"({"name":"Entradas","isSpecial":true})")).body["category"];
        auto second = repo.mutate("POST",category_path,strict_json(R"({"name":"Fuertes"})")).body["category"];
        Json::Value child_body; child_body["name"] = "Subcategoría"; child_body["parentCategoryId"] = first["id"];
        child_body["isSpecial"] = false;
        auto child = repo.mutate("POST",category_path,child_body).body["category"];
        check(child["isSpecial"].asBool());
        Json::Value rename; rename["name"] = "Nueva subcategoría";
        auto renamed = repo.mutate("PATCH","/categories/"+number(child["id"].asInt()),rename);
        check(renamed.body["category"]["name"] == rename["name"]);
        child_body["parentCategoryId"] = 999999;
        rejects([&] { repo.mutate("POST",category_path,child_body); },422,"INVALID_PARENT_CATEGORY");
        Json::Value order; order["categoryIds"] = ids_json({second["id"].asInt(),first["id"].asInt()});
        repo.mutate("PUT","/menus/" + number(menu_id) + "/category-order",order);
        check(repo.snapshot(menu_id)["menus"][0]["categories"][0]["id"] == second["id"]);
        order["categoryIds"] = ids_json({first["id"].asInt()});
        rejects([&] { repo.mutate("PUT","/menus/" + number(menu_id) + "/category-order",order); },422,"INVALID_CATEGORY_ORDER");
        auto one = std::async(std::launch::async,[&] { return repo.mutate("POST",category_path,strict_json(R"({"name":"Concurrente uno"})")); });
        auto two = std::async(std::launch::async,[&] { return repo.mutate("POST",category_path,strict_json(R"({"name":"Concurrente dos"})")); });
        check(one.get().status == 201 && two.get().status == 201);
        Ids roots;
        auto before_concurrency = repo.snapshot(menu_id);
        for (const auto& category_row : before_concurrency["menus"][0]["categories"])
            roots.push_back(category_row["id"].asInt());
        std::reverse(roots.begin(),roots.end());
        Json::Value concurrent_order; concurrent_order["categoryIds"] = ids_json(roots);
        auto reorder = std::async(std::launch::async,[&] {
            try { return repo.mutate("PUT","/menus/"+number(menu_id)+"/category-order",concurrent_order).status; }
            catch (const AuthError& e) { check(e.what() == std::string("INVALID_CATEGORY_ORDER")); return e.status; }
        });
        auto create = std::async(std::launch::async,[&] {
            return repo.mutate("POST",category_path,strict_json(R"({"name":"Concurrente con orden"})")).status;
        });
        int reordered = reorder.get();
        check((reordered == 200 || reordered == 422) && create.get() == 201);
        Database verified(conninfo);
        auto positions = verified.query("SELECT COUNT(*),COUNT(DISTINCT position),MIN(position),MAX(position) "
            "FROM menu_categories WHERE menu_id=$1 AND parent_category_id IS NULL",{number(menu_id)});
        check(integer(positions,0,0) == 5 && integer(positions,0,1) == 5 &&
              integer(positions,0,2) == 0 && integer(positions,0,3) == 4);
        Json::Value product = strict_json(R"({"name":"Plato","description":null,"value":2147483648,"ingredientIds":[],"hallIds":[]})");
        product["categoryId"] = first["id"]; product["ingredientIds"].append(ingredient["id"]);
        auto product_path = "/menus/" + number(menu_id) + "/products";
        rejects([&] { repo.mutate("POST","/menus/"+number(secondary_id)+"/products",product); },422,"INVALID_PRODUCT");
        auto created = repo.mutate("POST",product_path,product).body["product"];
        check(created["value"].asInt64() == 2147483648LL);
        int id = created["id"].asInt();
        // A product in a subcategory exercises the ancestor path.
        Json::Value deep = product;
        deep["name"] = "Profundo";
        deep["description"] = "con ancestros";
        deep["categoryId"] = child["id"];
        deep["value"] = 1000;
        auto deep_created = repo.mutate("POST", product_path, deep).body["product"];
        int deep_id = deep_created["id"].asInt();
        product["value"] = Json::Int64(9007199254740991LL);
        auto updated = repo.mutate("PATCH","/products/" + number(id),product).body["product"];
        check(updated["value"].asInt64() == 9007199254740991LL);
        product["value"] = Json::Int64(9007199254740992LL);
        rejects([&] { repo.mutate("PATCH","/products/" + number(id),product); },422,"INVALID_PRODUCT");
        Json::Value assignment; assignment["primaryMenuId"] = secondary_id;
        assignment["secondaryMenus"] = Json::Value(Json::arrayValue);
        Json::Value item; item["menuId"] = menu_id; item["productIds"] = ids_json({id});
        assignment["secondaryMenus"].append(item);
        check(repo.mutate("PUT","/halls/999/menus",assignment).status == 200);
        check(repo.snapshot(menu_id)["menus"][0]["hallAssignments"][0]["hallId"] == 999);
        auto bad_assignment = assignment;
        bad_assignment["secondaryMenus"][0]["productIds"] = ids_json({999999});
        rejects([&] { repo.mutate("PUT","/halls/999/menus",bad_assignment); },422,"INVALID_MENU_ASSIGNMENTS");
        check(repo.snapshot(menu_id)["menus"][0]["hallAssignments"][0]["hallId"] == 999);
        auto conflict = strict_json(R"({"name":"Duplicado","hallAssignments":[{"hallId":999,"isPrimary":true}]})");
        rejects([&] { repo.mutate("POST","/menus",conflict); },409,"PRIMARY_MENU_TAKEN");
        // Failed multi-statement creation must roll back its inserted menu.
        check(repo.snapshot()["menus"].size() == 2);
        product["value"] = 1200; product["hallIds"] = ids_json({999});
        check(repo.mutate("PATCH","/products/" + number(id),product).status == 200);
        // El salón primario del menú y los product_halls forman hallIds efectivos.
        Json::Value primary_assignment; primary_assignment["primaryMenuId"] = menu_id;
        primary_assignment["secondaryMenus"] = Json::Value(Json::arrayValue);
        auto hall_change = repo.mutate("PUT","/halls/1000/menus",primary_assignment);
        check(hall_change.status == 200);
        bool published = false;
        for (const auto& event : hall_change.product_events)
            if (event["id"].asInt() == id) {
                published = true;
                check(event["hallIds"] == ids_json({999,1000}));
            }
        check(published);
        auto bootstrap_product = [&](const std::vector<Json::Value>& products) {
            for (const auto& item : products) if (item["id"].asInt() == id) return item;
            throw std::runtime_error("bootstrap product missing");
        };
        auto active_event = bootstrap_product(repo.bootstrap_products());
        check(active_event["active"].asBool() && active_event["value"].asInt64() == 1200);
        check(active_event["hallIds"] == ids_json({999,1000}));
        // La proyección amplía el evento con la ruta de categoría, su carácter
        // especial y los ingredientes ordenados por id.
        check(active_event["categoryName"] == "Entradas");
        check(active_event["categorySpecial"].asBool());
        check(active_event["ingredients"].size() == 1 &&
            active_event["ingredients"][0]["id"] == ingredient["id"] &&
            active_event["ingredients"][0]["name"] == "Tomate");
        auto deep_event = [&] {
            for (const auto& item : repo.bootstrap_products())
                if (item["id"].asInt() == deep_id) return item;
            throw std::runtime_error("deep bootstrap product missing");
        }();
        check(deep_event["categoryName"] == "Entradas \u203a Nueva subcategoría" &&
            deep_event["categorySpecial"].asBool() &&
            deep_event["description"] == "con ancestros");
        Json::Value product_order; product_order["productIds"] = ids_json({id});
        repo.mutate("PUT","/categories/" + number(first["id"].asInt()) + "/product-order",product_order);
        check(repo.mutate("DELETE","/products/" + number(id),{}).status == 204);
        check(repo.mutate("DELETE","/products/" + number(deep_id),{}).status == 204);
        rejects([&] { repo.mutate("DELETE","/products/" + number(id),{}); },404,"PRODUCT_NOT_FOUND");
        // El bootstrap incluye productos inactivos para reconstruir la proyección.
        auto inactive_event = bootstrap_product(repo.bootstrap_products());
        check(!inactive_event["active"].asBool() &&
              inactive_event["hallIds"] == ids_json({999,1000}));
        auto after_delete = repo.snapshot(menu_id);
        for (const auto& category_row : after_delete["menus"][0]["categories"])
            check(category_row["products"].empty());
        ValidatedProof replay{"jkt","jti",1700000061};
        auto accept1 = std::async(std::launch::async,[&] { return repo.consume(replay,1700000000); });
        auto accept2 = std::async(std::launch::async,[&] { return repo.consume(replay,1700000000); });
        check(accept1.get() != accept2.get());
        PostgresRepository restarted(conninfo); check(!restarted.consume(replay,1700000000));
        check(restarted.consume({"jkt","jti",1700000122},1700000061));
        std::cout << "postgres passed: snapshots, mutations, concurrent creation, limits, assignment, logical delete, persistent concurrent replay\n";
    } catch (const std::exception& e) { std::cerr << e.what() << '\n'; return 1; }
}
