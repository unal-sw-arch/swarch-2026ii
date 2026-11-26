#pragma once
#include "features/auth/domain.h"
#include "features/operation/events.h"
#include <chrono>
#include <cstdint>
#include <map>
#include <memory>
#include <mutex>
#include <optional>
#include <set>
#include <string>
#include <vector>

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

// One subscription to re-check. Snapshots are taken under the registry lock,
// but permission queries run outside it so the WSS thread is never blocked.
struct AuditTarget {
    std::uint64_t connection_id = 0;
    int user_id = 0;
    Role role = Role::waiter;
    int hall_id = 0;
    std::uint64_t generation = 0;
};

class SubscriptionHub {
public:
    static constexpr std::size_t kMaxSubscriptions = 100;

    explicit SubscriptionHub(Clock clock = [] {
        return std::chrono::duration_cast<std::chrono::seconds>(
            std::chrono::system_clock::now().time_since_epoch()).count();
    });

    void add_connection(std::uint64_t id, std::string sid, int user_id,
        Role role, Timestamp expires_at, std::shared_ptr<MessageSink> sink);
    void remove_connection(std::uint64_t id);
    // True when adding `hall_id` would exceed the per-connection limit.
    bool would_exceed(std::uint64_t id, int hall_id) const;
    SubscribeStatus subscribe(std::uint64_t id, int hall_id);
    bool unsubscribe(std::uint64_t id, int hall_id);
    // Routes one already parsed operation event and applies the removal rules.
    // Expired connections are closed 4401 and suspended subscriptions receive
    // no events; definitive denials still remove and send HALL_FORBIDDEN.
    void publish(const OperationEvent& event);
    // Closes every connection whose sid matches exactly and forgets them.
    void revoke(const std::string& sid);
    // Closes every connection whose session reached `expires_at` and forgets it.
    std::size_t expire(Timestamp now);
    // Removes one hall from an existing connection and sends HALL_FORBIDDEN.
    bool forbid_subscription(std::uint64_t id, int hall_id);
    // Keeps the subscription but stops forwarding events. Sends
    // PERMISSIONS_UNAVAILABLE only on the first transition to suspended.
    bool suspend_subscription(std::uint64_t id, int hall_id);
    // Clears a suspension; forwarding resumes silently.
    bool resume_subscription(std::uint64_t id, int hall_id,
        std::optional<std::uint64_t> generation = std::nullopt);
    // A lost ephemeral consumer invalidates coherence. Reconnection opens the
    // audit gate, but each subscription must still pass a fresh RPC.
    void consumer_connected(bool connected);
    bool is_suspended(std::uint64_t id, int hall_id) const;
    std::vector<AuditTarget> audit_targets() const;
    std::size_t subscription_count(std::uint64_t id) const;

private:
    struct Connection {
        std::string sid;
        int user_id = 0;
        Role role = Role::waiter;
        Timestamp expires_at = 0;
        std::shared_ptr<MessageSink> sink;
        std::set<int> halls;
        // Subscriptions kept while permission coherence is unknown. They stay
        // in `halls` (limit and audit) but are skipped when routing events.
        std::set<int> suspended;
    };
    void erase_connection(std::map<std::uint64_t, Connection>::iterator connection);
    void erase_hall(std::uint64_t id, Connection& connection, int hall_id);
    void erase_expired_locked(Timestamp now,
        std::vector<std::shared_ptr<MessageSink>>& expired);

    mutable std::mutex mutex_;
    Clock clock_;
    bool consumer_connected_ = true;
    std::uint64_t generation_ = 0;
    std::map<std::uint64_t, Connection> connections_;
    std::map<int, std::set<std::uint64_t>> halls_;
};
}
