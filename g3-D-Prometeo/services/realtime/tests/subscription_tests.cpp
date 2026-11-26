#include "features/auth/crypto.h"
#include "features/identity/revocation_contract.h"
#include "features/operation/events.h"
#include "features/subscriptions/contract.h"
#include "features/subscriptions/hub.h"
#include "features/subscriptions/permissions.h"
#include "features/ws/messages.h"
#include <iostream>
#include <memory>
#include <string>
#include <vector>

using namespace realtime;

namespace {
void check(bool ok, const char* message) {
    if (!ok) throw std::runtime_error(message);
}

struct FakeSink final : MessageSink {
    std::vector<std::string> sent;
    int closed = -1;
    void send_text(std::string message) override { sent.push_back(std::move(message)); }
    void close(int code) override { closed = code; }
};

HallPermission permission(const std::string& status, bool assigned, bool hidden,
    int layout = 5, int permissions = 2) {
    return HallPermission{"perm-1", status, 1, assigned, hidden, layout, permissions};
}

void decisions() {
    auto admin = decide_subscription(Role::admin, permission("DENIED", false, true, 7, 3));
    check(admin.allowed && admin.layout_version == 7 && admin.permissions_version == 3,
        "admin reads versions and ignores status");
    auto admin_unavailable = decide_subscription(Role::admin, std::nullopt);
    check(!admin_unavailable.allowed && admin_unavailable.error == "UNAVAILABLE",
        "admin cannot subscribe without a reply");

    auto assigned = decide_subscription(Role::waiter, permission("AUTHORIZED", true, false));
    check(assigned.allowed && assigned.layout_version == 5, "waiter assigned is authorized");
    auto unassigned = decide_subscription(Role::waiter, permission("AUTHORIZED", false, false));
    check(!unassigned.allowed && unassigned.error == "HALL_FORBIDDEN",
        "waiter unassigned is forbidden");
    auto hidden = decide_subscription(Role::waiter, permission("AUTHORIZED", true, true));
    check(!hidden.allowed && hidden.error == "HALL_FORBIDDEN", "hidden hall is forbidden");
    auto denied = decide_subscription(Role::waiter, permission("DENIED", true, false));
    check(!denied.allowed && denied.error == "HALL_FORBIDDEN", "denied hall is forbidden");
    auto unavailable = decide_subscription(Role::waiter, permission("UNAVAILABLE", true, false));
    check(!unavailable.allowed && unavailable.error == "UNAVAILABLE",
        "unavailable reply never authorizes");
    auto missing = decide_subscription(Role::waiter, std::nullopt);
    check(!missing.allowed && missing.error == "UNAVAILABLE", "missing reply never authorizes");
}

void permission_contract() {
    auto query = strict_json(make_permission_query(7, 1, "perm-1"));
    check(query.isObject() && query.size() == 3 && query["correlation_id"] == "perm-1" &&
          query["userId"] == 7 && query["hallId"] == 1, "permission query shape");
    try {
        (void)make_permission_query(0, 1, "perm-1");
        throw std::runtime_error("invalid user must be rejected");
    } catch (const std::invalid_argument&) {
    }

    auto reply = parse_permission_reply(
        R"({"correlation_id":"perm-1","status":"AUTHORIZED","hallId":1,"assigned":true,"hidden":false,"layoutVersion":5,"permissionsVersion":2})",
        "perm-1", 1);
    check(reply.status == "AUTHORIZED" && reply.assigned && !reply.hidden &&
          reply.layout_version == 5 && reply.permissions_version == 2, "reply fields");

    auto reject = [](const std::string& body, int hall = 1) {
        try {
            (void)parse_permission_reply(body, "perm-1", hall);
        } catch (const std::invalid_argument&) {
            return;
        }
        throw std::runtime_error("malformed permission reply must be rejected");
    };
    reject(R"({"correlation_id":"other","status":"AUTHORIZED","hallId":1,"assigned":true,"hidden":false,"layoutVersion":5,"permissionsVersion":2})");
    reject(R"({"correlation_id":"perm-1","status":"AUTHORIZED","hallId":2,"assigned":true,"hidden":false,"layoutVersion":5,"permissionsVersion":2})");
    reject(R"({"correlation_id":"perm-1","status":"UNKNOWN","hallId":1,"assigned":true,"hidden":false,"layoutVersion":5,"permissionsVersion":2})");
    reject(R"({"correlation_id":"perm-1","status":"AUTHORIZED","hallId":1,"assigned":true,"hidden":false,"layoutVersion":5})");
    reject(R"({"correlation_id":"perm-1","status":"AUTHORIZED","hallId":1,"assigned":true,"hidden":false,"layoutVersion":5,"permissionsVersion":2,"extra":1})");
    reject(R"({"correlation_id":"perm-1","status":"AUTHORIZED","hallId":1,"assigned":1,"hidden":false,"layoutVersion":5,"permissionsVersion":2})");
    reject(R"({"correlation_id":"perm-1","status":"AUTHORIZED","hallId":1,"assigned":true,"hidden":false,"layoutVersion":-1,"permissionsVersion":2})");
    reject(R"({"correlation_id":"perm-1","status":"AUTHORIZED","hallId":1,"assigned":true,"hidden":false,"layoutVersion":5,"permissionsVersion":2} trailing)");
}

OperationEvent event(int hall, const std::string& kind, std::optional<int> entity,
    int user = 0) {
    OperationEvent value;
    value.hall_id = hall;
    value.layout_version = 3;
    value.permissions_version = 2;
    value.orders_version = 4;
    value.kind = kind;
    value.entity_id = entity;
    value.fields = Json::Value(Json::objectValue);
    value.fields["x"] = 1.5;
    value.occurred_at = "2026-11-25T20:00:00Z";
    (void)user;
    return value;
}

void hub_limits_and_routing() {
    {
        SubscriptionHub roles;
        auto admin = std::make_shared<FakeSink>();
        auto waiter = std::make_shared<FakeSink>();
        roles.add_connection(1, "admin", 7, Role::admin, 9000000000, admin);
        roles.add_connection(2, "waiter", 7, Role::waiter, 9000000000, waiter);
        roles.subscribe(1, 1);
        roles.subscribe(2, 1);
        roles.publish(event(1, "employee.removed", 7));
        check(roles.subscription_count(1) == 1 && roles.subscription_count(2) == 0,
            "employee removal must not remove admin");
        roles.subscribe(2, 1);
        roles.publish(event(1, "hall.hidden", std::nullopt));
        check(roles.subscription_count(1) == 1 && roles.subscription_count(2) == 0,
            "hidden hall must not remove admin");
        admin->sent.clear();
        roles.publish(event(1, "table.updated", 3));
        check(admin->sent.size() == 1, "hidden hall admin remains indexed");
    }
    SubscriptionHub hub;
    auto first = std::make_shared<FakeSink>();
    auto second = std::make_shared<FakeSink>();
    hub.add_connection(1, "sid-a", 7, Role::waiter, 9000000000, first);
    hub.add_connection(2, "sid-b", 8, Role::waiter, 9000000000, second);

    for (int hall = 1; hall <= 100; ++hall)
        check(hub.subscribe(1, hall) == SubscribeStatus::subscribed, "subscription accepted");
    check(hub.subscription_count(1) == 100, "one hundred subscriptions");
    check(hub.would_exceed(1, 101), "limit reported");
    check(hub.subscribe(1, 101) == SubscribeStatus::too_many, "limit enforced");
    check(hub.subscribe(1, 100) == SubscribeStatus::subscribed, "resubscription is idempotent");
    check(hub.unsubscribe(1, 50) && hub.subscription_count(1) == 99, "unsubscribe removes");
    check(hub.subscribe(1, 101) == SubscribeStatus::subscribed, "space is reusable");
    check(hub.subscribe(99, 1) == SubscribeStatus::unknown_connection, "unknown connection");

    hub.subscribe(2, 1);
    hub.subscribe(2, 2);
    first->sent.clear();
    second->sent.clear();
    hub.publish(event(1, "table.updated", 3));
    check(first->sent.size() == 1 && second->sent.size() == 1, "event reaches hall subscribers");
    check(first->sent[0].find(R"("type":"event")") != std::string::npos,
        "event message type");
    check(first->sent[0].find(R"("hallId":1)") != std::string::npos, "event hall id");

    first->sent.clear();
    second->sent.clear();
    hub.publish(event(2, "wall.updated", 4));
    check(first->sent.size() == 1 && second->sent.size() == 1, "second hall reaches both");
    first->sent.clear();
    second->sent.clear();
    hub.publish(event(999, "wall.updated", 4));
    check(first->sent.empty() && second->sent.empty(), "events without subscribers are ignored");

    first->sent.clear();
    second->sent.clear();
    hub.publish(event(1, "hall.shown", std::nullopt));
    check(first->sent.size() == 1 && second->sent.size() == 1 &&
          first->sent[0].find(R"("entityId":null)") != std::string::npos,
        "hall.shown with null entityId is forwarded");
    first->sent.clear();
    second->sent.clear();
    hub.publish(event(1, "hall.hidden", std::nullopt));
    check(first->sent.size() == 1 && second->sent.size() == 1 &&
          first->sent[0] == R"({"type":"error","error":"HALL_FORBIDDEN"})",
        "hall.hidden removes subscriptions with HALL_FORBIDDEN");
    check(first->closed == -1 && second->closed == -1, "hall.hidden does not close the socket");
    check(hub.subscription_count(1) == 99 && hub.subscription_count(2) == 1,
        "hall.hidden removes only that subscription");
    first->sent.clear();
    hub.publish(event(1, "table.updated", 3));
    check(first->sent.empty(), "removed subscription does not receive events");

    hub.subscribe(2, 4);
    second->sent.clear();
    hub.publish(event(2, "employee.removed", 8));
    check(second->sent.size() == 1 &&
          second->sent[0] == R"({"type":"error","error":"HALL_FORBIDDEN"})",
        "employee.removed removes only the affected user");
    check(hub.subscription_count(2) == 1, "other hall subscription remains");

    second->sent.clear();
    hub.publish(event(2, "employee.assigned", 8));
    check(second->sent.empty(), "employee.assigned does not create subscriptions");
}

void hub_revocation() {
    SubscriptionHub hub;
    auto first = std::make_shared<FakeSink>();
    auto second = std::make_shared<FakeSink>();
    auto other = std::make_shared<FakeSink>();
    const auto sid = base64url(std::string(32, '\x01'));
    hub.add_connection(1, sid, 7, Role::waiter, 9000000000, first);
    hub.add_connection(2, sid, 7, Role::waiter, 9000000000, second);
    hub.add_connection(3, base64url(std::string(32, '\x02')), 7, Role::waiter,
        9000000000, other);
    hub.subscribe(1, 1);
    hub.revoke("not-the-sid");
    check(first->closed == -1 && second->closed == -1 && other->closed == -1,
        "revocation compares the sid exactly");
    hub.revoke(sid);
    check(first->closed == 4401 && second->closed == 4401, "matching sessions close 4401");
    check(other->closed == -1, "other sessions stay open");
    check(hub.subscription_count(1) == 0, "revoked connection is forgotten");
}

void messages() {
    auto ping = parse_client_message(R"({"type":"ping"})");
    check(ping.type == ClientMessageType::ping, "ping parsed");
    auto subscribe = parse_client_message(R"({"type":"subscribe","hallId":5})");
    check(subscribe.type == ClientMessageType::subscribe && subscribe.hall_id == 5,
        "subscribe parsed");
    auto unsubscribe = parse_client_message(R"({"type":"unsubscribe","hallId":5})");
    check(unsubscribe.type == ClientMessageType::unsubscribe && unsubscribe.hall_id == 5,
        "unsubscribe parsed");
    auto unknown = parse_client_message(R"({"type":"event"})");
    check(unknown.type == ClientMessageType::unknown && std::string(unknown.error) == "UNKNOWN_TYPE",
        "unknown type");

    for (const auto* body : {R"({"type":"ping","x":1})",
             R"({"type":"subscribe"})", R"({"type":"subscribe","hallId":0})",
             R"({"type":"subscribe","hallId":-1})",
             R"({"type":"subscribe","hallId":"1"})",
             R"({"type":"subscribe","hallId":1,"x":2})", R"({"type":"subscribe","hallId":1,"hallId":1})",
             R"({"type":"subscribe","hallId":1.5})", R"([])", R"({"type":1})", "",
             R"({"type":"ping"} trailing)"}) {
        auto parsed = parse_client_message(body);
        check(parsed.type == ClientMessageType::invalid &&
              std::string(parsed.error) == "INVALID_MESSAGE", "malformed message is invalid");
    }
}

void operation_events() {
    auto parsed = parse_operation_event(
        R"({"hallId":1,"layoutVersion":5,"permissionsVersion":2,"ordersVersion":4,"kind":"table.updated","entityId":3,"fields":{"x":12.5},"occurredAt":"2026-11-25T20:00:00Z"})");
    check(parsed.hall_id == 1 && parsed.layout_version == 5 && parsed.permissions_version == 2 &&
          parsed.orders_version == 4 && parsed.kind == "table.updated" &&
          parsed.entity_id == 3 && parsed.fields["x"].asDouble() == 12.5,
        "operation event parsed");
    auto message = strict_json(event_message(parsed));
    check(message["type"] == "event" && message["event"]["hallId"] == 1 &&
          message["event"]["ordersVersion"] == 4 &&
          message["event"]["kind"] == "table.updated", "event WSS message");

    // Layout events also carry the current ordersVersion.
    for (const auto* kind : {"hall.created", "hall.shown", "hall.hidden"}) {
        auto hall_event = parse_operation_event(
            R"({"hallId":1,"layoutVersion":3,"permissionsVersion":2,"ordersVersion":2,"kind":")" +
            std::string(kind) +
            R"(","entityId":null,"fields":{"hidden":true},"occurredAt":"2026-11-25T20:00:00Z"})");
        check(hall_event.kind == kind && !hall_event.entity_id.has_value() &&
              hall_event.orders_version == 2,
            "hall event accepts null entityId and ordersVersion");
        auto hall_message = strict_json(event_message(hall_event));
        check(hall_message["event"]["entityId"].isNull() &&
              hall_message["event"]["ordersVersion"] == 2,
            "hall event forwards null entityId and ordersVersion");
    }

    // Every order event parses with its order in fields and is forwarded with
    // the same ordersVersion.
    for (const auto* kind : {"order.created", "order.item_added", "order.item_updated",
             "order.item_removed", "order.delivered", "order.transferred",
             "order.payment_added", "order.closed",
             "order.accounts_changed", "order.account_paid",
             "order.delivery_undone", "order.updated"}) {
        auto order_event = parse_operation_event(
            std::string(R"({"hallId":2,"layoutVersion":5,"permissionsVersion":2,"ordersVersion":21,"kind":")") +
            kind +
            R"(","entityId":41,"fields":{"order":{"id":41,"hallId":2,"tableId":3,"external":false,"customerName":null,"status":"waiting","openedBy":9,"openedAt":"2026-11-26T12:00:00Z","closedAt":null,"items":[],"total":0}},"occurredAt":"2026-11-26T12:00:01Z"})");
        check(order_event.kind == kind && order_event.entity_id == 41 &&
              order_event.orders_version == 21 &&
              order_event.fields["order"]["id"] == 41,
            "order event parsed");
        auto order_message = strict_json(event_message(order_event));
        check(order_message["event"]["kind"] == kind &&
              order_message["event"]["entityId"] == 41 &&
              order_message["event"]["ordersVersion"] == 21 &&
              order_message["event"]["fields"]["order"]["id"] == 41,
            "order event forwarded unchanged");
    }

    // A partial payment event keeps the payment breakdown when forwarded.
    auto payment_event = parse_operation_event(
        R"({"hallId":2,"layoutVersion":5,"permissionsVersion":2,"ordersVersion":22,"kind":"order.payment_added","entityId":41,"fields":{"order":{"id":41,"hallId":2,"tableId":3,"external":false,"customerName":null,"status":"waiting","openedBy":9,"openedAt":"2026-11-26T12:00:00Z","closedAt":null,"items":[],"total":7000,"totalPaid":3500,"remaining":3500,"payments":[{"id":7,"method":"cash","amount":3500,"createdBy":9,"createdAt":"2026-11-26T12:05:00Z"}]}},"occurredAt":"2026-11-26T12:05:01Z"})");
    check(payment_event.kind == "order.payment_added" && payment_event.entity_id == 41 &&
          payment_event.orders_version == 22 &&
          payment_event.fields["order"]["totalPaid"] == 3500,
        "payment event parsed");
    auto payment_message = strict_json(event_message(payment_event));
    check(payment_message["event"]["kind"] == "order.payment_added" &&
          payment_message["event"]["ordersVersion"] == 22 &&
          payment_message["event"]["fields"]["order"]["totalPaid"] == 3500 &&
          payment_message["event"]["fields"]["order"]["remaining"] == 3500 &&
          payment_message["event"]["fields"]["order"]["payments"][0]["method"] == "cash",
        "payment event forwarded unchanged");

    // Split account events keep the whole snapshot, including accounts and tip.
    auto accounts_event = parse_operation_event(
        R"({"hallId":2,"layoutVersion":5,"permissionsVersion":2,"ordersVersion":23,"kind":"order.accounts_changed","entityId":41,"fields":{"order":{"id":41,"hallId":2,"tableId":3,"external":false,"customerName":null,"status":"waiting","openedBy":9,"openedAt":"2026-11-26T12:00:00Z","closedAt":null,"items":[],"accounts":[{"id":1,"kind":"amount","amount":3000,"subtotal":3000,"status":"open","paidAt":null}],"accountsTotal":3000,"unassigned":0,"total":3000,"totalPaid":0,"remaining":3000,"totalTip":0,"payments":[]}},"occurredAt":"2026-11-26T12:10:00Z"})");
    check(accounts_event.kind == "order.accounts_changed" &&
          accounts_event.entity_id == 41 &&
          accounts_event.orders_version == 23,
        "accounts event parsed");
    auto accounts_message = strict_json(event_message(accounts_event));
    check(accounts_message["event"]["kind"] == "order.accounts_changed" &&
          accounts_message["event"]["fields"]["order"]["accounts"].size() == 1 &&
          accounts_message["event"]["fields"]["order"]["accounts"][0]["kind"] == "amount",
        "accounts event forwarded unchanged");
    auto account_paid_event = parse_operation_event(
        R"({"hallId":2,"layoutVersion":5,"permissionsVersion":2,"ordersVersion":24,"kind":"order.account_paid","entityId":41,"fields":{"order":{"id":41,"accountsTotal":3000,"totalTip":500}},"occurredAt":"2026-11-26T12:11:00Z"})");
    check(account_paid_event.kind == "order.account_paid" &&
          strict_json(event_message(account_paid_event))["event"]["fields"]["order"]
              ["totalTip"] == 500,
        "account paid event forwarded unchanged");

    auto reject = [](const std::string& body) {
        try {
            (void)parse_operation_event(body);
        } catch (const std::invalid_argument&) {
            return;
        }
        throw std::runtime_error("malformed operation event must be rejected");
    };
    reject(R"({"hallId":1,"layoutVersion":5,"permissionsVersion":2,"ordersVersion":4,"kind":"unknown","entityId":3,"fields":null,"occurredAt":"2026-11-25T20:00:00Z"})");
    reject(R"({"hallId":2,"layoutVersion":5,"permissionsVersion":2,"ordersVersion":24,"kind":"order.account_reopened","entityId":41,"fields":null,"occurredAt":"2026-11-26T12:00:00Z"})");
    reject(R"({"hallId":1,"layoutVersion":5,"permissionsVersion":2,"ordersVersion":4,"kind":"table.updated","entityId":3,"fields":null})");
    reject(R"({"hallId":1,"layoutVersion":5,"permissionsVersion":2,"ordersVersion":4,"kind":"table.updated","entityId":3,"fields":null,"occurredAt":"2026-11-25T20:00:00Z","extra":1})");
    reject(R"({"hallId":1,"layoutVersion":5,"permissionsVersion":2,"ordersVersion":4,"kind":"table.updated","entityId":0,"fields":null,"occurredAt":"2026-11-25T20:00:00Z"})");
    reject(R"({"hallId":1,"layoutVersion":-1,"permissionsVersion":2,"ordersVersion":4,"kind":"table.updated","entityId":3,"fields":null,"occurredAt":"2026-11-25T20:00:00Z"})");
    reject(R"({"hallId":1,"layoutVersion":5,"permissionsVersion":2,"ordersVersion":4,"kind":"table.updated","entityId":3,"fields":[],"occurredAt":"2026-11-25T20:00:00Z"})");
    reject(R"({"hallId":1,"layoutVersion":5,"permissionsVersion":2,"ordersVersion":4,"kind":"table.updated","entityId":3,"fields":null,"occurredAt":"yesterday"})");
    reject(R"({"hallId":1,"layoutVersion":5,"permissionsVersion":2,"ordersVersion":4,"kind":"table.updated","entityId":3,"fields":null,"occurredAt":"2026-11-25T20:00:00Z"} trailing)");
    reject(R"({"hallId":1,"layoutVersion":3,"permissionsVersion":2,"ordersVersion":4,"kind":"table.updated","entityId":null,"fields":null,"occurredAt":"2026-11-25T20:00:00Z"})");
    reject(R"({"hallId":1,"layoutVersion":3,"permissionsVersion":2,"ordersVersion":4,"kind":"hall.created","entityId":"1","fields":null,"occurredAt":"2026-11-25T20:00:00Z"})");
    reject(R"({"hallId":1,"layoutVersion":3,"permissionsVersion":2,"ordersVersion":4,"kind":"hall.hidden","entityId":0,"fields":null,"occurredAt":"2026-11-25T20:00:00Z"})");
    reject(R"({"hallId":1,"layoutVersion":3,"permissionsVersion":2,"ordersVersion":4,"kind":"hall.hidden","entityId":true,"fields":null,"occurredAt":"2026-11-25T20:00:00Z"})");
    reject(R"({"hallId":1,"layoutVersion":3,"permissionsVersion":2,"ordersVersion":4,"kind":"hall.hidden","fields":null,"occurredAt":"2026-11-25T20:00:00Z"})");
    reject(R"({"hallId":1,"layoutVersion":3,"permissionsVersion":2,"ordersVersion":4,"kind":"hall.hidden","fields":null,"occurredAt":"2026-11-25T20:00:00Z","extra":1})");
    // ordersVersion is mandatory and must be a positive integer for every kind.
    reject(R"({"hallId":2,"layoutVersion":5,"permissionsVersion":2,"kind":"order.created","entityId":41,"fields":{"order":{"id":41}},"occurredAt":"2026-11-26T12:00:01Z"})");
    reject(R"({"hallId":2,"layoutVersion":5,"permissionsVersion":2,"ordersVersion":0,"kind":"order.created","entityId":41,"fields":{"order":{"id":41}},"occurredAt":"2026-11-26T12:00:01Z"})");
    reject(R"({"hallId":2,"layoutVersion":5,"permissionsVersion":2,"ordersVersion":-1,"kind":"order.created","entityId":41,"fields":{"order":{"id":41}},"occurredAt":"2026-11-26T12:00:01Z"})");
    reject(R"({"hallId":2,"layoutVersion":5,"permissionsVersion":2,"ordersVersion":"21","kind":"order.created","entityId":41,"fields":{"order":{"id":41}},"occurredAt":"2026-11-26T12:00:01Z"})");
    reject(R"({"hallId":1,"layoutVersion":5,"permissionsVersion":2,"ordersVersion":0,"kind":"table.updated","entityId":3,"fields":null,"occurredAt":"2026-11-25T20:00:00Z"})");

    check(event_forbids_subscription(event(1, "hall.hidden", 1), 7), "hall.hidden forbids all");
    check(event_forbids_subscription(event(1, "employee.removed", 7), 7),
        "employee.removed forbids the affected user");
    check(!event_forbids_subscription(event(1, "employee.removed", 8), 7),
        "employee.removed keeps other users");
    check(!event_forbids_subscription(event(1, "employee.assigned", 7), 7),
        "employee.assigned never authorizes");
    for (const auto* kind : {"order.created", "order.item_added", "order.item_updated",
             "order.item_removed", "order.delivered", "order.transferred",
             "order.payment_added", "order.closed",
             "order.accounts_changed", "order.account_paid",
             "order.delivery_undone", "order.updated"})
        check(!event_forbids_subscription(event(1, kind, 41), 7),
            "order events never change removal rules");
}

