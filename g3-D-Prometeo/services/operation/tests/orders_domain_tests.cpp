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
        order.accounts = {{1, AccountKind::Products, std::nullopt,
                              {{11, 2}}, AccountStatus::Open, std::nullopt},
                          {2, AccountKind::Amount, 2000, {}, AccountStatus::Paid,
                              "2026-11-26T12:00:00Z"}};
        order.payments = {{1, "cash", 3000, 9, "2026-11-26T12:30:00Z",
                              std::nullopt, 500, 4000, 500}};
        check(order_total(order) == 9000);
        check(account_subtotal(order, order.accounts[0]) == 7000);
        check(account_subtotal(order, order.accounts[1]) == 2000);
        check(order_accounts_total(order) == 9000 && order_unassigned(order) == 0);
        check(order_total_tip(order) == 500);
        check(order_total_paid(order) == 3000 && order_remaining(order) == 6000);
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
        check(json["totalPaid"].asInt64() == 3000 && json["remaining"].asInt64() == 6000);
        check(json["payments"].size() == 1 && json["payments"][0]["id"].asInt() == 1 &&
            json["payments"][0]["method"] == "cash" &&
            json["payments"][0]["amount"].asInt64() == 3000 &&
            json["payments"][0]["createdBy"].asInt() == 9 &&
            json["payments"][0]["createdAt"] == "2026-11-26T12:30:00Z");
        check(json["payments"][0]["accountId"].isNull() &&
            json["payments"][0]["tip"].asInt64() == 500 &&
            json["payments"][0]["tendered"].asInt64() == 4000 &&
            json["payments"][0]["change"].asInt64() == 500);
        check(json["accounts"].size() == 2 &&
            json["accounts"][0]["id"].asInt() == 1 &&
            json["accounts"][0]["kind"] == "products" &&
            json["accounts"][0]["items"].size() == 1 &&
            json["accounts"][0]["items"][0]["itemId"].asInt() == 11 &&
            json["accounts"][0]["items"][0]["quantity"].asInt() == 2 &&
            json["accounts"][0]["subtotal"].asInt64() == 7000 &&
            json["accounts"][0]["status"] == "open" &&
            json["accounts"][0]["paidAt"].isNull());
        check(json["accounts"][1]["kind"] == "amount" &&
            json["accounts"][1]["amount"].asInt64() == 2000 &&
            json["accounts"][1]["subtotal"].asInt64() == 2000 &&
            json["accounts"][1]["status"] == "paid" &&
            json["accounts"][1]["paidAt"] == "2026-11-26T12:00:00Z");
        check(json["accountsTotal"].asInt64() == 9000 &&
            json["unassigned"].asInt64() == 0 &&
            json["totalTip"].asInt64() == 500);
        Order without_accounts = order;
        without_accounts.accounts.clear();
        without_accounts.payments.clear();
        check(order_json(without_accounts)["accounts"].empty() &&
            order_json(without_accounts)["accountsTotal"].asInt64() == 0 &&
            order_json(without_accounts)["unassigned"].asInt64() == 9000);

        order.status = OrderStatus::Closed;
        order.closed_at = "2026-11-26T13:00:00Z";
        order.closed_by = 9;
        order.payment_method = "cash";
        order.payments.push_back({2, "cash", 6000, 9, "2026-11-26T13:00:00Z"});
        auto closed = order_json(order);
        check(closed["status"] == "closed" && closed["closedBy"].asInt() == 9 &&
            closed["paymentMethod"] == "cash");
        check(closed["totalPaid"].asInt64() == 9000 && closed["remaining"].asInt64() == 0 &&
            closed["payments"].size() == 2);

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

        auto payment = parse_payment(strict_json(R"({"method":"cash","amount":3500})"));
        check(payment.method == "cash" && payment.amount == 3500 &&
            payment.tip == 0 && !payment.tendered);
        auto tipped = parse_payment(strict_json(
            R"({"method":"cash","amount":3500,"tip":500,"tendered":5000})"));
        check(tipped.tip == 500 && tipped.tendered == 5000);
        rejects([] { parse_payment(strict_json(
            R"({"method":"cash","amount":3500,"tip":-1})")); }, 400, "INVALID_JSON");
        rejects([] { parse_payment(strict_json(
            R"({"method":"cash","amount":3500,"tendered":0})")); }, 400, "INVALID_JSON");
        for (const auto& body : {R"({})", R"({"method":"cash"})",
                 R"({"amount":3500})", R"({"method":"cash","amount":0})",
                 R"({"method":"cash","amount":-1})",
                 R"({"method":"cash","amount":1.5})",
                 R"({"method":"cash","amount":"3500"})",
                 R"({"method":1,"amount":3500})",
                 R"({"method":"cash","amount":3500,"extra":1})"}) {
            rejects([&] { parse_payment(strict_json(body)); }, 400, "INVALID_JSON");
        }
        rejects([] { parse_payment(strict_json(R"({"method":"","amount":1})")); },
            400, "VALIDATION_ERROR");
        rejects([] { parse_payment(strict_json(
            R"({"method":"01234567890123456789012345678901234567890","amount":1})")); },
            400, "VALIDATION_ERROR");
        auto close_tip = parse_close(strict_json(
            R"({"paymentMethod":"cash","tip":250,"tendered":4000})"), true);
        check(close_tip.payment_method == "cash" && close_tip.tip == 250 &&
            close_tip.tendered == 4000);

        auto product_account = parse_create_account(strict_json(
            R"({"kind":"products","items":[{"itemId":11,"quantity":2}]})"));
        check(product_account.kind == AccountKind::Products &&
            product_account.items.size() == 1 &&
            product_account.items[0].order_item_id == 11 &&
            product_account.items[0].quantity == 2 &&
            !product_account.amount);
        auto amount_account = parse_create_account(strict_json(
            R"({"kind":"amount","amount":3000})"));
        check(amount_account.kind == AccountKind::Amount &&
            amount_account.amount == 3000 && amount_account.items.empty());
        rejects([] { parse_create_account(strict_json(R"({})")); },
            400, "INVALID_JSON");
        rejects([] { parse_create_account(strict_json(
            R"({"kind":"other","amount":1})")); }, 400, "VALIDATION_ERROR");
        rejects([] { parse_create_account(strict_json(
            R"({"kind":"amount","amount":0})")); }, 400, "INVALID_JSON");
        rejects([] { parse_create_account(strict_json(
            R"({"kind":"amount","amount":100,"items":[]})")); }, 400, "INVALID_JSON");
        rejects([] { parse_create_account(strict_json(
            R"({"kind":"products","items":[]})")); }, 400, "VALIDATION_ERROR");
        rejects([] { parse_create_account(strict_json(
            R"({"kind":"products","items":[{"itemId":11,"quantity":1},{"itemId":11,"quantity":1}]})")); },
            400, "VALIDATION_ERROR");
        rejects([] { parse_create_account(strict_json(
            R"({"kind":"products","items":[{"itemId":11,"quantity":0}]})")); },
            400, "INVALID_JSON");
        rejects([] { parse_create_account(strict_json(
            R"({"kind":"products","items":[{"itemId":11,"quantity":1}],"tip":-1})")); },
            400, "INVALID_JSON");
        // The tip belongs to the account payment body, not to the split body.
        rejects([] { parse_create_account(strict_json(
            R"({"kind":"amount","amount":100,"tip":1})")); },
            400, "INVALID_JSON");
        auto account_payment = parse_account_payment(strict_json(
            R"({"method":"cash","tip":500,"tendered":8000})"));
        check(account_payment.method == "cash" && account_payment.tip == 500 &&
            account_payment.tendered == 8000);
        rejects([] { parse_account_payment(strict_json(R"({})")); },
            400, "INVALID_JSON");
        rejects([] { parse_account_payment(strict_json(
            R"({"method":"cash","extra":1})")); }, 400, "INVALID_JSON");

        check(parse_history_limit("1") == 1 && parse_history_limit("50") == 50 &&
            parse_history_limit("200") == 200);
        for (const auto* raw : {"", "0", "201", "abc", "1.0", "-1", "1x", "999"}) {
            rejects([&] { parse_history_limit(raw); }, 400, "VALIDATION_ERROR");
        }
        std::cout << "orders domain passed\n";
    } catch (const std::exception& error) {
        std::cerr << error.what() << '\n';
        return 1;
    }
}
