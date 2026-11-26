#include "features/halls/http_controller.h"
#include "features/orders/repository.h"
#include "fixtures.h"
#include <algorithm>
#include <iostream>
#include <map>
#include <set>
using namespace operation;
namespace {
void check_at(bool condition, int line) {
    if (!condition) throw std::runtime_error("assertion failed at line " +
        std::to_string(line));
}
#define check(condition) check_at(condition, __LINE__)
class FakeHalls final : public Repository {
public:
    std::vector<Hall> halls_store{{1, "Comedor", false, true, 4},
        {2, "Reservado", true, true, 2}, {3, "Terraza", false, false, 1}};
    int assignments = 0;
    bool healthy() override { return true; }
    bool consume(const ValidatedProof&, Timestamp) override { return true; }
    std::vector<Hall> halls(int) override { return halls_store; }
    std::optional<Layout> layout(int, int) override { return std::nullopt; }
    std::optional<HallVersions> versions(int, int hall_id) override {
        for (const auto& hall : halls_store)
            if (hall.id == hall_id)
                return HallVersions{hall, 4, 2, hall.orders_version};
        return std::nullopt;
    }
    std::optional<Hall> hall_for_user(int user_id, int hall_id) override {
        for (auto hall : halls_store)
            if (hall.id == hall_id) {
                hall.assigned = user_id == 7 && hall_id != 3;
                return hall;
            }
        return std::nullopt;
    }
    HallChange create_hall(const std::string&) override { throw AuthError(503, "DB"); }
    std::optional<HallChange> update_hall_hidden(int, bool) override { return std::nullopt; }
    EmployeeChange assign_employee(int, int) override { ++assignments; return {true, 4, 2, 1}; }
    EmployeeChange remove_employee(int, int) override { return {true, 4, 2, 1}; }
    std::optional<std::vector<int>> employee_ids(int) override { return std::nullopt; }
    TableChange create_table(int, const TableDraft&) override { throw AuthError(503, "DB"); }
    EntityChange delete_table(int, int) override { throw AuthError(503, "DB"); }
    WallChange create_wall(int, const WallDraft&) override { throw AuthError(503, "DB"); }
    EntityChange delete_wall(int, int) override { throw AuthError(503, "DB"); }
    GroupChange create_group(int, const std::string&) override { throw AuthError(503, "DB"); }
    EntityChange delete_group(int, int) override { throw AuthError(503, "DB"); }
    EntityChange add_table_to_group(int, int, int) override { throw AuthError(503, "DB"); }
    EntityChange remove_table_from_group(int, int, int) override { throw AuthError(503, "DB"); }
    std::optional<TableUpdate> update_table_geometry(int, int, const GeometryPatch&) override {
        return std::nullopt;
    }
    std::optional<WallUpdate> update_wall_geometry(int, int, const GeometryPatch&) override {
        return std::nullopt;
    }
};
class FakeOrders final : public OrdersRepository {
public:
    std::vector<Hall> halls{{1, "Comedor", false, true, 4},
        {2, "Reservado", true, true, 2}, {3, "Terraza", false, false, 1}};
    std::map<int, int> tables{{31, 1}, {32, 1}, {41, 2}};
    std::vector<Order> orders;
    std::vector<CatalogProduct> products{{5, "Café", 3500, true, 1, 2, {1, 2}, "x"},
        {6, "Té", 2000, true, 1, 2, {2}, "x"},
        {7, "Agua", 1000, false, 1, 2, {1}, "x"}};
    int next_order = 1, next_item = 100;
    long long version(int hall_id) const {
        for (const auto& hall : halls)
            if (hall.id == hall_id) return hall.orders_version;
        return 0;
    }
    Hall hall(int id) const {
        for (const auto& hall : halls) if (hall.id == id) return hall;
        throw AuthError(404, "HALL_NOT_FOUND");
    }
    Order* find(int id) {
        for (auto& order : orders) if (order.id == id) return &order;
        return nullptr;
    }
    static void refresh(Order& order) {
        if (order.status != OrderStatus::Closed) order.status = derived_order_status(order.items);
    }
    OrderChange change(int id, bool effective, bool created = false) {
        auto* order = find(id);
        if (!order) throw AuthError(404, "ORDER_NOT_FOUND");
        if (effective) halls[index(order->hall_id)].orders_version++;
        return OrderChange{*order, 4, 2, version(order->hall_id), effective, created};
    }
    std::size_t index(int hall_id) const {
        for (std::size_t i = 0; i < halls.size(); ++i)
            if (halls[i].id == hall_id) return i;
        throw AuthError(404, "HALL_NOT_FOUND");
    }
    std::optional<OrdersSnapshot> orders_snapshot(int, int hall_id) override {
        OrdersSnapshot snapshot;
        try { snapshot.hall = hall(hall_id); }
        catch (const AuthError&) { return std::nullopt; }
        snapshot.orders_version = version(hall_id);
        for (const auto& order : orders)
            if (order.hall_id == hall_id && order.status != OrderStatus::Closed)
                snapshot.orders.push_back(order);
        return snapshot;
    }
    std::optional<HallProducts> products_for_hall(int, int hall_id) override {
        HallProducts result;
        try { result.hall = hall(hall_id); }
        catch (const AuthError&) { return std::nullopt; }
        for (const auto& product : products)
            if (product.active &&
                std::find(product.hall_ids.begin(), product.hall_ids.end(), hall_id) !=
                    product.hall_ids.end())
                result.products.push_back(product);
        std::sort(result.products.begin(), result.products.end(),
            [](const CatalogProduct& left, const CatalogProduct& right) {
                return left.name != right.name ? left.name < right.name : left.id < right.id;
            });
        return result;
    }
    std::optional<OrderWithHall> order_with_hall(int, int order_id) override {
        auto* order = find(order_id);
        if (!order) return std::nullopt;
        return OrderWithHall{hall(order->hall_id), *order};
    }
    OrderChange create_table_order(int hall_id, int table_id, int user_id) override {
        (void)hall(hall_id);
        if (!tables.count(table_id) || tables[table_id] != hall_id)
            throw AuthError(404, "TABLE_NOT_FOUND");
        for (const auto& order : orders)
            if (order.hall_id == hall_id && order.table_id == table_id &&
                order.status != OrderStatus::Closed)
                return OrderChange{order, 4, 2, version(hall_id), false, false};
        Order order;
        order.id = next_order++;
        order.hall_id = hall_id;
        order.table_id = table_id;
        order.opened_by = user_id;
        order.opened_at = "2026-11-26T12:00:00Z";
        orders.push_back(order);
        return change(order.id, true, true);
    }
    OrderChange create_external_order(int hall_id,
        const std::optional<std::string>& customer_name, int user_id) override {
        (void)hall(hall_id);
        Order order;
        order.id = next_order++;
        order.hall_id = hall_id;
        order.external = true;
        order.customer_name = customer_name;
        order.opened_by = user_id;
        order.opened_at = "2026-11-26T12:00:00Z";
        orders.push_back(order);
        return change(order.id, true, true);
    }
    Order* open(int id) {
        auto* order = find(id);
        if (!order) throw AuthError(404, "ORDER_NOT_FOUND");
        if (order->status == OrderStatus::Closed) throw AuthError(409, "ORDER_CLOSED");
        return order;
    }
    OrderChange add_item(int order_id, int product_id, int quantity) override {
        auto* order = open(order_id);
        auto product = std::find_if(products.begin(), products.end(),
            [&](const CatalogProduct& candidate) {
                return candidate.id == product_id && candidate.active &&
                    std::find(candidate.hall_ids.begin(), candidate.hall_ids.end(),
                        order->hall_id) != candidate.hall_ids.end();
            });
        if (product == products.end()) throw AuthError(422, "PRODUCT_UNAVAILABLE");
        order->items.push_back({next_item++, product_id, product->name,
            product->value, quantity, 0});
        refresh(*order);
        return change(order_id, true);
    }
    OrderItem* item(Order& order, int item_id) {
        for (auto& item : order.items) if (item.id == item_id) return &item;
        throw AuthError(404, "ITEM_NOT_FOUND");
    }
    OrderChange update_item_quantity(int order_id, int item_id, int quantity) override {
        auto* order = open(order_id);
        auto* line = item(*order, item_id);
        if (quantity < line->delivered_quantity) throw AuthError(409, "ITEM_ALREADY_DELIVERED");
        if (quantity == line->quantity) return change(order_id, false);
        line->quantity = quantity;
        refresh(*order);
        return change(order_id, true);
    }
    OrderChange remove_item(int order_id, int item_id) override {
        auto* order = open(order_id);
        auto* line = item(*order, item_id);
        if (line->delivered_quantity != 0) throw AuthError(409, "ITEM_ALREADY_DELIVERED");
        order->items.erase(std::remove_if(order->items.begin(), order->items.end(),
            [&](const OrderItem& candidate) { return candidate.id == item_id; }),
            order->items.end());
        refresh(*order);
        return change(order_id, true);
    }
    OrderChange deliver(int order_id, int item_id, int quantity) override {
        auto* order = open(order_id);
        auto* line = item(*order, item_id);
        if (quantity > line->quantity - line->delivered_quantity)
            throw AuthError(422, "INVALID_DELIVERY");
        line->delivered_quantity += quantity;
        refresh(*order);
        return change(order_id, true);
    }
    OrderChange deliver_all(int order_id) override {
        auto* order = open(order_id);
        bool effective = false;
        for (auto& line : order->items)
            if (line.delivered_quantity < line.quantity) {
                line.delivered_quantity = line.quantity;
                effective = true;
            }
        refresh(*order);
        return change(order_id, effective);
    }
    OrderChange transfer(int order_id, int table_id) override {
        auto* order = open(order_id);
        if (order->external || !order->table_id) throw AuthError(422, "VALIDATION_ERROR");
        if (*order->table_id == table_id) return change(order_id, false);
        if (!tables.count(table_id) || tables[table_id] != order->hall_id)
            throw AuthError(404, "TABLE_NOT_FOUND");
        for (const auto& other : orders)
            if (other.id != order_id && other.table_id == table_id &&
                other.status != OrderStatus::Closed)
                throw AuthError(409, "TABLE_OCCUPIED");
        order->table_id = table_id;
        return change(order_id, true);
    }
    OrderChange close(int order_id, int user_id,
        const std::optional<std::string>& payment_method) override {
        auto* order = find(order_id);
        if (!order) throw AuthError(404, "ORDER_NOT_FOUND");
        if (order->status == OrderStatus::Closed) return change(order_id, false);
        order->status = OrderStatus::Closed;
        order->closed_at = "2026-11-26T13:00:00Z";
        order->closed_by = user_id;
        order->payment_method = payment_method;
        return change(order_id, true);
    }
};
class FakePublisher final : public EventPublisher {
public:
    std::vector<Json::Value> events;
    void publish(const Json::Value& event) override { events.push_back(event); }
};
drogon::HttpRequestPtr request(const fixture::Session& session, const std::string& token,
    const std::string& path, drogon::HttpMethod method, const std::string& verb,
    const std::string& body = "{}") {
    auto value = drogon::HttpRequest::newHttpRequest();
    value->setPath(path);
    value->setMethod(method);
    value->addHeader("Authorization", "DPoP " + token);
    value->addHeader("DPoP", session.proof(token, verb, path,
        "orders-" + std::to_string(reinterpret_cast<std::uintptr_t>(value.get()))));
    if (method != drogon::Delete) {
        value->addHeader("Content-Type", "application/json");
        value->setBody(body);
    }
    return value;
}
int status(const drogon::HttpResponsePtr& value) {
    return static_cast<int>(value->statusCode());
}
void expect_error(const drogon::HttpResponsePtr& value, int expected, const std::string& code) {
    if (status(value) != expected ||
        (*value->getJsonObject())["error"].asString() != code)
        throw std::runtime_error("unexpected error (expected " +
            std::to_string(expected) + " " + code + "): " +
            std::to_string(status(value)) + " " +
            (*value->getJsonObject())["error"].asString());
    check(value->getHeader("cache-control") == "no-store");
}
void expect_ok(const drogon::HttpResponsePtr& value, int expected) {
    if (status(value) != expected)
        throw std::runtime_error("unexpected status: expected " +
            std::to_string(expected) + " got " + std::to_string(status(value)) +
            " " + (*value->getJsonObject())["error"].asString());
    check(value->getHeader("cache-control") == "no-store");
}
}  // namespace
int main() {
    try {
        fixture::Session session;
        FakeHalls rooms;
        FakeOrders orders;
        FakePublisher publisher;
        WorkerPool workers(1, 8);
        Security security(session.public_key(), "test", "issuer", "https://example.test",
            [&] { return session.now; }, 60);
        HttpController controller(security, rooms, orders, workers,
            [&] { return session.now; }, publisher);
        auto admin = session.token();
        auto waiter = session.token("waiter", "operational", 7);

        expect_ok(controller.handle(request(session, waiter,
            "/api/v1/operation/halls/1/products", drogon::Get, "GET")), 200);
        auto products = controller.handle(request(session, waiter,
            "/api/v1/operation/halls/1/products", drogon::Get, "GET"))->getJsonObject();
        check((*products)["hallId"].asInt() == 1 && (*products)["products"].size() == 1);
        check((*products)["products"][0]["id"].asInt() == 5);
        expect_error(controller.handle(request(session, waiter,
            "/api/v1/operation/halls/3/products", drogon::Get, "GET")), 403, "HALL_FORBIDDEN");
        expect_error(controller.handle(request(session, waiter,
            "/api/v1/operation/halls/999/orders", drogon::Get, "GET")), 404, "HALL_NOT_FOUND");

        // Create/reuse a table order: 201 then 200, one version and one event.
        auto created = controller.handle(request(session, waiter,
            "/api/v1/operation/halls/1/tables/31/orders", drogon::Post, "POST"));
        expect_ok(created, 201);
        auto order_id = (*created->getJsonObject())["order"]["id"].asInt();
        check((*created->getJsonObject())["order"]["tableId"].asInt() == 31);
        check((*created->getJsonObject())["order"]["status"] == "waiting");
        check(orders.version(1) == 5 && publisher.events.size() == 1);
        check(publisher.events[0]["kind"] == "order.created" &&
            publisher.events[0]["entityId"].asInt() == order_id &&
            publisher.events[0]["ordersVersion"].asInt64() == 5 &&
            publisher.events[0]["fields"]["order"]["id"].asInt() == order_id);
        auto reused = controller.handle(request(session, waiter,
            "/api/v1/operation/halls/1/tables/31/orders", drogon::Post, "POST"));
        expect_ok(reused, 200);
        check((*reused->getJsonObject())["order"]["id"].asInt() == order_id);
        check(orders.version(1) == 5 && publisher.events.size() == 1);

        // External order.
        auto external = controller.handle(request(session, admin,
            "/api/v1/operation/halls/2/orders", drogon::Post, "POST",
            R"({"external":true,"customerName":"Mostrador"})"));
        expect_ok(external, 201);
        auto external_id = (*external->getJsonObject())["order"]["id"].asInt();
        check((*external->getJsonObject())["order"]["external"].asBool());
        check((*external->getJsonObject())["order"]["tableId"].isNull());
        check(orders.version(2) == 3 && publisher.events.back()["kind"] == "order.created");

        // Items: unavailable product, add, quantity and delivery rules.
        auto base = "/api/v1/operation/orders/" + std::to_string(order_id);
        expect_error(controller.handle(request(session, waiter, base + "/items",
            drogon::Post, "POST", R"({"productId":7,"quantity":1})")),
            422, "PRODUCT_UNAVAILABLE");
        auto added = controller.handle(request(session, waiter, base + "/items",
            drogon::Post, "POST", R"({"productId":5,"quantity":2})"));
        expect_ok(added, 200);
        auto item_id = (*added->getJsonObject())["order"]["items"][0]["id"].asInt();
        check((*added->getJsonObject())["order"]["total"].asInt64() == 7000);
        check(publisher.events.back()["kind"] == "order.item_added" &&
            publisher.events.back()["fields"]["order"]["items"].size() == 1);
        auto item_path = base + "/items/" + std::to_string(item_id);
        expect_error(controller.handle(request(session, waiter, item_path + "/deliver",
            drogon::Post, "POST", R"({"quantity":3})")), 422, "INVALID_DELIVERY");
        expect_ok(controller.handle(request(session, waiter, item_path + "/deliver",
            drogon::Post, "POST", R"({"quantity":2})")), 200);
        expect_error(controller.handle(request(session, waiter, item_path,
            drogon::Patch, "PATCH", R"({"quantity":1})")), 409, "ITEM_ALREADY_DELIVERED");
        expect_error(controller.handle(request(session, waiter, item_path,
            drogon::Delete, "DELETE")), 409, "ITEM_ALREADY_DELIVERED");
        auto patched = controller.handle(request(session, waiter, item_path,
            drogon::Patch, "PATCH", R"({"quantity":3})"));
        expect_ok(patched, 200);
        check(publisher.events.back()["kind"] == "order.item_updated");
        check(orders.find(order_id)->status == OrderStatus::Waiting);

        // deliver-all reaches eating, then a new line returns to waiting.
        auto delivered = controller.handle(request(session, waiter, base + "/deliver-all",
            drogon::Post, "POST"));
        expect_ok(delivered, 200);
        check((*delivered->getJsonObject())["order"]["status"] == "eating");
        check(publisher.events.back()["kind"] == "order.delivered");
        auto events = publisher.events.size();
        expect_ok(controller.handle(request(session, waiter, base + "/deliver-all",
            drogon::Post, "POST")), 200);
        check(publisher.events.size() == events);
        auto waiting_again = controller.handle(request(session, waiter, base + "/items",
            drogon::Post, "POST", R"({"productId":5,"quantity":1})"));
        expect_ok(waiting_again, 200);
        check((*waiting_again->getJsonObject())["order"]["status"] == "waiting");
        auto extra_item = (*waiting_again->getJsonObject())["order"]["items"].size() - 1;
        auto extra_id = (*waiting_again->getJsonObject())["order"]["items"][extra_item]["id"].asInt();
        auto removed = controller.handle(request(session, waiter,
            base + "/items/" + std::to_string(extra_id), drogon::Delete, "DELETE"));
        expect_ok(removed, 200);
        check((*removed->getJsonObject())["order"]["status"] == "eating");
        check(publisher.events.back()["kind"] == "order.item_removed");

        // Transfer: same table no-op, occupied table conflict, free table works.
        auto occupied = controller.handle(request(session, waiter,
            "/api/v1/operation/halls/1/tables/32/orders", drogon::Post, "POST"));
        expect_ok(occupied, 201);
        auto occupied_id = (*occupied->getJsonObject())["order"]["id"].asInt();
        auto before_transfer = orders.version(1);
        auto events_before = publisher.events.size();
        auto same = controller.handle(request(session, waiter, base + "/transfer",
            drogon::Post, "POST", R"({"tableId":31})"));
        expect_ok(same, 200);
        check(orders.version(1) == before_transfer && publisher.events.size() == events_before);
        expect_error(controller.handle(request(session, waiter, base + "/transfer",
            drogon::Post, "POST", R"({"tableId":32})")), 409, "TABLE_OCCUPIED");
        // Free the second table and transfer between tables.
        expect_ok(controller.handle(request(session, waiter,
            "/api/v1/operation/orders/" + std::to_string(occupied_id) + "/close",
            drogon::Post, "POST")), 200);
        auto moved = controller.handle(request(session, waiter, base + "/transfer",
            drogon::Post, "POST", R"({"tableId":32})"));
        expect_ok(moved, 200);
        check((*moved->getJsonObject())["order"]["tableId"].asInt() == 32);
        check(publisher.events.back()["kind"] == "order.transferred");
        expect_error(controller.handle(request(session, waiter, base + "/transfer",
            drogon::Post, "POST", R"({"tableId":999})")), 404, "TABLE_NOT_FOUND");

        // Close is idempotent, frees the table and publishes once.
        auto closing_version = orders.version(1);
        auto closed = controller.handle(request(session, waiter, base + "/close",
            drogon::Post, "POST", R"({"paymentMethod":"cash"})"));
        expect_ok(closed, 200);
        check((*closed->getJsonObject())["order"]["status"] == "closed");
        check((*closed->getJsonObject())["order"]["closedBy"].asInt() == 7);
        check((*closed->getJsonObject())["order"]["paymentMethod"] == "cash");
        check(orders.version(1) == closing_version + 1);
        check(publisher.events.back()["kind"] == "order.closed");
        auto closed_events = publisher.events.size();
        auto reopened = controller.handle(request(session, waiter,
            "/api/v1/operation/halls/1/tables/32/orders", drogon::Post, "POST"));
        expect_ok(reopened, 201);
        check((*reopened->getJsonObject())["order"]["id"].asInt() != order_id);
        auto events_after_reopen = publisher.events.size();
        auto again = controller.handle(request(session, waiter, base + "/close",
            drogon::Post, "POST"));
        expect_ok(again, 200);
        check(orders.version(1) == closing_version + 2 &&  // one close + one create
            publisher.events.size() == events_after_reopen);

        // Snapshot only lists open orders and carries ordersVersion; a closed
        // order remains readable through GET /orders/{id}.
        auto snapshot = controller.handle(request(session, waiter,
            "/api/v1/operation/halls/1/orders", drogon::Get, "GET"));
        expect_ok(snapshot, 200);
        auto body = *snapshot->getJsonObject();
        check(body["hallId"].asInt() == 1 && body["ordersVersion"].asInt64() == orders.version(1));
        check(body["orders"].size() == 1);
        check(body["orders"][0]["id"].asInt() != order_id);
        auto read = controller.handle(request(session, waiter, base, drogon::Get, "GET"));
        expect_ok(read, 200);
        check((*read->getJsonObject())["order"]["status"] == "closed");
        expect_error(controller.handle(request(session, waiter,
            "/api/v1/operation/orders/999", drogon::Get, "GET")), 404, "ORDER_NOT_FOUND");
        expect_error(controller.handle(request(session, waiter, base + "/items",
            drogon::Post, "POST", R"({"productId":5,"quantity":1})")),
            409, "ORDER_CLOSED");

        // A waiter is denied a hidden hall even when assigned; admin keeps it.
        expect_error(controller.handle(request(session, waiter,
            "/api/v1/operation/orders/" + std::to_string(external_id) + "/close",
            drogon::Post, "POST")), 403, "HALL_FORBIDDEN");
        expect_ok(controller.handle(request(session, admin,
            "/api/v1/operation/halls/2/products", drogon::Get, "GET")), 200);
        expect_error(controller.handle(request(session, admin,
            "/api/v1/operation/orders/999/items", drogon::Post, "POST",
            R"({"productId":5,"quantity":1})")), 404, "ORDER_NOT_FOUND");

        // Versions includes ordersVersion for the hall (the split fake mirrors
        // the authoritative value produced by the order repository).
        rooms.halls_store[0].orders_version = orders.version(1);
        auto versions = controller.handle(request(session, admin,
            "/api/v1/operation/halls/1/versions", drogon::Get, "GET"));
        expect_ok(versions, 200);
        check((*versions->getJsonObject())["ordersVersion"].asInt64() == orders.version(1));
        std::cout << "orders http passed\n";
    } catch (const std::exception& error) {
        std::cerr << error.what() << '\n';
        return 1;
    }
}
