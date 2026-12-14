#include "domain.h"
#include <algorithm>
#include <charconv>
#include <initializer_list>
#include <regex>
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
std::string trim_ascii(std::string value) {
    auto space = [](unsigned char c) {
        return c == ' ' || c == '\t' || c == '\n' || c == '\r' || c == '\f' || c == '\v';
    };
    std::size_t begin = 0, end = value.size();
    while (begin < end && space(static_cast<unsigned char>(value[begin]))) ++begin;
    while (end > begin && space(static_cast<unsigned char>(value[end - 1]))) --end;
    return value.substr(begin, end - begin);
}
// Optional customer note (order description or line specifications): a
// trimmed string up to `maximum` or null. An all-blank string is null too.
std::optional<std::string> optional_note(const Json::Value& value, std::size_t maximum) {
    if (value.isNull()) return std::nullopt;
    if (!value.isString()) throw AuthError(400, "INVALID_JSON");
    auto text = trim_ascii(value.asString());
    if (text.find('\0') != std::string::npos || text.size() > maximum)
        throw AuthError(422, "VALIDATION_ERROR");
    if (text.empty()) return std::nullopt;
    return text;
}
std::vector<int> id_values(const Json::Value& value) {
    if (!value.isArray()) throw AuthError(400, "INVALID_JSON");
    std::vector<int> ids;
    for (const auto& item : value) {
        if ((item.type() != Json::intValue && item.type() != Json::uintValue) ||
            !item.isInt64())
            throw AuthError(400, "INVALID_JSON");
        auto id = item.asInt64();
        if (id < 1 || id > 2147483647) throw AuthError(422, "VALIDATION_ERROR");
        if (std::find(ids.begin(), ids.end(), static_cast<int>(id)) != ids.end())
            throw AuthError(422, "VALIDATION_ERROR");
        ids.push_back(static_cast<int>(id));
    }
    return ids;
}
std::optional<int> optional_parent(const Json::Value& body, const char* field) {
    if (!body.isMember(field) || body[field].isNull()) return std::nullopt;
    return positive_field(body, field);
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
    value["description"] = optional_text_json(order.description);
    value["items"] = Json::Value(Json::arrayValue);
    for (const auto& item : order.items) {
        Json::Value line;
        line["id"] = item.id;
        line["productId"] = item.product_id;
        line["name"] = item.product_name;
        line["unitValue"] = Json::Int64(item.unit_value);
        line["quantity"] = item.quantity;
        line["deliveredQuantity"] = item.delivered_quantity;
        line["specifications"] = optional_text_json(item.specifications);
        line["parentOrderItemId"] = optional_int_json(item.parent_order_item_id);
        line["removedIngredientIds"] = Json::Value(Json::arrayValue);
        for (int id : item.removed_ingredient_ids)
            line["removedIngredientIds"].append(id);
        line["categoryName"] = item.category_name;
        line["categorySpecial"] = item.category_special;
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
    value["description"] = optional_text_json(product.description);
    value["categoryName"] = product.category_name;
    value["categorySpecial"] = product.category_special;
    value["ingredients"] = Json::Value(Json::arrayValue);
    for (const auto& ingredient : product.ingredients) {
        Json::Value item;
        item["id"] = ingredient.id;
        item["name"] = ingredient.name;
        value["ingredients"].append(item);
    }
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
    require_fields(body, {"productId", "quantity"},
        {"specifications", "removedIngredientIds", "parentItemId"});
    AddItemCommand command;
    command.product_id = positive_field(body, "productId");
    command.quantity = bounded_quantity(body, "quantity");
    if (body.isMember("specifications"))
        command.specifications = optional_note(body["specifications"], 1000);
    if (body.isMember("removedIngredientIds") && !body["removedIngredientIds"].isNull())
        command.removed_ingredient_ids = id_values(body["removedIngredientIds"]);
    command.parent_item_id = optional_parent(body, "parentItemId");
    return command;
}
BatchAddCommand parse_add_items_batch(const Json::Value& body) {
    require_fields(body, {"items"}, {"description"});
    if (!body["items"].isArray() || body["items"].empty())
        throw AuthError(422, "VALIDATION_ERROR");
    BatchAddCommand command;
    if (body.isMember("description")) {
        command.description_present = true;
        command.description = optional_note(body["description"], 1000);
    }
    const auto& items = body["items"];
    for (Json::ArrayIndex index = 0; index < items.size(); ++index) {
        const auto& raw = items[index];
        require_fields(raw, {"productId", "quantity"},
            {"specifications", "removedIngredientIds", "parentIndex"});
        BatchItemCommand item;
        item.product_id = positive_field(raw, "productId");
        item.quantity = bounded_quantity(raw, "quantity");
        if (raw.isMember("specifications"))
            item.specifications = optional_note(raw["specifications"], 1000);
        if (raw.isMember("removedIngredientIds") && !raw["removedIngredientIds"].isNull())
            item.removed_ingredient_ids = id_values(raw["removedIngredientIds"]);
        if (raw.isMember("parentIndex") && !raw["parentIndex"].isNull()) {
            auto parent = integer_field(raw["parentIndex"]);
            if (parent < 0 || parent >= static_cast<long long>(index))
                throw AuthError(422, "VALIDATION_ERROR");
            item.parent_index = static_cast<int>(parent);
        }
        command.items.push_back(item);
    }
    return command;
}
UpdateOrderCommand parse_update_order(const Json::Value& body) {
    require_fields(body, {"description"}, {});
    UpdateOrderCommand command;
    command.description = optional_note(body["description"], 1000);
    return command;
}
UpdateItemCommand parse_update_item(const Json::Value& body) {
    require_fields(body, {}, {"quantity", "specifications",
        "removedIngredientIds", "parentItemId"});
    if (body.empty()) throw AuthError(400, "INVALID_JSON");
    UpdateItemCommand command;
    if (body.isMember("quantity"))
        command.quantity = bounded_quantity(body, "quantity");
    if (body.isMember("specifications")) {
        command.specifications_present = true;
        command.specifications = optional_note(body["specifications"], 1000);
    }
    if (body.isMember("removedIngredientIds")) {
        command.removed_ingredients_present = true;
        if (!body["removedIngredientIds"].isNull())
            command.removed_ingredient_ids = id_values(body["removedIngredientIds"]);
    }
    if (body.isMember("parentItemId")) {
        command.parent_present = true;
        command.parent_item_id = optional_parent(body, "parentItemId");
    }
    return command;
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
std::optional<std::string> parse_history_time(const std::string& raw) {
    if (raw.empty()) return std::nullopt;
    static const std::regex pattern(
        R"(^([0-9]{4})-([0-9]{2})-([0-9]{2})T([0-9]{2}):([0-9]{2}):([0-9]{2})(\.[0-9]+)?Z$)");
    std::smatch match;
    if (!std::regex_match(raw, match, pattern)) throw AuthError(400, "VALIDATION_ERROR");
    int year = std::stoi(match[1]), month = std::stoi(match[2]), day = std::stoi(match[3]);
    int hour = std::stoi(match[4]), minute = std::stoi(match[5]), second = std::stoi(match[6]);
    static const int days[] = {31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31};
    bool leap = (year % 4 == 0 && year % 100 != 0) || year % 400 == 0;
    int maximum_day = month == 2 && leap ? 29 : (month >= 1 && month <= 12 ? days[month - 1] : 0);
    if (month < 1 || month > 12 || day < 1 || day > maximum_day ||
        hour > 23 || minute > 59 || second > 59)
        throw AuthError(400, "VALIDATION_ERROR");
    // PostgreSQL normalises the literal; the service only validates shape and
    // calendar ranges so a malformed bound never becomes a database error.
    return raw;
}
std::optional<std::string> parse_history_payment_method(const std::string& raw) {
    if (raw.empty()) return std::nullopt;
    if (raw.find('\0') != std::string::npos || raw.size() > 40)
        throw AuthError(400, "VALIDATION_ERROR");
    return raw;
}
}  // namespace operation
