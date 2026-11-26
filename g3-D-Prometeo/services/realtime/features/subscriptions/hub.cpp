#include "hub.h"
#include <utility>
#include <vector>

namespace realtime {
namespace {
constexpr const char* kForbidden = R"({"type":"error","error":"HALL_FORBIDDEN"})";
struct Action {
    std::shared_ptr<MessageSink> sink;
    std::string message;
};
}

void SubscriptionHub::add_connection(std::uint64_t id, std::string sid, int user_id,
    std::shared_ptr<MessageSink> sink) {
    std::lock_guard lock(mutex_);
    connections_[id] = Connection{std::move(sid), user_id, std::move(sink), {}};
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
    if (connection->second.halls.contains(hall_id))
        return SubscribeStatus::subscribed;
    if (connection->second.halls.size() >= kMaxSubscriptions)
        return SubscribeStatus::too_many;
    connection->second.halls.insert(hall_id);
    halls_[hall_id].insert(id);
    return SubscribeStatus::subscribed;
}

bool SubscriptionHub::unsubscribe(std::uint64_t id, int hall_id) {
    std::lock_guard lock(mutex_);
    auto connection = connections_.find(id);
    if (connection == connections_.end()) return false;
    if (connection->second.halls.erase(hall_id) == 0) return false;
    auto hall = halls_.find(hall_id);
    if (hall != halls_.end()) {
        hall->second.erase(id);
        if (hall->second.empty()) halls_.erase(hall);
    }
    return true;
}

std::size_t SubscriptionHub::subscription_count(std::uint64_t id) const {
    std::lock_guard lock(mutex_);
    auto connection = connections_.find(id);
    return connection == connections_.end() ? 0 : connection->second.halls.size();
}

void SubscriptionHub::publish(const OperationEvent& event) {
    const auto message = event_message(event);
    std::vector<Action> actions;
    {
        std::lock_guard lock(mutex_);
        auto hall = halls_.find(event.hall_id);
        if (hall == halls_.end()) return;
        for (auto id : hall->second) {
            auto connection = connections_.find(id);
            if (connection == connections_.end()) continue;
            if (event_forbids_subscription(event, connection->second.user_id)) {
                connection->second.halls.erase(event.hall_id);
                actions.push_back({connection->second.sink, kForbidden});
            } else {
                actions.push_back({connection->second.sink, message});
            }
        }
        if (event.kind == "hall.hidden") {
            halls_.erase(hall);
        } else {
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
            sink->close(4401);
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
}
