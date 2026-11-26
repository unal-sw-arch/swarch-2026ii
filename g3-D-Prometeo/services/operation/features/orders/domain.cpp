#include "domain.h"
#include <charconv>
#include <initializer_list>
namespace operation {
namespace {
void require_fields(const Json::Value& body, std::initializer_list<const char*> required,
                    std::initializer_list<const char*> optional = {}) {
    if (!body.isObject()) throw AuthError(400, "INVALID_JSON");
    for (auto it = body.begin(); it != body.end(); ++it) {
        bool known = false;
        for (const auto* field : required)
            if (it.name() == field) { known = true; break; }
        for (const auto* field : optional)
            if (it.name() == field) { known = true; break; }
        if (!known) throw AuthError(400, "INVALID_JSON");
    }
    for (const auto* field : required)
        if (!body.isMember(field)) throw AuthError(400, "INVALID_JSON");
}
void require_exact(const Json::Value& body, std::initializer_list<const char*> fields) {
    require_fields(body, fields);
    if (body.size() != fields.size()) throw AuthError(400, "INVALID_JSON");
}
long long integer_field(const Json::Value& value) {
    if ((value.type() != Json::intValue && value.type() != Json::uintValue) ||
        !value.isInt64())
        throw AuthError(400, "INVALID_JSON");
    return value.asInt64();
}
int positive_field(const Json::Value& body, const char* field) {
    auto number = integer_field(body[field]);
    if (number < 1 || number > 2147483647) throw AuthError(400, "INVALID_JSON");
    return static_cast<int>(number);
}
int bounded_quantity(const Json::Value& body, const char* field) {
    auto number = integer_field(body[field]);
    if (number < 1 || number > 99) throw AuthError(400, "INVALID_JSON");
    return static_cast<int>(number);
}
long long positive_amount(const Json::Value& value) {
    auto number = integer_field(value);
    if (number < 1) throw AuthError(400, "INVALID_JSON");
    return number;
}
long long non_negative_amount(const Json::Value& value) {
    auto number = integer_field(value);
    if (number < 0) throw AuthError(400, "INVALID_JSON");
    return number;
}
std::optional<long long> optional_non_negative(const Json::Value& body, const char* field) {
    if (!body.isMember(field) || body[field].isNull()) return std::nullopt;
    return non_negative_amount(body[field]);
}
std::optional<long long> optional_positive(const Json::Value& body, const char* field) {
    if (!body.isMember(field) || body[field].isNull()) return std::nullopt;
    return positive_amount(body[field]);
}
std::string text_value(const Json::Value& value, std::size_t maximum) {
    if (!value.isString()) throw AuthError(400, "INVALID_JSON");
    auto text = value.asString();
    if (text.empty() || text.find('\0') != std::string::npos || text.size() > maximum)
        throw AuthError(400, "VALIDATION_ERROR");
    return text;
}
Json::Value optional_int_json(const std::optional<int>& value) {
    return value ? Json::Value(*value) : Json::Value(Json::nullValue);
}
Json::Value optional_text_json(const std::optional<std::string>& value) {
    return value ? Json::Value(*value) : Json::Value(Json::nullValue);
}
Json::Value optional_long_json(const std::optional<long long>& value) {
    return value ? Json::Value(Json::Int64(*value)) : Json::Value(Json::nullValue);
}
Json::Value payment_json(const OrderPayment& payment) {
    Json::Value value;
    value["id"] = payment.id;
    value["method"] = payment.method;
    value["amount"] = Json::Int64(payment.amount);
    value["createdBy"] = payment.created_by;
    value["createdAt"] = payment.created_at;
    value["accountId"] = payment.account_id
        ? Json::Value(*payment.account_id) : Json::Value(Json::nullValue);
    value["tip"] = Json::Int64(payment.tip);
    value["tendered"] = optional_long_json(payment.tendered);
    value["change"] = optional_long_json(payment.change);
    return value;
}
Json::Value account_json(const Order& order, const OrderAccount& account) {
    Json::Value value;
    value["id"] = account.id;
    value["kind"] = account_kind_text(account.kind);
    if (account.kind == AccountKind::Amount) {
        value["amount"] = Json::Int64(account.amount.value_or(0));
    } else {
        value["items"] = Json::Value(Json::arrayValue);
        for (const auto& item : account.items) {
            Json::Value line;
            line["itemId"] = item.order_item_id;
            line["quantity"] = item.quantity;
            value["items"].append(line);
        }
    }
    value["subtotal"] = Json::Int64(account_subtotal(order, account));
    value["status"] = account_status_text(account.status);
    value["paidAt"] = optional_text_json(account.paid_at);
    return value;
}
}  // namespace
std::string order_status_text(OrderStatus status) {
    switch (status) {
        case OrderStatus::Waiting: return "waiting";
        case OrderStatus::Eating: return "eating";
        case OrderStatus::Closed: return "closed";
    }
    return "waiting";
}
std::optional<OrderStatus> parse_order_status(const std::string& text) {
    if (text == "waiting") return OrderStatus::Waiting;
    if (text == "eating") return OrderStatus::Eating;
    if (text == "closed") return OrderStatus::Closed;
    return std::nullopt;
}
std::string account_kind_text(AccountKind kind) {
    return kind == AccountKind::Products ? "products" : "amount";
}
std::optional<AccountKind> parse_account_kind(const std::string& text) {
    if (text == "products") return AccountKind::Products;
    if (text == "amount") return AccountKind::Amount;
    return std::nullopt;
}
std::string account_status_text(AccountStatus status) {
    return status == AccountStatus::Open ? "open" : "paid";
}
long long account_subtotal(const Order& order, const OrderAccount& account) {
    if (account.kind == AccountKind::Amount) return account.amount.value_or(0);
    long long subtotal = 0;
    for (const auto& assignment : account.items) {
        for (const auto& item : order.items)
            if (item.id == assignment.order_item_id) {
                subtotal += item.unit_value * assignment.quantity;
                break;
            }
    }
    return subtotal;
}
long long order_accounts_total(const Order& order) {
    long long total = 0;
    for (const auto& account : order.accounts) total += account_subtotal(order, account);
    return total;
}
long long order_unassigned(const Order& order) {
    return order_total(order) - order_accounts_total(order);
}
long long order_total_tip(const Order& order) {
    long long tip = 0;
    for (const auto& payment : order.payments) tip += payment.tip;
    return tip;
}
std::optional<OrderStatus> parse_history_status(const std::string& text) {
    if (text.empty() || text == "closed") return OrderStatus::Closed;
    if (text == "all") return std::nullopt;
    auto status = parse_order_status(text);
    if (!status) throw AuthError(400, "VALIDATION_ERROR");
    return status;
}
OrderStatus derived_order_status(const std::vector<OrderItem>& items) {
    if (items.empty()) return OrderStatus::Waiting;
    for (const auto& item : items)
        if (item.delivered_quantity < item.quantity) return OrderStatus::Waiting;
    return OrderStatus::Eating;
}
long long order_total(const Order& order) {
    long long total = 0;
    for (const auto& item : order.items) total += item.unit_value * item.quantity;
    return total;
}
long long order_total_paid(const Order& order) {
    long long paid = 0;
    for (const auto& payment : order.payments) paid += payment.amount;
    return paid;
}
long long order_remaining(const Order& order) {
    return order_total(order) - order_total_paid(order);
}
Json::Value order_json(const Order& order) {
    Json::Value value;
    value["id"] = order.id;
    value["hallId"] = order.hall_id;
    value["tableId"] = optional_int_json(order.table_id);
    value["external"] = order.external;
    value["customerName"] = optional_text_json(order.customer_name);
    value["status"] = order_status_text(order.status);
    value["openedBy"] = order.opened_by;
    value["openedAt"] = order.opened_at;
    value["closedAt"] = optional_text_json(order.closed_at);
    value["closedBy"] = optional_int_json(order.closed_by);
    value["paymentMethod"] = optional_text_json(order.payment_method);
    value["items"] = Json::Value(Json::arrayValue);
    for (const auto& item : order.items) {
        Json::Value line;
        line["id"] = item.id;
        line["productId"] = item.product_id;
        line["name"] = item.product_name;
        line["unitValue"] = Json::Int64(item.unit_value);
        line["quantity"] = item.quantity;
        line["deliveredQuantity"] = item.delivered_quantity;
        value["items"].append(line);
    }
    value["total"] = Json::Int64(order_total(order));
    value["accounts"] = Json::Value(Json::arrayValue);
    for (const auto& account : order.accounts)
        value["accounts"].append(account_json(order, account));
    value["accountsTotal"] = Json::Int64(order_accounts_total(order));
    value["unassigned"] = Json::Int64(order_unassigned(order));
    value["payments"] = Json::Value(Json::arrayValue);
    for (const auto& payment : order.payments)
        value["payments"].append(payment_json(payment));
    value["totalPaid"] = Json::Int64(order_total_paid(order));
    value["remaining"] = Json::Int64(order_remaining(order));
    value["totalTip"] = Json::Int64(order_total_tip(order));
    return value;
}
Json::Value orders_snapshot_json(const OrdersSnapshot& snapshot) {
    Json::Value body;
    body["hallId"] = snapshot.hall.id;
    body["ordersVersion"] = Json::Int64(snapshot.orders_version);
    body["orders"] = Json::Value(Json::arrayValue);
    for (const auto& order : snapshot.orders) body["orders"].append(order_json(order));
    return body;
}
Json::Value order_history_json(const OrderHistory& history) {
    Json::Value body;
    body["hallId"] = history.hall.id;
    body["orders"] = Json::Value(Json::arrayValue);
    for (const auto& order : history.orders) body["orders"].append(order_json(order));
    return body;
}
Json::Value order_history_summary_json(const OrderHistorySummary& summary) {
    Json::Value body;
    body["hallId"] = summary.hall_id;
    body["waiting"] = summary.waiting;
    body["eating"] = summary.eating;
    body["closed"] = summary.closed;
    return body;
}
Json::Value product_json(const CatalogProduct& product) {
    Json::Value value;
    value["id"] = product.id;
    value["name"] = product.name;
    value["value"] = Json::Int64(product.value);
    value["active"] = product.active;
    value["menuId"] = product.menu_id;
    value["categoryId"] = product.category_id;
    return value;
}
Json::Value products_json(const HallProducts& products) {
    Json::Value body;
    body["hallId"] = products.hall.id;
    body["products"] = Json::Value(Json::arrayValue);
    for (const auto& product : products.products)
        body["products"].append(product_json(product));
    return body;
}
std::optional<std::string> parse_create_external(const Json::Value& body) {
    require_fields(body, {"external"}, {"customerName"});
    if (!body["external"].isBool()) throw AuthError(400, "INVALID_JSON");
    if (!body["external"].asBool()) throw AuthError(400, "VALIDATION_ERROR");
    if (!body.isMember("customerName") || body["customerName"].isNull())
        return std::nullopt;
    return text_value(body["customerName"], 80);
}
AddItemCommand parse_add_item(const Json::Value& body) {
    require_exact(body, {"productId", "quantity"});
    return {positive_field(body, "productId"), bounded_quantity(body, "quantity")};
}
int parse_item_quantity(const Json::Value& body) {
    require_exact(body, {"quantity"});
    return bounded_quantity(body, "quantity");
}
int parse_delivery_quantity(const Json::Value& body) {
    require_exact(body, {"quantity"});
    return bounded_quantity(body, "quantity");
}
int parse_transfer_table(const Json::Value& body) {
    require_exact(body, {"tableId"});
    return positive_field(body, "tableId");
}
CloseCommand parse_close(const Json::Value& body, bool has_body) {
    if (!has_body) return {};
    require_fields(body, {}, {"paymentMethod", "tip", "tendered"});
    CloseCommand command;
    if (body.isMember("paymentMethod") && !body["paymentMethod"].isNull())
        command.payment_method = text_value(body["paymentMethod"], 40);
    command.tip = optional_non_negative(body, "tip").value_or(0);
    command.tendered = optional_positive(body, "tendered");
    return command;
}
PaymentCommand parse_payment(const Json::Value& body) {
    require_fields(body, {"method", "amount"}, {"tip", "tendered"});
    return {text_value(body["method"], 40), positive_amount(body["amount"]),
        optional_non_negative(body, "tip").value_or(0),
        optional_positive(body, "tendered")};
}
CreateAccountCommand parse_create_account(const Json::Value& body) {
    if (!body.isObject() || !body.isMember("kind")) throw AuthError(400, "INVALID_JSON");
    if (!body["kind"].isString()) throw AuthError(400, "INVALID_JSON");
    auto kind = parse_account_kind(body["kind"].asString());
    if (!kind) throw AuthError(400, "VALIDATION_ERROR");
    CreateAccountCommand command;
    command.kind = *kind;
    if (command.kind == AccountKind::Amount) {
        require_fields(body, {"kind", "amount"}, {});
        command.amount = positive_amount(body["amount"]);
    } else {
        require_fields(body, {"kind", "items"}, {});
        if (!body["items"].isArray() || body["items"].empty())
            throw AuthError(400, "VALIDATION_ERROR");
        for (const auto& raw : body["items"]) {
            require_exact(raw, {"itemId", "quantity"});
            AccountItem item{positive_field(raw, "itemId"),
                bounded_quantity(raw, "quantity")};
            for (const auto& existing : command.items)
                if (existing.order_item_id == item.order_item_id)
                    throw AuthError(400, "VALIDATION_ERROR");
            command.items.push_back(item);
        }
    }
    return command;
}
AccountPaymentCommand parse_account_payment(const Json::Value& body) {
    require_fields(body, {"method"}, {"tip", "tendered"});
    return {text_value(body["method"], 40),
        optional_non_negative(body, "tip").value_or(0),
        optional_positive(body, "tendered")};
}
int parse_history_limit(const std::string& raw) {
    int limit = 0;
    auto [end, error] = std::from_chars(raw.data(), raw.data() + raw.size(), limit);
    if (raw.empty() || error != std::errc{} || end != raw.data() + raw.size() ||
        limit < 1 || limit > 200)
        throw AuthError(400, "VALIDATION_ERROR");
    return limit;
}
}  // namespace operation
