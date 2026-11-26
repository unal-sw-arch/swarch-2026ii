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
    int delivered_quantity = 0;
    std::optional<std::string> specifications;
    std::optional<int> parent_order_item_id;
    std::vector<int> removed_ingredient_ids;
    std::string category_name;
    bool category_special = false;
};

enum class AccountKind { Products, Amount };
enum class AccountStatus { Open, Paid };

// One whole-unit assignment of an order line to a split account.
struct AccountItem {
    int order_item_id;
    int quantity;
};

// A split account. Product accounts derive their subtotal from `items`; amount
// accounts carry `amount` and have no assignments. The subtotal is derived,
// never stored, and never includes the tip (which belongs to the payment).
struct OrderAccount {
    int id;
    AccountKind kind = AccountKind::Products;
    std::optional<long long> amount;
    std::vector<AccountItem> items;
    AccountStatus status = AccountStatus::Open;
    std::optional<std::string> paid_at;
};

// One collected payment. `amount` is the part applied to the order total; it is
// always positive and the sum for an order can never exceed its total. `tip` is
// reported separately and never covers the total. `tendered` is the cash
// amount handed over and `change` the difference returned.
struct OrderPayment {
    int id;
    std::string method;
    long long amount;
    int created_by;
    std::string created_at;
    std::optional<int> account_id;
    long long tip = 0;
    std::optional<long long> tendered;
    std::optional<long long> change;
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
    std::vector<OrderAccount> accounts;
    std::vector<OrderPayment> payments;
    long long version = 1;
    std::optional<std::string> description;
};

struct CatalogIngredient {
    int id;
    std::string name;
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
    std::optional<std::string> description;
    std::string category_name;
    bool category_special = false;
    std::vector<CatalogIngredient> ingredients;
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
std::string account_kind_text(AccountKind kind);
std::optional<AccountKind> parse_account_kind(const std::string& text);
std::string account_status_text(AccountStatus status);
// Products: sum unitValue*quantity of its assignments. Amount: the imported
// amount. Never includes tip.
long long account_subtotal(const Order& order, const OrderAccount& account);
long long order_accounts_total(const Order& order);
// total - accountsTotal: the part of the order not yet assigned to an account.
long long order_unassigned(const Order& order);
// Sum of every payment tip; tips never reduce `remaining`.
long long order_total_tip(const Order& order);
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
    std::optional<std::string> specifications;
    std::vector<int> removed_ingredient_ids;
    std::optional<int> parent_item_id;
};
AddItemCommand parse_add_item(const Json::Value& body);
// One line of a batch add. `parent_index` points to an earlier element of the
// same array, so the parent is always inserted in the same transaction.
struct BatchItemCommand {
    int product_id;
    int quantity;
    std::optional<std::string> specifications;
    std::vector<int> removed_ingredient_ids;
    std::optional<int> parent_index;
};
// `description_present` distinguishes "leave the note unchanged" from an
// explicit null that clears it.
struct BatchAddCommand {
    bool description_present = false;
    std::optional<std::string> description;
    std::vector<BatchItemCommand> items;
};
BatchAddCommand parse_add_items_batch(const Json::Value& body);
// A PATCH needs at least one field. Presence flags distinguish "unchanged"
// from null (clear the value).
struct UpdateItemCommand {
    std::optional<int> quantity;
    bool specifications_present = false;
    std::optional<std::string> specifications;
    bool removed_ingredients_present = false;
    std::vector<int> removed_ingredient_ids;
    bool parent_present = false;
    std::optional<int> parent_item_id;
};
UpdateItemCommand parse_update_item(const Json::Value& body);
// Patch the order-level note. The body has exactly `description`, a trimmed
// string up to 1000 characters or null to clear it.
struct UpdateOrderCommand {
    std::optional<std::string> description;
};
UpdateOrderCommand parse_update_order(const Json::Value& body);
int parse_item_quantity(const Json::Value& body);
int parse_delivery_quantity(const Json::Value& body);
int parse_transfer_table(const Json::Value& body);
struct CloseCommand {
    std::optional<std::string> payment_method;
    long long tip = 0;
    std::optional<long long> tendered;
};
CloseCommand parse_close(const Json::Value& body, bool has_body);
struct PaymentCommand {
    std::string method;
    long long amount;
    long long tip = 0;
    std::optional<long long> tendered;
};
PaymentCommand parse_payment(const Json::Value& body);
struct CreateAccountCommand {
    AccountKind kind = AccountKind::Products;
    std::vector<AccountItem> items;
    std::optional<long long> amount;
};
CreateAccountCommand parse_create_account(const Json::Value& body);
struct AccountPaymentCommand {
    std::string method;
    long long tip = 0;
    std::optional<long long> tendered;
};
AccountPaymentCommand parse_account_payment(const Json::Value& body);
// Query `limit` for the recent history: integer 1..200. The caller applies the
// default of 50 when the parameter is absent.
int parse_history_limit(const std::string& raw);
// Optional RFC3339 UTC bound. Empty means absent; malformed or out-of-range
// values are 400 VALIDATION_ERROR without reaching PostgreSQL.
std::optional<std::string> parse_history_time(const std::string& raw);
// Optional payment method filter 1..40, compared literally (no normalization).
std::optional<std::string> parse_history_payment_method(const std::string& raw);
}  // namespace operation
