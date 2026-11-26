#include "features/amqp/backoff.h"
#include "features/amqp/consumer_link.h"
#include "features/auth/crypto.h"
#include "features/identity/revocation_consumer.h"
#include "features/operation/event_consumer.h"
#include "features/subscriptions/audit.h"
#include "features/subscriptions/hub.h"
#include "features/subscriptions/maintenance.h"
#include "features/subscriptions/permissions.h"
#include <chrono>
#include <cstdint>
#include <iostream>
#include <latch>
#include <memory>
#include <optional>
#include <set>
#include <stdexcept>
#include <string>
#include <utility>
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

struct FakePermission : PermissionClient {
    std::optional<HallPermission> value;
    std::vector<std::pair<int, int>> calls;
    std::optional<HallPermission> query(int user_id, int hall_id) override {
        calls.emplace_back(user_id, hall_id);
        return value;
    }
};

void consumer_outage_gate() {
    SubscriptionHub hub([] { return 100; });
    auto sink = std::make_shared<FakeSink>();
    hub.add_connection(1, "sid", 7, Role::waiter, 200, sink);
    hub.subscribe(1, 1);
    const auto before = hub.audit_targets();
    hub.consumer_connected(false);
    check(hub.is_suspended(1, 1), "consumer outage suspends protected sends");
    check(sink->sent.size() == 1, "outage uses existing permissions notice");
    hub.consumer_connected(false);
    check(sink->sent.size() == 1, "repeated consumer failure does not repeat notice");
    hub.subscribe(1, 1);
    check(hub.is_suspended(1, 1), "resubscription cannot bypass disconnected consumer");
    hub.resume_subscription(1, 1);
    check(hub.is_suspended(1, 1), "periodic permission success cannot hide outage");
    hub.consumer_connected(true);
    check(!hub.resume_subscription(1, 1, before[0].generation),
        "audit started before outage cannot restore coherence");
    check(hub.is_suspended(1, 1), "reconnect alone cannot resume");
    const auto fresh = hub.audit_targets();
    check(hub.resume_subscription(1, 1, fresh[0].generation) &&
        !hub.is_suspended(1, 1), "fresh successful audit restores forwarding");
}

HallPermission permission(const std::string& status, int hall, bool assigned,
    bool hidden, int layout = 5, int permissions = 2) {
    return HallPermission{"corr", status, hall, assigned, hidden, layout, permissions};
}

OperationEvent event(int hall, const std::string& kind, std::optional<int> entity) {
    OperationEvent value;
    value.hall_id = hall;
    value.layout_version = 3;
    value.permissions_version = 2;
    value.orders_version = 7;
    value.kind = kind;
    value.entity_id = entity;
    value.fields = Json::Value(Json::objectValue);
    value.occurred_at = "2026-11-25T20:00:00Z";
    return value;
}

const std::string kEventBody =
    R"({"hallId":1,"layoutVersion":5,"permissionsVersion":2,"ordersVersion":7,"kind":"table.updated","entityId":3,"fields":{"x":12.5},"occurredAt":"2026-11-25T20:00:00Z"})";

struct Topology {
    int created = 0;
    std::vector<std::string> declares;
    std::vector<std::string> binds;
    std::vector<std::string> consumes;
    std::vector<std::uint64_t> acks;
    std::vector<long long> waits;
    std::vector<int> handled_halls;
    std::vector<bool> connections;
    std::set<int> delivered;
    // Released by the injected wait when it asks the loop to stop, so the test
    // observes the finished thread without sleeping.
    std::latch done{1};
};

struct FakeEventLink final : ConsumerLink {
    FakeEventLink(Topology& topology, int attempt)
        : topology(topology), attempt(attempt) {}
    void declare_exclusive_queue(const std::string& queue) override {
        topology.declares.push_back(queue);
    }
    void bind_queue(const std::string& queue, const std::string& exchange,
        const std::string& routing) override {
        topology.binds.push_back(queue + "|" + exchange + "|" + routing);
    }
    void consume(const std::string& queue) override {
        topology.consumes.push_back(queue);
    }
    std::optional<AmqpDelivery> poll(const timeval&) override {
        if (topology.delivered.insert(attempt).second)
            return AmqpDelivery{kEventBody, "",
                static_cast<std::uint64_t>(attempt)};
        throw std::runtime_error("link lost");
    }
    void acknowledge(std::uint64_t tag) override { topology.acks.push_back(tag); }

    Topology& topology;
    int attempt;
};

struct FakeRevocationLink final : ConsumerLink {
    FakeRevocationLink(Topology& topology, int attempt, std::string body)
        : topology(topology), attempt(attempt), body(std::move(body)) {}
    void consume(const std::string& queue) override {
        topology.consumes.push_back(queue);
    }
    std::optional<AmqpDelivery> poll(const timeval&) override {
        if (topology.delivered.insert(attempt).second)
            return AmqpDelivery{body, "", static_cast<std::uint64_t>(attempt)};
        throw std::runtime_error("link lost");
    }
    void acknowledge(std::uint64_t tag) override { topology.acks.push_back(tag); }

