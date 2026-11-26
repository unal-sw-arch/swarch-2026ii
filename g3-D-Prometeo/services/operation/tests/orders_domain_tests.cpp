#include "features/orders/domain.h"
#include "features/auth/crypto.h"
#include <iostream>
using namespace operation;
namespace {
void check_at(bool condition, int line) {
    if (!condition) throw std::runtime_error("assertion failed at line " +
        std::to_string(line));
}
#define check(condition) check_at(condition, __LINE__)
template<class F> void rejects(F action, int status, const std::string& code) {
    try { action(); } catch (const AuthError& error) {
        check(error.status == status && error.what() == code); return;
    }
    throw std::runtime_error("accepted invalid input");
}
}  // namespace
int main() {
    try {
        Order order;
        order.id = 7;
        order.hall_id = 1;
        order.table_id = 3;
        order.opened_by = 9;
        order.opened_at = "2026-11-26T12:00:00Z";
        order.items = {{11, 5, "Café", 3500, 2, 1},
                       {12, 6, "Té", 2000, 1, 1}};
        check(order_total(order) == 9000);
        check(derived_order_status(order.items) == OrderStatus::Waiting);
        order.items[0].delivered_quantity = 2;
        check(derived_order_status(order.items) == OrderStatus::Eating);
        check(derived_order_status({}) == OrderStatus::Waiting);
        auto json = order_json(order);
        check(json["id"].asInt() == 7 && json["hallId"].asInt() == 1);
        check(json["tableId"].asInt() == 3 && !json["external"].asBool());
        check(json["status"] == "waiting" && json["total"].asInt64() == 9000);
        check(json["items"].size() == 2 && json["items"][0]["productId"].asInt() == 5);
        check(json["items"][0]["name"] == "Café" &&
            json["items"][0]["unitValue"].asInt64() == 3500 &&
            json["items"][0]["deliveredQuantity"].asInt() == 2);
        check(json["customerName"].isNull() && json["closedAt"].isNull());

        order.status = OrderStatus::Closed;
        order.closed_at = "2026-11-26T13:00:00Z";
        order.closed_by = 9;
        order.payment_method = "cash";
        auto closed = order_json(order);
        check(closed["status"] == "closed" && closed["closedBy"].asInt() == 9 &&
            closed["paymentMethod"] == "cash");

        OrdersSnapshot snapshot;
        snapshot.hall = {1, "Comedor", false, true, 4};
        snapshot.orders_version = 12;
        snapshot.orders = {order};
        auto body = orders_snapshot_json(snapshot);
        check(body["hallId"].asInt() == 1 && body["ordersVersion"].asInt64() == 12);
        check(body["orders"].size() == 1 && body["orders"][0]["closedAt"].isString());

        // Strict commands.
        check(!parse_create_external(strict_json(R"({"external":true})")));
        check(parse_create_external(strict_json(
            R"({"external":true,"customerName":"Mostrador"})")) == "Mostrador");
        rejects([] { parse_create_external(strict_json(R"({"external":false})")); },
            400, "VALIDATION_ERROR");
        rejects([] { parse_create_external(strict_json(R"({})")); }, 400, "INVALID_JSON");
        rejects([] { parse_create_external(strict_json(
            R"({"external":true,"customerName":""})")); }, 400, "VALIDATION_ERROR");
        auto item = parse_add_item(strict_json(R"({"productId":5,"quantity":2})"));
        check(item.product_id == 5 && item.quantity == 2);
        for (const auto& body : {R"({})", R"({"productId":5,"quantity":0})",
                 R"({"productId":5,"quantity":100})", R"({"productId":0,"quantity":1})",
                 R"({"productId":5,"quantity":1.5})", R"({"productId":"5","quantity":1})",
                 R"({"productId":5,"quantity":1,"extra":1})"}) {
            rejects([&] { parse_add_item(strict_json(body)); }, 400, "INVALID_JSON");
        }
        check(parse_item_quantity(strict_json(R"({"quantity":3})")) == 3);
        check(parse_delivery_quantity(strict_json(R"({"quantity":1})")) == 1);
        check(parse_transfer_table(strict_json(R"({"tableId":4})")) == 4);
        rejects([] { parse_transfer_table(strict_json(R"({"tableId":0})")); },
            400, "INVALID_JSON");
        auto no_body = parse_close(Json::Value(Json::nullValue), false);
        check(!no_body.payment_method);
        check(!parse_close(strict_json(R"({})"), true).payment_method);
        check(parse_close(strict_json(R"({"paymentMethod":"cash"})"), true)
            .payment_method == "cash");
        rejects([] { parse_close(strict_json(
            R"({"paymentMethod":""})"), true); }, 400, "VALIDATION_ERROR");
        rejects([] { parse_close(strict_json(
            R"({"paymentMethod":"x","extra":1})"), true); }, 400, "INVALID_JSON");
        std::cout << "orders domain passed\n";
    } catch (const std::exception& error) {
        std::cerr << error.what() << '\n';
        return 1;
    }
}
