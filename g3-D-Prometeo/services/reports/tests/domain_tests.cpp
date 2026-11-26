#include "features/reports/domain.h"
#include "fixtures.h"
#include <iostream>
#include <stdexcept>
using namespace reports;
#define check(condition) do { if (!(condition)) throw std::runtime_error( \
    std::string("assertion failed line ") + std::to_string(__LINE__)); } while (0)
template<class F> void rejects_query(F f) {
    try { f(); } catch (const AuthError& error) {
        check(error.status == 400 && error.what() == std::string("INVALID_QUERY"));
        return;
    }
    throw std::runtime_error("accepted invalid query");
}
int main() {
    try {
        check(valid_date("2026-11-26"));
        check(valid_date("2024-02-29"));
        check(!valid_date("2026-02-29"));
        check(!valid_date("2026-13-01"));
        check(!valid_date("2026-1-01"));
        check(valid_rfc3339_utc("2026-11-26T12:00:00Z"));
        check(!valid_rfc3339_utc("2026-11-26T12:00:00+00:00"));
        check(!valid_rfc3339_utc("2026-11-26T24:00:00Z"));
        check(utc_date(1700000000) == "2023-11-14");
        check(utc_timestamp(1700000000) == "2023-11-14T22:13:20Z");

        auto sale = parse_order_closed_event(fixture::event());
        check(sale.has_value());
        check(sale->id == 10 && sale->hall_id == 1);
        check(sale->date == "2026-11-26" && sale->total == 8000);
        check(sale->tip == 0);  // Legacy snapshot without tip fields.
        check(sale->items.size() == 2 && sale->payments.size() == 2);
        auto summary = summary_json(1, "2026-11-26", {*sale});
        check(summary["hallId"] == 1 && summary["date"] == "2026-11-26");
        check(summary["orders"] == 1 && summary["total"] == 8000);
        check(summary["tip"] == 0);
        check(sale_json(*sale)["tip"] == 0);
        check(summary["payments"]["count"] == 2);
        check(summary["payments"]["total"] == 8000);
        check(summary["payments"]["byMethod"]["cash"] == 5000);
        check(summary["payments"]["byMethod"]["card"] == 3000);
        check(summary["topProducts"].size() == 2);
        check(summary["topProducts"][0]["productId"] == 5);
        check(summary["topProducts"][0]["quantity"] == 2);
        check(summary["topProducts"][0]["total"] == 7000);
        check(summary["topProducts"][1]["productId"] == 6);

        auto second = *sale;
        second.id = 20;
        second.items[1].quantity = 3;
        second.total += 2000;
        second.total_paid = second.total;
        second.order["id"] = 20;
        second.order["total"] = Json::Value(static_cast<Json::Int64>(second.total));
        second.order["totalPaid"] = second.order["total"];
        second.order["items"][1]["quantity"] = 3;
        auto combined = summary_json(1, "2026-11-26", {*sale, second});
        check(combined["orders"] == 2 && combined["total"] == 18000);
        check(combined["topProducts"][1]["quantity"] == 4);

        auto timestamp = [](const std::string& value) {
            auto parsed = parse_utc_timestamp(value);
            if (!parsed) throw std::runtime_error("invalid test timestamp");
            return *parsed;
        };
        auto make_sale = [](int id, const std::string& closed_at, long long total,
                            std::vector<ReportItem> items) {
            Sale value;
            value.id = id;
            value.closed_at = closed_at;
            value.total = total;
            value.total_paid = total;
            value.items = std::move(items);
            return value;
        };
        Timestamp now = timestamp("2026-11-26T15:34:56Z");

        auto minute = overview_json("minute", 3, {
            make_sale(1, "2026-11-26T15:32:10Z", 1000,
                      {{1, "Café", 500, 2}}),
            make_sale(2, "2026-11-26T15:33:30Z", 2000,
                      {{2, "Pan", 1000, 2}}),
            make_sale(3, "2026-11-26T15:34:20Z", 3000,
                      {{1, "Café", 500, 6}}),
        }, now);
        check(minute["period"] == "minute" && minute["range"] == 3);
        check(minute["points"].size() == 3);
        check(minute["points"][0]["label"] == "10:32");
        check(minute["points"][0]["value"] == 1000);
        check(minute["points"][1]["label"] == "10:33");
        check(minute["points"][1]["value"] == 2000);
        check(minute["points"][2]["label"] == "10:34");
        check(minute["points"][2]["value"] == 3000);
        check(minute["salesToday"] == 6000);
        check(minute["tipToday"] == 0);
        check(minute["ordersToday"] == 3);
        check(minute["averageTicket"] == 2000);
        check(minute["topProduct"]["name"] == "Café");
        check(minute["topProduct"]["value"] == 500);
        check(minute["topProduct"]["quantity"] == 8);
        check(minute["categories"].size() == 0);

        auto hour = overview_json("hour", 24, {
            make_sale(4, "2026-11-26T15:00:00Z", 500,
                      {{3, "Agua", 500, 1}}),
        }, now);
        check(hour["points"].size() == 24);
        check(hour["points"][0]["label"] == "00:00" &&
              hour["points"][0]["value"] == 0);
        check(hour["points"][10]["label"] == "10:00");
        check(hour["points"][10]["value"] == 500);

        Timestamp day_now = timestamp("2026-11-26T15:00:00Z");
        auto day = overview_json("day", 2, {
            make_sale(5, "2026-11-26T04:59:59Z", 111,
                      {{4, "Anterior", 111, 1}}),
            make_sale(6, "2026-11-26T05:00:00Z", 222,
                      {{5, "Actual", 222, 1}}),
        }, day_now);
        check(day["points"].size() == 2);
        check(day["points"][0]["label"] == "25/11");
        check(day["points"][0]["value"] == 111);
        check(day["points"][1]["label"] == "26/11");
        check(day["points"][1]["value"] == 222);
        check(day["salesToday"] == 222 && day["ordersToday"] == 1);
        check(day["averageTicket"] == 222);

        auto month = overview_json("month", 3, {
            make_sale(7, "2026-09-15T12:00:00Z", 900,
                      {{7, "Septiembre", 900, 1}}),
            make_sale(8, "2026-10-01T05:00:00Z", 1000,
                      {{8, "Octubre", 1000, 1}}),
            make_sale(9, "2026-11-26T05:00:00Z", 1100,
                      {{9, "Noviembre", 1100, 1}}),
        }, day_now);
        check(month["points"].size() == 3);
        check(month["points"][0]["label"] == "09/2026");
        check(month["points"][0]["value"] == 900);
        check(month["points"][1]["label"] == "10/2026");
        check(month["points"][1]["value"] == 1000);
        check(month["points"][2]["label"] == "11/2026");
        check(month["points"][2]["value"] == 1100);
        check(month["salesToday"] == 1100);

        auto year = overview_json("year", 3, {
            make_sale(10, "2024-06-01T12:00:00Z", 400,
                      {{10, "A", 400, 1}}),
            make_sale(11, "2025-01-01T05:00:00Z", 500,
                      {{11, "B", 500, 1}}),
            make_sale(12, "2026-11-26T05:00:00Z", 600,
                      {{12, "C", 600, 1}}),
        }, day_now);
        check(year["points"].size() == 3);
        check(year["points"][0]["label"] == "2024");
        check(year["points"][0]["value"] == 400);
        check(year["points"][1]["label"] == "2025");
        check(year["points"][1]["value"] == 500);
        check(year["points"][2]["label"] == "2026");
        check(year["points"][2]["value"] == 600);

        auto tie = overview_json("day", 2, {
            make_sale(13, "2026-11-26T15:00:00Z", 9000,
                      {{9, "Nueve", 3000, 1}, {7, "Siete", 1000, 3},
                       {5, "Cinco", 1000, 3}}),
        }, day_now);
        check(tie["topProduct"]["name"] == "Cinco");
        check(tie["topProduct"]["value"] == 1000);
        check(tie["topProduct"]["quantity"] == 3);
        auto weighted = overview_json("day", 2, {
            make_sale(14, "2026-11-26T15:00:00Z", 5000,
                      {{1, "Uno", 1000, 2}, {2, "Dos", 3000, 1}}),
        }, day_now);
        check(weighted["topProduct"]["name"] == "Dos");
        auto empty = overview_json("day", 7, {}, day_now);
        check(empty["points"].size() == 7);
        check(empty["salesToday"] == 0 && empty["ordersToday"] == 0);
        check(empty["tipToday"] == 0);
        check(empty["averageTicket"] == 0);
        check(empty["topProduct"].isNull());
        check(empty["categories"].size() == 0);

        check(parse_overview_period("minute") == "minute");
        check(parse_overview_period("year") == "year");
        rejects_query([] { parse_overview_period("week"); });
        check(parse_overview_range("minute", std::nullopt) == 30);
        check(parse_overview_range("hour", std::string("not-a-number")) == 24);
        check(parse_overview_range("day", std::nullopt) == 7);
        check(parse_overview_range("month", std::nullopt) == 6);
        check(parse_overview_range("year", std::nullopt) == 5);
        check(parse_overview_range("minute", std::string("2")) == 2);
        check(parse_overview_range("day", std::string("31")) == 31);
        check(parse_overview_range("month", std::string("24")) == 24);
        check(parse_overview_range("year", std::string("10")) == 10);
        rejects_query([] { parse_overview_range("minute", std::string("1")); });
        rejects_query([] { parse_overview_range("minute", std::string("31")); });
        rejects_query([] { parse_overview_range("day", std::string("1")); });
        rejects_query([] { parse_overview_range("day", std::string("32")); });
        rejects_query([] { parse_overview_range("month", std::string("1")); });
        rejects_query([] { parse_overview_range("month", std::string("25")); });
        rejects_query([] { parse_overview_range("year", std::string("1")); });
        rejects_query([] { parse_overview_range("year", std::string("11")); });
        rejects_query([] { parse_overview_range("day", std::string("abc")); });
        check(parse_utc_timestamp("2026-11-26T12:00:00Z").has_value());
        check(!parse_utc_timestamp("2026-11-26T12:00:00+00:00").has_value());

        auto replace = [](std::string body, const std::string& from,
                          const std::string& to) {
            auto position = body.find(from);
            if (position == std::string::npos)
                throw std::runtime_error("fixture fragment missing");
            body.replace(position, from.size(), to);
            return body;
        };
        auto tipped = parse_order_closed_event(fixture::tipped_event());
        check(tipped.has_value() && tipped->tip == 500);
        check(sale_json(*tipped)["tip"] == 500);
        auto fallback = parse_order_closed_event(replace(
            fixture::tipped_event(), R"("totalTip":500,)", ""));
        check(fallback.has_value() && fallback->tip == 500);
        auto preferred = parse_order_closed_event(replace(
            fixture::tipped_event(), R"("totalTip":500)",
            R"("totalTip":700)"));
        check(preferred.has_value() && preferred->tip == 700);
        auto daily = summary_json(1, "2026-11-26", {*tipped, *fallback});
        check(daily["total"] == 16000 && daily["tip"] == 1000);
        check(daily["payments"]["total"] == 16000);
        check(!parse_order_closed_event(replace(fixture::tipped_event(),
            R"("totalTip":500)", R"("totalTip":-1)")).has_value());
        check(!parse_order_closed_event(replace(fixture::tipped_event(),
            R"("tip":300)", R"("tip":-1)")).has_value());
        auto tip_sale = make_sale(15, "2026-11-26T15:20:00Z", 1000,
                                  {{15, "Café", 500, 2}});
        tip_sale.tip = 250;
        auto tip_overview = overview_json("day", 2, {tip_sale}, now);
        check(tip_overview["salesToday"] == 1000);
        check(tip_overview["tipToday"] == 250);
        check(tip_overview["points"][1]["value"] == 1000);
        check(!parse_order_closed_event("{").has_value());
        check(!parse_order_closed_event(fixture::event("order.created")).has_value());
        check(!parse_order_closed_event(replace(fixture::event(),
            R"("entityId":10)", R"("entityId":11)")).has_value());
        check(!parse_order_closed_event(replace(fixture::event(),
            R"("remaining":0)", R"("remaining":1)")).has_value());
        check(!parse_order_closed_event(replace(fixture::event(),
            R"("total":8000)", R"("total":8001)")).has_value());
        check(!parse_order_closed_event(replace(fixture::event(),
            R"("quantity":2)", R"("quantity":0)")).has_value());
        check(!parse_order_closed_event(replace(fixture::event(),
            R"("status":"closed")", R"("status":"eating")")).has_value());
        check(!parse_order_closed_event(replace(fixture::event(),
            R"("occurredAt":"2026-11-26T12:00:01Z")",
            R"("occurredAt":"not-a-date")")).has_value());

        check(parse_hall_id("1") == 1);
        check(parse_hall_id("2147483647") == 2147483647);
        rejects_query([] { parse_hall_id(""); });
        rejects_query([] { parse_hall_id("0"); });
        rejects_query([] { parse_hall_id("-1"); });
        rejects_query([] { parse_hall_id("1x"); });
        check(parse_limit("1") == 1);
        check(parse_limit("200") == 200);
        rejects_query([] { parse_limit("0"); });
        rejects_query([] { parse_limit("201"); });
        rejects_query([] { parse_limit("abc"); });
        std::cout << "domain passed\n";
    } catch (const std::exception& error) {
        std::cerr << error.what() << '\n';
        return 1;
    }
}