    Topology& topology;
    int attempt;
    std::string body;
};

void backoff_is_bounded() {
    Backoff backoff(std::chrono::seconds(1), std::chrono::seconds(30));
    for (const auto expected : {1, 2, 4, 8, 16, 30, 30, 30})
        check(backoff.next() == std::chrono::seconds(expected),
            "backoff sequence is 1,2,4,8,16,30 and stays bounded");
    backoff.reset();
    check(backoff.next() == std::chrono::seconds(1), "backoff resets after a connection");
}

void event_consumer_reconnects_and_redeclares() {
    Topology topology;
    SubscriptionHub hub;
    auto sink = std::make_shared<FakeSink>();
    hub.add_connection(1, "sid", 7, Role::waiter, 9000000000, sink);
    hub.subscribe(1, 9);

    auto factory = [&topology] {
        ++topology.created;
        return std::make_unique<FakeEventLink>(topology, topology.created);
    };
    auto wait = [&topology](std::stop_token, std::chrono::milliseconds delay) {
        topology.waits.push_back(delay.count());
        const bool again = topology.waits.size() < 2;
        if (!again) topology.done.count_down();
        return again;
    };
    {
        AmqpOperationEventSource source(factory, "prometeo.operation.realtime.test",
            [&topology](OperationEvent value) {
                topology.handled_halls.push_back(value.hall_id);
            },
            wait, [&topology](bool connected) {
                topology.connections.push_back(connected);
                if (connected)
                    check(topology.consumes.size() == topology.handled_halls.size() + 1,
                        "fresh audit runs after consume and before delivery");
            });
        source.start();
        topology.done.wait();
    }
    check(topology.created == 2, "consumer reconnects after the link fails");
    check(topology.connections == std::vector<bool>({false, true, false, true, false}),
        "initial loss, restored consumer and both failures notify permission gate");
    check(topology.declares.size() == 2, "exclusive queue is declared again");
    check(topology.binds.size() == 2, "binding is declared again");
    check(topology.consumes.size() == 2, "consumption resumes on the new link");
    check(topology.acks.size() == 2, "deliveries are acknowledged on both links");
    check(topology.handled_halls == std::vector<int>({1, 1}),
        "events are handled after reconnecting");
    check(topology.waits.size() == 2 && topology.waits.front() == 1000,
        "reconnection waits instead of spinning");
    check(hub.subscription_count(1) == 1,
        "AMQP reconnection does not change client subscriptions");
}

void revocation_consumer_reconnects() {
    Topology topology;
    const auto sid = base64url(std::string(32, '\x07'));
    const auto body = R"({"sid":")" + sid +
        R"(","userId":1,"client":"admin","revokedAt":"2026-11-26T01:13:33Z"})";
    std::vector<std::string> revoked;
    auto factory = [&topology, body] {
        ++topology.created;
        return std::make_unique<FakeRevocationLink>(topology, topology.created, body);
    };
    auto wait = [&topology](std::stop_token, std::chrono::milliseconds delay) {
        topology.waits.push_back(delay.count());
        const bool again = topology.waits.size() < 2;
        if (!again) topology.done.count_down();
        return again;
    };
    {
        AmqpRevocationSource source(factory,
            [&revoked](std::string value) { revoked.push_back(std::move(value)); },
            wait);
        source.start();
        topology.done.wait();
    }
    check(topology.created == 2, "revocation consumer reconnects");
    check(topology.consumes.size() == 2, "revocation consumer resumes consumption");
    check(topology.declares.empty() && topology.binds.empty(),
        "revocation consumer declares no resources");
    check(revoked == std::vector<std::string>({sid, sid}),
        "revocations are handled on both links");
}

void consumer_backoff_grows_when_broker_is_down() {
    Topology topology;
    auto factory = [&topology]() -> std::unique_ptr<ConsumerLink> {
        ++topology.created;
        throw std::runtime_error("broker unavailable");
    };
    auto wait = [&topology](std::stop_token, std::chrono::milliseconds delay) {
        topology.waits.push_back(delay.count());
        const bool again = topology.waits.size() < 6;
        if (!again) topology.done.count_down();
        return again;
    };
    {
        AmqpOperationEventSource source(factory, "queue",
            [](OperationEvent) {}, wait);
        source.start();
        topology.done.wait();
    }
    check(topology.created == 6, "one connection attempt per backoff step");
    check(topology.waits == std::vector<long long>({1000, 2000, 4000, 8000, 16000, 30000}),
        "failed connections back off up to 30 seconds");
}