void revocations() {
    const auto sid = base64url(std::string(32, '\x03'));
    auto parsed = parse_session_revocation(
        R"({"sid":")" + sid +
        R"(","userId":1,"client":"admin","revokedAt":"2026-11-26T01:13:33Z"})");
    check(parsed.sid == sid && parsed.user_id == 1 && parsed.client == "admin",
        "revocation parsed");
    auto reject = [&](const std::string& body) {
        try {
            (void)parse_session_revocation(body);
        } catch (const std::invalid_argument&) {
            return;
        }
        throw std::runtime_error("malformed revocation must be rejected");
    };
    reject(R"({"sid":"short","userId":1,"client":"admin","revokedAt":"2026-11-26T01:13:33Z"})");
    reject(R"({"sid":")" + sid + R"(","userId":0,"client":"admin","revokedAt":"2026-11-26T01:13:33Z"})");
    reject(R"({"sid":")" + sid + R"(","userId":1,"client":"cloud","revokedAt":"2026-11-26T01:13:33Z"})");
    reject(R"({"sid":")" + sid + R"(","userId":1,"client":"admin"})");
    reject(R"({"sid":")" + sid + R"(","userId":1,"client":"admin","revokedAt":"yesterday"})");
}
}

int main() {
    try {
        decisions();
        permission_contract();
        hub_limits_and_routing();
        hub_revocation();
        messages();
        operation_events();
        revocations();
        std::cout << "subscriptions passed\n";
    } catch (const std::exception& error) {
        std::cerr << error.what() << '\n';
        return 1;
    }
}
