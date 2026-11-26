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

// Open and closed orders share one shape. `total` is derived, never stored.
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

std::string order_status_text(OrderStatus status);
std::optional<OrderStatus> parse_order_status(const std::string& text);
// waiting while any unit is pending (an empty order is waiting, not eating);
// eating when every unit is delivered and the order is still open.
OrderStatus derived_order_status(const std::vector<OrderItem>& items);
long long order_total(const Order& order);
Json::Value order_json(const Order& order);
Json::Value orders_snapshot_json(const OrdersSnapshot& snapshot);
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
}  // namespace operation