void audit_every_thirty_seconds() {
    Timestamp now = 1000;
    SubscriptionHub hub([&now] { return now; });
    auto sink = std::make_shared<FakeSink>();
    hub.add_connection(1, "sid", 7, Role::waiter, 9000000000, sink);
    hub.subscribe(1, 5);
    FakePermission permissions;
    permissions.value = permission("AUTHORIZED", 5, true, false);
    SubscriptionAuditor auditor(hub, permissions);
    PeriodicAudit periodic(auditor, [&now] { return now; });
    now = 1029;
    check(periodic.tick(now) == 0 && permissions.calls.empty(),
        "audit does not run before 30 seconds");
    now = 1030;
    check(periodic.tick(now) == 0, "authorized subscription is kept");
    check(permissions.calls.size() == 1 && permissions.calls.front() == std::make_pair(7, 5),
        "audit queries the same permission client per subscription");
    check(hub.subscription_count(1) == 1, "authorized subscription survives the audit");
}

void audit_removes_lost_subscription() {
    Timestamp now = 2000;
    SubscriptionHub hub([&now] { return now; });
    auto sink = std::make_shared<FakeSink>();
    hub.add_connection(1, "sid", 7, Role::waiter, 9000000000, sink);
    hub.subscribe(1, 5);
    FakePermission permissions;
    permissions.value = permission("AUTHORIZED", 5, true, true);
    SubscriptionAuditor auditor(hub, permissions);
    PeriodicAudit periodic(auditor, [&now] { return now; });
    now = 2030;
    check(periodic.tick(now) == 1, "hidden hall is removed");
    check(hub.subscription_count(1) == 0, "removed subscription is forgotten");
    check(sink->sent.size() == 1 &&
          sink->sent.front() == R"({"type":"error","error":"HALL_FORBIDDEN"})",
        "removal sends HALL_FORBIDDEN");
    check(sink->closed == -1, "removal does not close the WSS");
}

void audit_suspends_and_resumes_on_query_error() {
    Timestamp now = 3000;
    SubscriptionHub hub([&now] { return now; });
    auto sink = std::make_shared<FakeSink>();
    hub.add_connection(1, "sid", 7, Role::waiter, 9000000000, sink);
    hub.subscribe(1, 6);
    FakePermission permissions;
    SubscriptionAuditor auditor(hub, permissions);
    PeriodicAudit periodic(auditor, [&now] { return now; });
    now = 3030;
    check(periodic.tick(now) == 0, "missing reply does not remove");
    check(hub.subscription_count(1) == 1, "query error keeps the subscription");
    check(hub.is_suspended(1, 6), "query error suspends the subscription");
    check(sink->sent.size() == 1 &&
          sink->sent.front() ==
              R"({"type":"error","error":"PERMISSIONS_UNAVAILABLE"})",
        "suspension sends one PERMISSIONS_UNAVAILABLE notice");
    check(sink->closed == -1, "suspension does not close the WSS");
    hub.publish(event(6, "table.updated", 5));
    check(sink->sent.size() == 1, "suspended subscription receives no events");

    permissions.value = permission("UNAVAILABLE", 6, true, false);
    now = 3060;
    check(periodic.tick(now) == 0, "UNAVAILABLE reply does not remove");
    check(sink->sent.size() == 1, "the suspension notice is sent only once");
    check(hub.is_suspended(1, 6), "UNAVAILABLE reply keeps the suspension");

    permissions.value = permission("AUTHORIZED", 6, true, false);
    now = 3090;
    check(periodic.tick(now) == 0, "authorized reply resumes without removing");
    check(!hub.is_suspended(1, 6), "authorized reply clears the suspension");
    hub.publish(event(6, "table.updated", 5));
    check(sink->sent.size() == 2 &&
          sink->sent.back().find(R"("type":"event")") != std::string::npos,
        "forwarding resumes after coherence is restored");

    permissions.value.reset();
    now = 3120;
    check(periodic.tick(now) == 0, "a new query error suspends again");
    check(hub.is_suspended(1, 6), "the subscription is suspended again");
    check(sink->sent.size() == 3 &&
          sink->sent.back() ==
              R"({"type":"error","error":"PERMISSIONS_UNAVAILABLE"})",
        "a new suspension sends one new notice");
    check(hub.subscribe(1, 6) == SubscribeStatus::subscribed,
        "an explicit re-subscribe is idempotent");
    check(!hub.is_suspended(1, 6), "a validated re-subscribe resumes forwarding");
    hub.publish(event(6, "table.updated", 5));
    check(sink->sent.size() == 4, "events resume after an explicit re-subscribe");

    permissions.value = permission("AUTHORIZED", 6, true, true);
    now = 3150;
    check(periodic.tick(now) == 1, "a later definitive denial still removes");
    check(hub.subscription_count(1) == 0, "removal forgets the subscription");
    check(sink->sent.back() == R"({"type":"error","error":"HALL_FORBIDDEN"})",
        "definitive denial removes with HALL_FORBIDDEN");
    check(sink->closed == -1, "definitive denial does not close the WSS");
}

