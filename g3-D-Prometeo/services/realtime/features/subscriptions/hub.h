#pragma once
#include "features/operation/events.h"
#include <cstdint>
#include <map>
#include <memory>
#include <mutex>
#include <set>
#include <string>

namespace realtime {
// Sending is the only transport dependency of the registry. The WSS adapter
// implements it; tests use an in-memory sink.
class MessageSink {
public:
    virtual ~MessageSink() = default;
    virtual void send_text(std::string message) = 0;
    virtual void close(int code) = 0;
};

enum class SubscribeStatus { subscribed, too_many, unknown_connection };

class SubscriptionHub {
public:
    static constexpr std::size_t kMaxSubscriptions = 100;

    void add_connection(std::uint64_t id, std::string sid, int user_id,
        std::shared_ptr<MessageSink> sink);
    void remove_connection(std::uint64_t id);
    // True when adding `hall_id` would exceed the per-connection limit.
    bool would_exceed(std::uint64_t id, int hall_id) const;
    SubscribeStatus subscribe(std::uint64_t id, int hall_id);
    bool unsubscribe(std::uint64_t id, int hall_id);
    // Routes one already parsed operation event and applies the removal rules.
    void publish(const OperationEvent& event);
    // Closes every connection whose sid matches exactly and forgets them.
    void revoke(const std::string& sid);
    std::size_t subscription_count(std::uint64_t id) const;

private:
    struct Connection {
        std::string sid;
        int user_id = 0;
        std::shared_ptr<MessageSink> sink;
        std::set<int> halls;
    };
    void erase_connection(std::map<std::uint64_t, Connection>::iterator connection);

    mutable std::mutex mutex_;
    std::map<std::uint64_t, Connection> connections_;
    std::map<int, std::set<std::uint64_t>> halls_;
};
}
