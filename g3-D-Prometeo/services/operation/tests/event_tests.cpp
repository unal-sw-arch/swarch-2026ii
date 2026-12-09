#include "features/events/domain.h"
#include <iostream>
#include <map>
#include <set>
using namespace operation;
namespace {
void check_at(bool condition, int line) {
    if (!condition) throw std::runtime_error("assertion failed at line " +
        std::to_string(line));
}
#define check(condition) check_at(condition, __LINE__)
const std::set<std::string> kinds{
    "hall.created", "hall.hidden", "hall.shown",
    "employee.assigned", "employee.removed",
    "table.created", "table.updated", "table.deleted",
    "wall.created", "wall.updated", "wall.deleted",
    "group.created", "group.deleted",
    "group.member_added", "group.member_removed",
    "order.created", "order.item_added", "order.item_updated",
    "order.item_removed", "order.delivered", "order.transferred",
    "order.payment_added", "order.closed",
    "order.accounts_changed", "order.account_paid",
    "order.delivery_undone", "order.updated"};
}
int main() {
    try {
        check(rfc3339_utc(0) == "1970-01-01T00:00:00Z");
        check(rfc3339_utc(1700000000) == "2023-11-14T22:13:20Z");

        Json::Value fields;
        fields["x"] = 12.5;
        fields["y"] = 20;
        auto event = operation_event(7, 4, 3, 9, "table.updated", 42, fields, 1700000000);
        check(event.isObject() && event.size() == 8);
        check(event["ordersVersion"].asInt64() == 9 && event["ordersVersion"].asInt64() > 0);
        check(event["hallId"].asInt() == 7);
        check(event["layoutVersion"].asInt64() == 4);
        check(event["permissionsVersion"].asInt64() == 3);
        check(event["kind"] == "table.updated");
        check(event["entityId"].asInt() == 42);
        check(event["fields"]["x"].asDouble() == 12.5);
        check(event["fields"]["y"].asDouble() == 20);
        check(event["fields"].size() == 2);
        check(event["occurredAt"] == "2023-11-14T22:13:20Z");

        auto empty = operation_event(8, 1, 1, 1, "hall.created", std::nullopt,
            Json::Value(Json::nullValue), 0);
        check(empty["entityId"].isNull());
        check(empty["fields"].isNull());
        check(empty["occurredAt"] == "1970-01-01T00:00:00Z");

        const auto& supported = operation_event_kinds();
        check(supported.size() == kinds.size());
        check(std::set<std::string>(supported.begin(), supported.end()) == kinds);
        for (const auto& kind : supported) {
            auto value = operation_event(1, 1, 1, 1, kind, std::nullopt,
                Json::Value(Json::nullValue), 0);
            check(value["kind"].asString() == kind);
        }
        bool rejected = false;
        try {
            operation_event(1, 1, 1, 1, "table.moved", std::nullopt,
                Json::Value(Json::nullValue), 0);
        } catch (const std::invalid_argument&) { rejected = true; }
        check(rejected);
        std::cout << "events passed\n";
    } catch (const std::exception& error) {
        std::cerr << error.what() << '\n';
        return 1;
    }
}
