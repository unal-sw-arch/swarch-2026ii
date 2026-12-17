#include "features/catalog/product_events.h"
#include "features/auth/crypto.h"
#include <iostream>
#include <stdexcept>
#include <string>
#include <vector>
using namespace catalog;
namespace {
void check(bool condition, const char* message) {
    if (!condition) throw std::runtime_error(message);
}
Json::Value product(int id, const std::string& name, std::int64_t value, bool active,
                    Ids halls) {
    Json::Value item;
    item["id"] = id;
    item["name"] = name;
    item["value"] = Json::Int64(value);
    item["active"] = active;
    item["menuId"] = 1;
    item["categoryId"] = 2;
    item["hallIds"] = ids_json(halls);
    item["description"] = Json::Value(Json::nullValue);
    item["categoryName"] = "Bebidas \u203a Calientes";
    item["categorySpecial"] = false;
    item["ingredients"] = Json::Value(Json::arrayValue);
    Json::Value ingredient;
    ingredient["id"] = 2;
    ingredient["name"] = "Leche";
    item["ingredients"].append(ingredient);
    return item;
}
class FakeTransport final : public ProductEventTransport {
public:
    std::vector<std::string> bodies;
    bool fail = false;
    void publish(const std::string& body) override {
        if (fail) throw std::runtime_error("broker down");
        bodies.push_back(body);
    }
};
Json::Value body(const std::string& text) { return strict_json(text); }
void check_upsert(const Json::Value& event, int id, const std::string& name,
                  std::int64_t value, bool active, Ids halls) {
    check(event["kind"] == "product.upserted", "kind");
    check(event["productId"].asInt() == id, "productId");
    check(event["occurredAt"] == "2026-11-26T12:00:00Z", "occurredAt");
    const auto& item = event["product"];
    check(item.size() == 11, "exact product fields");
    check(item["id"].asInt() == id, "id");
    check(item["name"].asString() == name, "name");
    check(item["value"].asInt64() == value, "value");
    check(item["active"].asBool() == active, "active");
    check(item["menuId"].asInt() == 1, "menuId");
    check(item["categoryId"].asInt() == 2, "categoryId");
    check(item["hallIds"].size() == halls.size(), "hallIds size");
    for (Json::ArrayIndex index = 0; index < halls.size(); ++index)
        check(item["hallIds"][index].asInt() == halls[index], "hallIds order");
    check(item["description"].isNull(), "description default");
    check(item["categoryName"] == "Bebidas \u203a Calientes", "categoryName");
    check(item["categorySpecial"].isBool() && !item["categorySpecial"].asBool(),
        "categorySpecial");
    check(item["ingredients"].isArray() && item["ingredients"].size() == 1 &&
        item["ingredients"][0]["id"].asInt() == 2 &&
        item["ingredients"][0]["name"] == "Leche", "ingredients");
}
}
int main() {
    try {
        check(effective_hall_ids({1, 2}, {2, 3}) == Ids({1, 2, 3}), "effective union");
        check(effective_hall_ids({}, {}) == Ids({}), "effective empty");
        check(effective_hall_ids({4}, {}) == Ids({4}), "effective primary only");
        // Reasignar menús afecta al primario anterior y al nuevo, y a los
        // productos secundarios previos y nuevos, sin duplicados.
        check(affected_product_ids({1, 2}, {2, 3}, {4}, {3, 5}) == Ids({1, 2, 3, 4, 5}),
              "affected product union");
        check(affected_product_ids({}, {}, {}, {}) == Ids({}), "affected empty");
        check(affected_product_ids({9}, {}, {}, {}) == Ids({9}), "affected primary only");

        FakeTransport transport;
        ProductEventPublisher publisher(transport, [] { return 1795694400; });
        // Alta.
        publisher.publish(product(5, "Café", 3500, true, {1, 2}));
        check(transport.bodies.size() == 1, "alta published once");
        check_upsert(body(transport.bodies[0]), 5, "Café", 3500, true, {1, 2});
        // Actualización.
        publisher.publish(product(5, "Café grande", 4200, true, {2, 3}));
        check(transport.bodies.size() == 2, "actualización published");
        check_upsert(body(transport.bodies[1]), 5, "Café grande", 4200, true, {2, 3});
        // Baja lógica.
        publisher.publish(product(5, "Café grande", 4200, false, {2, 3}));
        check(transport.bodies.size() == 3, "baja published");
        check_upsert(body(transport.bodies[2]), 5, "Café grande", 4200, false, {2, 3});

        // Un emisor antiguo sin los campos de personalización sigue generando
        // un cuerpo completo con los valores por defecto del contrato.
        Json::Value legacy;
        legacy["id"] = 8; legacy["name"] = "Antiguo"; legacy["value"] = 100;
        legacy["active"] = true; legacy["menuId"] = 1; legacy["categoryId"] = 2;
        legacy["hallIds"] = ids_json({1});
        publisher.publish(legacy);
        auto legacy_event = body(transport.bodies.back())["product"];
        check(legacy_event.size() == 11 && legacy_event["id"].asInt() == 8 &&
            legacy_event["description"].isNull() &&
            legacy_event["categoryName"].asString().empty() &&
            legacy_event["categorySpecial"].isBool() &&
            !legacy_event["categorySpecial"].asBool() &&
            legacy_event["ingredients"].isArray() &&
            legacy_event["ingredients"].empty(), "legacy defaults");

        // Bootstrap: todos los productos existentes, incluidos inactivos.
        std::vector<Json::Value> existing{product(1, "Agua", 100, true, {1}),
                                          product(2, "Retirado", 0, false, {})};
        publisher.bootstrap(existing);
        check(transport.bodies.size() == 6, "bootstrap publishes each product");
        check_upsert(body(transport.bodies[4]), 1, "Agua", 100, true, {1});
        check_upsert(body(transport.bodies[5]), 2, "Retirado", 0, false, {});

        // Un fallo de broker nunca propaga ni impide el siguiente evento.
        FakeTransport failing;
        failing.fail = true;
        ProductEventPublisher best_effort(failing, [] { return 1795694400; });
        best_effort.publish(product(9, "Sin broker", 1, true, {}));
        best_effort.bootstrap(existing);
        check(failing.bodies.empty(), "failure contained");

        // Secuencia: el publicador sigue publicando tras un fallo.
        int calls = 0;
        class FlakyTransport final : public ProductEventTransport {
        public:
            int* calls;
            explicit FlakyTransport(int* value) : calls(value) {}
            void publish(const std::string&) override {
                if (++*calls == 1) throw std::runtime_error("first fails");
            }
        } flaky(&calls);
        ProductEventPublisher after_failure(flaky, [] { return 1795694400; });
        after_failure.publish(product(1, "Uno", 1, true, {}));
        after_failure.publish(product(2, "Dos", 2, true, {}));
        check(calls == 2, "next event attempted after failure");

        std::cout << "product events passed\n";
    } catch (const std::exception& error) {
        std::cerr << error.what() << '\n';
        return 1;
    }
}
