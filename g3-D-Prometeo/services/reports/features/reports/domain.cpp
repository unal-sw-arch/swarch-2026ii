#include "domain.h"
#include "../auth/crypto.h"
#include <algorithm>
#include <array>
#include <charconv>
#include <ctime>
#include <limits>
#include <map>
namespace reports {
namespace {
bool integer(const Json::Value& value, long long& parsed) {
    if (value.type() != Json::intValue && value.type() != Json::uintValue)
        return false;
    if (!value.isInt64()) return false;
    parsed = value.asInt64();
    return true;
}
bool positive_int(const Json::Value& value, int& parsed) {
    long long number = 0;
    if (!integer(value, number) || number < 1 ||
        number > std::numeric_limits<int>::max())
        return false;
    parsed = static_cast<int>(number);
    return true;
}
bool non_negative(const Json::Value& value, long long& parsed) {
    return integer(value, parsed) && parsed >= 0;
}
bool text(const Json::Value& value, std::size_t maximum, std::string& parsed) {
    if (!value.isString()) return false;
    parsed = value.asString();
    return !parsed.empty() && parsed.size() <= maximum &&
           parsed.find('\0') == std::string::npos;
}
bool leap_year(int year) {
    return (year % 4 == 0 && year % 100 != 0) || year % 400 == 0;
}
int days_in_month(int year, int month) {
    static constexpr std::array<int, 12> days{
        31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31};
    if (month == 2 && leap_year(year)) return 29;
    return days[month - 1];
}
bool read_digits(const std::string& value, std::size_t offset, std::size_t count,
                 int& parsed) {
    parsed = 0;
    for (std::size_t index = 0; index < count; ++index) {
        auto character = value[offset + index];
        if (character < '0' || character > '9') return false;
        parsed = parsed * 10 + (character - '0');
    }
    return true;
}
bool parse_date_parts(const std::string& value, int& year, int& month, int& day) {
    if (value.size() != 10 || value[4] != '-' || value[7] != '-') return false;
    if (!read_digits(value, 0, 4, year) || !read_digits(value, 5, 2, month) ||
        !read_digits(value, 8, 2, day))
        return false;
    return year >= 1 && year <= 9999 && month >= 1 && month <= 12 &&
           day >= 1 && day <= days_in_month(year, month);
}
}  // namespace

bool valid_date(const std::string& value) {
    int year = 0, month = 0, day = 0;
    return parse_date_parts(value, year, month, day);
}

bool valid_rfc3339_utc(const std::string& value) {
    if (value.size() != 20 || value[10] != 'T' || value[19] != 'Z') return false;
    int year = 0, month = 0, day = 0, hour = 0, minute = 0, second = 0;
    if (!valid_date(value.substr(0, 10))) return false;
    if (!parse_date_parts(value.substr(0, 10), year, month, day)) return false;
    if (value[13] != ':' || value[16] != ':') return false;
    if (!read_digits(value, 11, 2, hour) || !read_digits(value, 14, 2, minute) ||
        !read_digits(value, 17, 2, second))
        return false;
    return hour <= 23 && minute <= 59 && second <= 59;
}

std::string utc_date(Timestamp timestamp) {
    std::time_t seconds = static_cast<std::time_t>(timestamp);
    std::tm utc{};
    if (gmtime_r(&seconds, &utc) == nullptr)
        throw std::invalid_argument("invalid timestamp");
    std::array<char, 11> buffer{};
    if (std::strftime(buffer.data(), buffer.size(), "%Y-%m-%d", &utc) == 0)
        throw std::invalid_argument("invalid timestamp");
    return buffer.data();
}

std::string utc_timestamp(Timestamp timestamp) {
    std::time_t seconds = static_cast<std::time_t>(timestamp);
    std::tm utc{};
    if (gmtime_r(&seconds, &utc) == nullptr)
        throw std::invalid_argument("invalid timestamp");
    std::array<char, 21> buffer{};
    if (std::strftime(buffer.data(), buffer.size(), "%Y-%m-%dT%H:%M:%SZ", &utc) == 0)
        throw std::invalid_argument("invalid timestamp");
    return buffer.data();
}

std::optional<Sale> parse_closed_order(const Json::Value& order) {
    if (!order.isObject()) return std::nullopt;
    Sale sale;
    if (!positive_int(order["id"], sale.id)) return std::nullopt;
    if (!positive_int(order["hallId"], sale.hall_id)) return std::nullopt;
    if (!order["status"].isString() || order["status"].asString() != "closed")
        return std::nullopt;
    if (!text(order["closedAt"], 20, sale.closed_at) ||
        !valid_rfc3339_utc(sale.closed_at))
        return std::nullopt;
    sale.date = sale.closed_at.substr(0, 10);
    if (!non_negative(order["total"], sale.total)) return std::nullopt;
    if (!non_negative(order["totalPaid"], sale.total_paid)) return std::nullopt;
    long long remaining = 0;
    if (!integer(order["remaining"], remaining) || remaining != 0)
        return std::nullopt;
    if (sale.total_paid != sale.total) return std::nullopt;
    if (!order["items"].isArray() || !order["payments"].isArray())
        return std::nullopt;

    long long item_total = 0;
    for (const auto& item : order["items"]) {
        if (!item.isObject()) return std::nullopt;
        ReportItem parsed;
        int item_id = 0;
        if (!positive_int(item["id"], item_id)) return std::nullopt;
        if (!positive_int(item["productId"], parsed.product_id)) return std::nullopt;
        if (!text(item["name"], 200, parsed.name)) return std::nullopt;
        if (!non_negative(item["unitValue"], parsed.unit_value)) return std::nullopt;
        if (!positive_int(item["quantity"], parsed.quantity) ||
            parsed.quantity > 99)
            return std::nullopt;
        if (parsed.unit_value != 0 &&
            parsed.quantity >
                (std::numeric_limits<long long>::max() - item_total) / parsed.unit_value)
            return std::nullopt;
        item_total += parsed.unit_value * parsed.quantity;
        sale.items.push_back(std::move(parsed));
    }
    if (item_total != sale.total) return std::nullopt;

    long long payment_total = 0;
    for (const auto& payment : order["payments"]) {
        if (!payment.isObject()) return std::nullopt;
        ReportPayment parsed;
        int payment_id = 0, created_by = 0;
        if (!positive_int(payment["id"], payment_id)) return std::nullopt;
        if (!positive_int(payment["createdBy"], created_by)) return std::nullopt;
        if (!payment["createdAt"].isString() ||
            !valid_rfc3339_utc(payment["createdAt"].asString()))
            return std::nullopt;
        if (!text(payment["method"], 40, parsed.method)) return std::nullopt;
        long long amount = 0;
        if (!integer(payment["amount"], amount) || amount < 1) return std::nullopt;
        parsed.amount = amount;
        if (amount > std::numeric_limits<long long>::max() - payment_total)
            return std::nullopt;
        payment_total += amount;
        sale.payments.push_back(std::move(parsed));
    }
    if (payment_total != sale.total_paid) return std::nullopt;
    sale.order = order;
    return sale;
}

std::optional<Sale> parse_order_closed_event(const std::string& body) {
    try {
        auto event = strict_json(body);
        if (!event.isObject()) return std::nullopt;
        if (!event["kind"].isString() ||
            event["kind"].asString() != "order.closed")
            return std::nullopt;
        int hall_id = 0;
        if (!positive_int(event["hallId"], hall_id)) return std::nullopt;
        int entity_id = 0;
        if (!positive_int(event["entityId"], entity_id)) return std::nullopt;
        if (!event["occurredAt"].isString() ||
            !valid_rfc3339_utc(event["occurredAt"].asString()))
            return std::nullopt;
        if (!event["fields"].isObject()) return std::nullopt;
        auto sale = parse_closed_order(event["fields"]["order"]);
        if (!sale) return std::nullopt;
        if (sale->id != entity_id || sale->hall_id != hall_id)
            return std::nullopt;
        return sale;
    } catch (const std::exception&) {
        return std::nullopt;
    }
}

Json::Value summary_json(int hall_id, const std::string& date,
                         const std::vector<Sale>& sales) {
    long long orders = 0, total = 0, payment_count = 0, payment_total = 0;
    std::map<std::string, long long> methods;
    struct ProductTotal {
        std::string name;
        long long quantity = 0;
        long long total = 0;
    };
    std::map<int, ProductTotal> products;
    for (const auto& sale : sales) {
        ++orders;
        total += sale.total;
        for (const auto& payment : sale.payments) {
            ++payment_count;
            payment_total += payment.amount;
            methods[payment.method] += payment.amount;
        }
        for (const auto& item : sale.items) {
            auto& product = products[item.product_id];
            if (product.name.empty()) product.name = item.name;
            product.quantity += item.quantity;
            product.total += item.unit_value * item.quantity;
        }
    }
    std::vector<std::pair<int, ProductTotal>> ordered(products.begin(), products.end());
    std::sort(ordered.begin(), ordered.end(), [](const auto& left, const auto& right) {
        if (left.second.total != right.second.total)
            return left.second.total > right.second.total;
        if (left.second.quantity != right.second.quantity)
            return left.second.quantity > right.second.quantity;
        return left.first < right.first;
    });

    Json::Value body(Json::objectValue);
    body["hallId"] = hall_id;
    body["date"] = date;
    body["orders"] = Json::Value(static_cast<Json::Int64>(orders));
    body["total"] = Json::Value(static_cast<Json::Int64>(total));
    Json::Value payments(Json::objectValue);
    payments["count"] = Json::Value(static_cast<Json::Int64>(payment_count));
    payments["total"] = Json::Value(static_cast<Json::Int64>(payment_total));
    Json::Value by_method(Json::objectValue);
    for (const auto& [method, amount] : methods)
        by_method[method] = Json::Value(static_cast<Json::Int64>(amount));
    payments["byMethod"] = by_method;
    body["payments"] = payments;
    body["topProducts"] = Json::Value(Json::arrayValue);
    for (const auto& [product_id, product] : ordered) {
        Json::Value item(Json::objectValue);
        item["productId"] = product_id;
        item["name"] = product.name;
        item["quantity"] = Json::Value(static_cast<Json::Int64>(product.quantity));
        item["total"] = Json::Value(static_cast<Json::Int64>(product.total));
        body["topProducts"].append(item);
    }
    return body;
}

Json::Value sale_json(const Sale& sale) {
    Json::Value body(Json::objectValue);
    body["order"] = sale.order;
    body["total"] = Json::Value(static_cast<Json::Int64>(sale.total));
    body["totalPaid"] = Json::Value(static_cast<Json::Int64>(sale.total_paid));
    body["payments"] = Json::Value(Json::arrayValue);
    for (const auto& payment : sale.payments) {
        Json::Value row(Json::objectValue);
        row["method"] = payment.method;
        row["amount"] = Json::Value(static_cast<Json::Int64>(payment.amount));
        body["payments"].append(row);
    }
    return body;
}

Json::Value sales_json(int hall_id, const std::vector<Sale>& sales) {
    Json::Value body(Json::objectValue);
    body["hallId"] = hall_id;
    body["sales"] = Json::Value(Json::arrayValue);
    for (const auto& sale : sales) body["sales"].append(sale_json(sale));
    return body;
}

int parse_hall_id(const std::string& raw) {
    if (raw.empty() || raw.size() > 10 ||
        raw.find_first_not_of("0123456789") != std::string::npos)
        throw AuthError(400, "INVALID_QUERY");
    int id = 0;
    auto [end, error] = std::from_chars(raw.data(), raw.data() + raw.size(), id);
    if (error != std::errc{} || end != raw.data() + raw.size() || id < 1)
        throw AuthError(400, "INVALID_QUERY");
    return id;
}

int parse_limit(const std::string& raw) {
    if (raw.empty() || raw.size() > 3 ||
        raw.find_first_not_of("0123456789") != std::string::npos)
        throw AuthError(400, "INVALID_QUERY");
    int limit = 0;
    auto [end, error] = std::from_chars(raw.data(), raw.data() + raw.size(), limit);
    if (error != std::errc{} || end != raw.data() + raw.size() ||
        limit < 1 || limit > 200)
        throw AuthError(400, "INVALID_QUERY");
    return limit;
}
}  // namespace reports
