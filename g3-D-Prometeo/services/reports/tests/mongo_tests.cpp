#include "features/reports/mongo_repository.h"
#include "fixtures.h"
#include <cstdlib>
#include <iostream>
#include <stdexcept>
using namespace reports;
#define check(condition) do { if (!(condition)) throw std::runtime_error( \
    std::string("assertion failed line ") + std::to_string(__LINE__)); } while (0)
int main() {
    const auto* uri = std::getenv("REPORTS_TEST_MONGO_URL");
    const auto* database = std::getenv("REPORTS_TEST_MONGO_DATABASE");
    if (!uri || !database) {
        std::cout << "SKIP: isolated MongoDB not configured\n";
        return 77;
    }
    try {
        MongoReportRepository repository(uri, database);
        check(repository.healthy());
        constexpr int hall = 900001, other_hall = 900002;
        const std::string date = "2026-11-26";
        auto empty = repository.summary(hall, date);
        check(empty["orders"] == 0 && empty["total"] == 0 && empty["tip"] == 0);
        auto first = parse_order_closed_event(fixture::tipped_event(1001, hall));
        check(first.has_value() && first->tip == 500);
        repository.record_sale(*first);
        repository.record_sale(*first);
        auto summary = repository.summary(hall, date);
        check(summary["hallId"] == hall && summary["date"] == date);
        check(summary["orders"] == 1 && summary["total"] == 8000);
        check(summary["tip"] == 500);
        check(summary["payments"]["count"] == 2);
        check(summary["payments"]["byMethod"]["cash"] == 5000);
        check(summary["topProducts"].size() == 2);
        check(summary["topProducts"][0]["productId"] == 5);
        check(summary["topProducts"][0]["quantity"] == 2);
        auto sales = repository.sales(hall, 50);
        check(sales["hallId"] == hall && sales["sales"].size() == 1);
        check(sales["sales"][0]["total"] == 8000);
        check(sales["sales"][0]["tip"] == 500);
        check(sales["sales"][0]["payments"].size() == 2);
        check(sales["sales"][0]["order"]["id"] == 1001);
        check(repository.sales(hall, 1)["sales"].size() == 1);

        auto second = parse_order_closed_event(fixture::tipped_event(1002, hall));
        check(second.has_value());
        repository.record_sale(*second);
        repository.record_sale(*second);
        summary = repository.summary(hall, date);
        check(summary["orders"] == 2 && summary["total"] == 16000);
        check(summary["tip"] == 1000);
        check(summary["payments"]["count"] == 4);
        check(summary["topProducts"][0]["quantity"] == 4);
        sales = repository.sales(hall, 50);
        check(sales["sales"].size() == 2);
        check(sales["sales"][0]["order"]["id"] == 1002);

        auto now = parse_utc_timestamp("2026-11-26T15:00:00Z");
        check(now.has_value());
        auto overview = repository.overview("day", 7, *now);
        check(overview["period"] == "day" && overview["range"] == 7);
        check(overview["salesToday"] == 16000);
        check(overview["tipToday"] == 1000);
        check(overview["ordersToday"] == 2);
        check(overview["averageTicket"] == 8000);
        check(overview["points"].size() == 7);
        check(overview["points"][6]["label"] == "26/11");
        check(overview["points"][6]["value"] == 16000);
        check(overview["topProduct"]["name"] == "Café");
        check(overview["topProduct"]["value"] == 3500);
        check(overview["topProduct"]["quantity"] == 4);
        check(overview["categories"].size() == 0);
        auto minute = repository.overview("minute", 2, *now);
        check(minute["points"].size() == 2);
        check(minute["points"][0]["value"] == 0);
        check(minute["points"][1]["value"] == 0);
        check(minute["salesToday"] == 16000);
        check(minute["tipToday"] == 1000);
        check(minute["topProduct"].isNull());

        auto elsewhere = parse_order_closed_event(
            fixture::event("order.closed", 1003, other_hall));
        check(elsewhere.has_value());
        repository.record_sale(*elsewhere);
        check(repository.summary(hall, date)["orders"] == 2);
        check(repository.summary(other_hall, date)["orders"] == 1);
        check(repository.summary(other_hall, date)["tip"] == 0);
        check(repository.summary(hall, "2026-11-25")["orders"] == 0);

        MongoReportRepository unavailable(
            "mongodb://user:0123456789abcdef0123456789abcdef@127.0.0.1:1/"
            "prometeo_reports?authSource=prometeo_reports",
            database);
        check(!unavailable.healthy());
        std::cout << "mongo passed\n";
    } catch (const std::exception& error) {
        std::cerr << error.what() << '\n';
        return 1;
    }
}