void audit_suspends_and_resumes_admin() {
    Timestamp now = 3500;
    SubscriptionHub hub([&now] { return now; });
    auto sink = std::make_shared<FakeSink>();
    hub.add_connection(1, "sid", 1, Role::admin, 9000000000, sink);
    hub.subscribe(1, 7);
    FakePermission permissions;
    SubscriptionAuditor auditor(hub, permissions);
    PeriodicAudit periodic(auditor, [&now] { return now; });
    now = 3530;
    check(periodic.tick(now) == 0, "failed admin query does not remove");
    check(hub.subscription_count(1) == 1, "admin subscription survives query errors");
    check(hub.is_suspended(1, 7), "failed admin query suspends the subscription");
    check(sink->sent.size() == 1 &&
          sink->sent.front() ==
              R"({"type":"error","error":"PERMISSIONS_UNAVAILABLE"})",
        "admin suspension sends the notice");
    hub.publish(event(7, "table.updated", 5));
    check(sink->sent.size() == 1, "suspended admin receives no events");

    permissions.value = permission("DENIED", 7, false, true);
    now = 3560;
    check(periodic.tick(now) == 0, "admin ignores status, assignment and hidden");
    check(!hub.is_suspended(1, 7), "a valid admin reply resumes forwarding");
    check(hub.subscription_count(1) == 1, "admin subscription survives the audit");
    hub.publish(event(7, "table.updated", 5));
    check(sink->sent.size() == 2, "forwarding resumes for admin");
}

void expired_connection_stops_receiving() {
    Timestamp now = 4000;
    SubscriptionHub hub([&now] { return now; });
    auto sink = std::make_shared<FakeSink>();
    hub.add_connection(1, "sid", 7, Role::waiter, 4010, sink);
    hub.subscribe(1, 1);
    now = 4009;
    hub.publish(event(1, "table.updated", 3));
    check(sink->sent.size() == 1, "event is delivered before exp");
    now = 4010;
    hub.publish(event(1, "table.updated", 3));
    check(sink->sent.size() == 1, "expired connection receives no further event");
    check(sink->closed == 4401, "expired connection closes 4401");
    check(hub.subscription_count(1) == 0, "expired connection is forgotten");
}

void maintenance_expires_and_audits() {
    Timestamp now = 5000;
    SubscriptionHub hub([&now] { return now; });
    auto expiring = std::make_shared<FakeSink>();
    auto active = std::make_shared<FakeSink>();
    hub.add_connection(1, "sid-a", 7, Role::waiter, 5010, expiring);
    hub.add_connection(2, "sid-b", 8, Role::waiter, 9000000000, active);
    hub.subscribe(1, 1);
    hub.subscribe(2, 2);
    FakePermission permissions;
    permissions.value = permission("AUTHORIZED", 2, true, false);
    RealtimeMaintenance maintenance(hub, permissions, [&now] { return now; });

    now = 5010;
    maintenance.tick();
    check(expiring->closed == 4401, "maintenance closes the expired socket");
    check(hub.subscription_count(1) == 0, "maintenance forgets the expired connection");
    check(permissions.calls.empty(), "audit is not due before 30 seconds");

    now = 5029;
    maintenance.tick();
    check(permissions.calls.empty(), "audit still waits at second 29");
    now = 5030;
    maintenance.tick();
    check(permissions.calls.size() == 1 && permissions.calls.front() == std::make_pair(8, 2),
        "maintenance audits every 30 seconds");

    permissions.value = permission("AUTHORIZED", 2, true, true);
    now = 5060;
    maintenance.tick();
    check(hub.subscription_count(2) == 0, "maintenance removes a forbidden subscription");
    check(active->sent.size() == 1 &&
          active->sent.front() == R"({"type":"error","error":"HALL_FORBIDDEN"})",
        "maintenance sends HALL_FORBIDDEN");
}
}

int main() {
    try {
        consumer_outage_gate();
        backoff_is_bounded();
        event_consumer_reconnects_and_redeclares();
        revocation_consumer_reconnects();
        consumer_backoff_grows_when_broker_is_down();
        audit_every_thirty_seconds();
        audit_removes_lost_subscription();
        audit_suspends_and_resumes_on_query_error();
        audit_suspends_and_resumes_admin();
        expired_connection_stops_receiving();
        maintenance_expires_and_audits();
        std::cout << "resilience passed\n";
    } catch (const std::exception& error) {
        std::cerr << error.what() << '\n';
        return 1;
    }
}
