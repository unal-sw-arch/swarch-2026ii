#pragma once
#include "../auth/domain.h"
#include <json/json.h>
#include <optional>
#include <string>
#include <vector>
namespace reports {
// America/Bogota is modelled as a fixed UTC-5 offset: Colombia has no DST and
// no tzdata/zoneinfo is consulted. The local day always starts at 05:00 UTC.
inline constexpr Timestamp kLocalOffsetSeconds = -5 * 60 * 60;
// One closed order projected from `order.closed`. `order` is the complete
// operation snapshot received in `fields.order` and is stored verbatim.
struct ReportPayment {
    std::string method;
    long long amount = 0;
};
struct ReportItem {
    int product_id = 0;
    std::string name;
    long long unit_value = 0;
    int quantity = 0;
};
struct Sale {
    int id = 0;
    int hall_id = 0;
    std::string closed_at;
    std::string date;
    long long total = 0;
    long long total_paid = 0;
    // Tips are reported separately from `total`/`total_paid`, which only cover
    // products and collected amounts. Legacy snapshots without `totalTip` fall
    // back to the sum of `payments[].tip`; missing tips are zero.
    long long tip = 0;
    std::vector<ReportItem> items;
    std::vector<ReportPayment> payments;
    Json::Value order;
};

// Calendar date `YYYY-MM-DD` in UTC; no time zone conversion is applied.
bool valid_date(const std::string& value);
// Exactly `YYYY-MM-DDTHH:MM:SSZ`, the format published by operation.
bool valid_rfc3339_utc(const std::string& value);
std::string utc_date(Timestamp timestamp);
std::string utc_timestamp(Timestamp timestamp);

// Strict parser for the operation event. Any missing, extra-inconsistent or
// malformed field returns nullopt; the consumer acknowledges and discards it.
std::optional<Sale> parse_order_closed_event(const std::string& body);
// Strict parser for a stored/complete closed order document.
std::optional<Sale> parse_closed_order(const Json::Value& order);

// Summary computed from `sales` for one hall and UTC date. Read-only and
// independent of storage so the same rules apply to the projection and tests.
Json::Value summary_json(int hall_id, const std::string& date,
                         const std::vector<Sale>& sales);
Json::Value sale_json(const Sale& sale);
Json::Value sales_json(int hall_id, const std::vector<Sale>& sales);

// Query parameters. Invalid values are 400 INVALID_QUERY.
int parse_hall_id(const std::string& raw);
int parse_limit(const std::string& raw);
std::string parse_overview_period(const std::string& raw);
// Applies the per-period default and bounds. `hour` ignores the supplied value
// and always returns 24 because its fixed shape is 24 local hours.
int parse_overview_range(const std::string& period,
                         const std::optional<std::string>& raw);

// Strict UTC RFC3339 `YYYY-MM-DDTHH:MM:SSZ` -> Unix seconds.
std::optional<Timestamp> parse_utc_timestamp(const std::string& value);

// UTC interval [start, end) fetched from the projection for the requested
// period plus the current local day needed by salesToday/ordersToday/tipToday.
struct OverviewWindow {
    Timestamp start = 0;
    Timestamp end = 0;
};
OverviewWindow overview_window(const std::string& period, int range,
                               Timestamp now);

// Aggregated administrative dashboard overview. `sales` may contain the whole
// fetched window; values outside the requested buckets are ignored. Pure and
// independent of storage so projection and tests share the same rules.
Json::Value overview_json(const std::string& period, int range,
                          const std::vector<Sale>& sales, Timestamp now);
}
