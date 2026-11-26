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
        check(sale->items.size() == 2 && sale->payments.size() == 2);
        auto summary = summary_json(1, "2026-11-26", {*sale});
        check(summary["hallId"] == 1 && summary["date"] == "2026-11-26");
        check(summary["orders"] == 1 && summary["total"] == 8000);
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

        auto replace = [](std::string body, const std::string& from,
                          const std::string& to) {
            auto position = body.find(from);
            if (position == std::string::npos)
                throw std::runtime_error("fixture fragment missing");
            body.replace(position, from.size(), to);
            return body;
        };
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
