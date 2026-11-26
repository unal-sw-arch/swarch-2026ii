#pragma once
#include "../auth/domain.h"
#include "../halls/domain.h"
#include <json/json.h>
#include <optional>
#include <string>
#include <vector>
namespace operation {
enum class OrderStatus { Waiting, Eating, Closed };

struct OrderItem {
    int id;
    int product_id;
    std::string product_name;
    long long unit_value;
    int quantity;
    int delivered_quantity;
};

// One collected payment. `amount` is always positive; the sum for an order can
// never exceed its total.
struct OrderPayment {
    int id;
    std::string method;
    long long amount;
    int created_by;
    std::string created_at;
};

// Open and closed orders share one shape. `total`, `totalPaid` and `remaining`
// are derived, never stored.
struct Order {
    int id;
    int hall_id;
    std::optional<int> table_id;
    bool external = false;
    std::optional<std::string> customer_name;
    OrderStatus status = OrderStatus::Waiting;
    int opened_by;
    std::string opened_at;
    std::optional<std::string> closed_at;
    std::optional<int> closed_by;
    std::optional<std::string> payment_method;
    std::vector<OrderItem> items;
    std::vector<OrderPayment> payments;
    long long version = 1;
};

// Catalog projection row. `hall_ids` are the effective halls published by
// catalog; operation never recomputes them from menu/product halls.
struct CatalogProduct {
    int id;
    std::string name;
    long long value;
    bool active;
    int menu_id;
    int category_id;
    std::vector<int> hall_ids;
    std::string updated_at;
};

struct OrdersSnapshot {
    Hall hall;
    long long orders_version = 1;
    std::vector<Order> orders;
};

struct HallProducts {
    Hall hall;
    std::vector<CatalogProduct> products;
};

struct OrderWithHall {
    Hall hall;
    Order order;
};

// Closed orders of one hall, newest first by closed_at then id. Carries the
// hall summary so the transport applies the same authorization as snapshots.
struct OrderHistory {
    Hall hall;
    std::vector<Order> orders;
};

// Counts of every order of one hall by status. The summary is administrative
// only and is read independently from the history rows.
struct OrderHistorySummary {
    int hall_id;
    int waiting;
    int eating;
    int closed;
};

std::string order_status_text(OrderStatus status);
std::optional<OrderStatus> parse_order_status(const std::string& text);
// History query `status`: empty/closed means closed orders; all means every
// status; waiting/eating select open orders. Anything else is a validation
// error. Nullopt represents the `all` filter.
std::optional<OrderStatus> parse_history_status(const std::string& text);
// waiting while any unit is pending (an empty order is waiting, not eating);
// eating when every unit is delivered and the order is still open.
OrderStatus derived_order_status(const std::vector<OrderItem>& items);
long long order_total(const Order& order);
long long order_total_paid(const Order& order);
// total - totalPaid. The service never stores a payment that overpays, so this
// is never negative for persisted orders.
long long order_remaining(const Order& order);
Json::Value order_json(const Order& order);
Json::Value orders_snapshot_json(const OrdersSnapshot& snapshot);
Json::Value order_history_json(const OrderHistory& history);
Json::Value order_history_summary_json(const OrderHistorySummary& summary);
Json::Value product_json(const CatalogProduct& product);
Json::Value products_json(const HallProducts& products);

// Strict command bodies. Type/shape errors are INVALID_JSON; semantic errors
// are VALIDATION_ERROR.
std::optional<std::string> parse_create_external(const Json::Value& body);
struct AddItemCommand {
    int product_id;
    int quantity;
};
AddItemCommand parse_add_item(const Json::Value& body);
int parse_item_quantity(const Json::Value& body);
int parse_delivery_quantity(const Json::Value& body);
int parse_transfer_table(const Json::Value& body);
struct CloseCommand {
    std::optional<std::string> payment_method;
};
CloseCommand parse_close(const Json::Value& body, bool has_body);
struct PaymentCommand {
    std::string method;
    long long amount;
};
PaymentCommand parse_payment(const Json::Value& body);
// Query `limit` for the recent history: integer 1..200. The caller applies the
// default of 50 when the parameter is absent.
int parse_history_limit(const std::string& raw);
}  // namespace operation
