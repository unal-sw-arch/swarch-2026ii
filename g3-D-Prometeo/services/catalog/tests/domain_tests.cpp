#include "features/catalog/domain.h"
#include "features/auth/crypto.h"
#include <iostream>
using namespace catalog;
void check(bool value) { if (!value) throw std::runtime_error("check failed"); }
template<class F> void invalid(F f) {
    try { f(); } catch (const AuthError& e) { check(e.status == 422); return; }
    throw std::runtime_error("accepted invalid input");
}
int main() {
    try {
        check(path_id("12") == 12 && path_id("-1") == 0 && path_id("1x") == 0);
        check(positive_id(Json::Value(0)) == 0);
        check(positive_id(Json::Value("12")) == 12);
        check(path_id(" 1e1 ") == 10 && path_id("1.0") == 1);
        check(positive_id(Json::Value(true)) == 1);
        check(required_text("  café  ", 2, 80, "INVALID") == "café");
        check(optional_text(Json::nullValue, 500, "INVALID").isNull());
        invalid([] { id_list(strict_json("[1,1]"), "INVALID"); });
        invalid([] { required_text("a", 2, 80, "INVALID"); });
        check(same_ids({1,2}, {2,1}) && !same_ids({1,2}, {1}));
        auto body = strict_json(R"({"name":"Producto","value":1200,"categoryId":1,"ingredientIds":[],"hallIds":[]})");
        check(parse_product(body).value == 1200);
        check(parse_product(body, 2).category_id == 2);
        for (Json::Int64 limit : {2147483648LL,9007199254740991LL}) {
            body["value"] = limit; check(parse_product(body).value == limit);
        }
        body["value"] = Json::Int64(9007199254740992LL); invalid([&] { parse_product(body); });
        body["value"] = 0.5; invalid([&] { parse_product(body); });
        body["value"] = -1; invalid([&] { parse_product(body); });
        std::cout << "domain passed\n";
    } catch (const std::exception& e) { std::cerr << e.what() << '\n'; return 1; }
}
