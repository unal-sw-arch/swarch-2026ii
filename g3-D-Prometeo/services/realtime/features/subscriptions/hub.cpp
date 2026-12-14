#include "hub.h"
#include "features/ws/close_codes.h"
#include <utility>
#include <vector>

namespace realtime {
namespace {
constexpr const char* kForbidden = R"({"type":"error","error":"HALL_FORBIDDEN"})";
constexpr const char* kPermissionsUnavailable =
    R"({"type":"error","error":"PERMISSIONS_UNAVAILABLE"})";
struct Action {
    std::shared_ptr<MessageSink> sink;
    std::string message;
};
}

SubscriptionHub::SubscriptionHub(Clock clock) : clock_(std::move(clock)) {}

void SubscriptionHub::add_connection(std::uint64_t id, std::string sid, int user_id,
    Role role, Timestamp expires_at, std::shared_ptr<MessageSink> sink) {
    std::lock_guard lock(mutex_);
    connections_[id] = Connection{std::move(sid), user_id, role, expires_at,
        std::move(sink), {}, {}};
}

void SubscriptionHub::remove_connection(std::uint64_t id) {
    std::lock_guard lock(mutex_);
    auto connection = connections_.find(id);
    if (connection != connections_.end()) erase_connection(connection);
}

bool SubscriptionHub::would_exceed(std::uint64_t id, int hall_id) const {
    std::lock_guard lock(mutex_);
    auto connection = connections_.find(id);
    if (connection == connections_.end()) return false;
    if (connection->second.halls.contains(hall_id)) return false;
    return connection->second.halls.size() >= kMaxSubscriptions;
}

SubscribeStatus SubscriptionHub::subscribe(std::uint64_t id, int hall_id) {
    std::lock_guard lock(mutex_);
    auto connection = connections_.find(id);
    if (connection == connections_.end()) return SubscribeStatus::unknown_connection;
    if (connection->second.halls.contains(hall_id)) {
        // An explicit successful re-subscribe validates the hall again and
        // resumes a subscription that a failed audit had suspended.
        if (consumer_connected_) connection->second.suspended.erase(hall_id);
        return SubscribeStatus::subscribed;
    }
    if (connection->second.halls.size() >= kMaxSubscriptions)
        return SubscribeStatus::too_many;
    connection->second.halls.insert(hall_id);
    if (!consumer_connected_) connection->second.suspended.insert(hall_id);
    halls_[hall_id].insert(id);
    return SubscribeStatus::subscribed;
}

bool SubscriptionHub::unsubscribe(std::uint64_t id, int hall_id) {
    std::lock_guard lock(mutex_);
    auto connection = connections_.find(id);
    if (connection == connections_.end()) return false;
    if (!connection->second.halls.contains(hall_id)) return false;
    erase_hall(id, connection->second, hall_id);
    return true;
}

bool SubscriptionHub::forbid_subscription(std::uint64_t id, int hall_id) {
    std::shared_ptr<MessageSink> sink;
    {
        std::lock_guard lock(mutex_);
        auto connection = connections_.find(id);
        if (connection == connections_.end()) return false;
        if (!connection->second.halls.contains(hall_id)) return false;
        erase_hall(id, connection->second, hall_id);
        sink = connection->second.sink;
    }
    try {
        sink->send_text(kForbidden);
    } catch (const std::exception&) {
    }
    return true;
}

bool SubscriptionHub::suspend_subscription(std::uint64_t id, int hall_id) {
    std::shared_ptr<MessageSink> sink;
    {
        std::lock_guard lock(mutex_);
        auto connection = connections_.find(id);
        if (connection == connections_.end()) return false;
        if (!connection->second.halls.contains(hall_id)) return false;
        if (!connection->second.suspended.insert(hall_id).second) return false;
        sink = connection->second.sink;
    }
    try {
        sink->send_text(kPermissionsUnavailable);
    } catch (const std::exception&) {
    }
    return true;
}

bool SubscriptionHub::resume_subscription(std::uint64_t id, int hall_id,
    std::optional<std::uint64_t> generation) {
    std::lock_guard lock(mutex_);
    if (!consumer_connected_ || (generation && *generation != generation_)) return false;
    auto connection = connections_.find(id);
    if (connection == connections_.end()) return false;
    return connection->second.suspended.erase(hall_id) > 0;
}
void SubscriptionHub::consumer_connected(bool connected) {
    std::vector<std::shared_ptr<MessageSink>> notify;
    {
        std::lock_guard lock(mutex_);
        consumer_connected_ = connected;
        ++generation_;
        if (!connected) {
            for (auto& [id, connection] : connections_) {
                for (int hall : connection.halls)
                    if (connection.suspended.insert(hall).second)
                        notify.push_back(connection.sink);
            }
        }
    }
    for (const auto& sink : notify) {
        try { sink->send_text(kPermissionsUnavailable); }
        catch (const std::exception&) {}
    }
}

bool SubscriptionHub::is_suspended(std::uint64_t id, int hall_id) const {
    std::lock_guard lock(mutex_);
    auto connection = connections_.find(id);
    return connection != connections_.end() &&
        connection->second.suspended.contains(hall_id);
}

std::size_t SubscriptionHub::subscription_count(std::uint64_t id) const {
    std::lock_guard lock(mutex_);
    auto connection = connections_.find(id);
    return connection == connections_.end() ? 0 : connection->second.halls.size();
}

std::vector<AuditTarget> SubscriptionHub::audit_targets() const {
    std::lock_guard lock(mutex_);
    std::vector<AuditTarget> targets;
    for (const auto& [id, connection] : connections_)
        for (auto hall_id : connection.halls)
            targets.push_back({id, connection.user_id, connection.role, hall_id, generation_});
    return targets;
}

std::size_t SubscriptionHub::expire(Timestamp now) {
    std::vector<std::shared_ptr<MessageSink>> expired;
    {
        std::lock_guard lock(mutex_);
        erase_expired_locked(now, expired);
    }
    for (auto& sink : expired) {
        try {
            sink->close(kCloseUnauthorized);
        } catch (const std::exception&) {
        }
    }
    return expired.size();
}

void SubscriptionHub::publish(const OperationEvent& event) {
    const auto message = event_message(event);
    std::vector<std::shared_ptr<MessageSink>> expired;
    std::vector<Action> actions;
    {
        std::lock_guard lock(mutex_);
        erase_expired_locked(clock_(), expired);
        auto hall = halls_.find(event.hall_id);
        if (hall == halls_.end()) {
            // Nothing to route; expired connections are still closed below.
        } else {
            for (auto id : hall->second) {
                auto connection = connections_.find(id);
                if (connection == connections_.end()) continue;
                if (connection->second.role == Role::waiter &&
                    event_forbids_subscription(event, connection->second.user_id)) {
                    connection->second.halls.erase(event.hall_id);
                    connection->second.suspended.erase(event.hall_id);
                    actions.push_back({connection->second.sink, kForbidden});
                } else if (!connection->second.suspended.contains(event.hall_id)) {
                    actions.push_back({connection->second.sink, message});
                }
            }
            auto& ids = hall->second;
            for (auto id = ids.begin(); id != ids.end();) {
                auto connection = connections_.find(*id);
                if (connection == connections_.end() ||
                    !connection->second.halls.contains(event.hall_id))
                    id = ids.erase(id);
                else
                    ++id;
            }
            if (ids.empty()) halls_.erase(hall);
        }
    }
    for (auto& sink : expired) {
        try {
            sink->close(kCloseUnauthorized);
        } catch (const std::exception&) {
        }
    }
    for (auto& action : actions) {
        try {
            action.sink->send_text(std::move(action.message));
        } catch (const std::exception&) {
        }
    }
}

void SubscriptionHub::revoke(const std::string& sid) {
    std::vector<std::shared_ptr<MessageSink>> sinks;
    {
        std::lock_guard lock(mutex_);
        for (auto connection = connections_.begin(); connection != connections_.end();) {
            if (connection->second.sid == sid) {
                sinks.push_back(connection->second.sink);
                auto current = connection++;
                erase_connection(current);
            } else {
                ++connection;
            }
        }
    }
    for (auto& sink : sinks) {
        try {
            sink->close(kCloseUnauthorized);
        } catch (const std::exception&) {
        }
    }
}

void SubscriptionHub::erase_connection(
    std::map<std::uint64_t, Connection>::iterator connection) {
    for (auto hall_id : connection->second.halls) {
        auto hall = halls_.find(hall_id);
        if (hall == halls_.end()) continue;
        hall->second.erase(connection->first);
        if (hall->second.empty()) halls_.erase(hall);
    }
    connections_.erase(connection);
}

void SubscriptionHub::erase_hall(std::uint64_t id, Connection& connection,
    int hall_id) {
    connection.halls.erase(hall_id);
    connection.suspended.erase(hall_id);
    auto hall = halls_.find(hall_id);
    if (hall == halls_.end()) return;
    hall->second.erase(id);
    if (hall->second.empty()) halls_.erase(hall);
}

void SubscriptionHub::erase_expired_locked(Timestamp now,
    std::vector<std::shared_ptr<MessageSink>>& expired) {
    for (auto connection = connections_.begin(); connection != connections_.end();) {
        if (connection->second.expires_at > now) {
            ++connection;
            continue;
        }
        expired.push_back(connection->second.sink);
        auto current = connection++;
        erase_connection(current);
    }
}
}
