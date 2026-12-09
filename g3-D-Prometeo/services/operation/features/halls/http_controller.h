#pragma once
#include "repository.h"
#include "../orders/repository.h"
#include "../auth/security.h"
#include "../events/publisher.h"
#include "../../worker_pool.h"
#include <drogon/drogon.h>
namespace operation {
using Callback = std::function<void(const drogon::HttpResponsePtr&)>;
class HttpController {
public:
    HttpController(Security& security, Repository& repository,
        OrdersRepository& orders, WorkerPool& pool, Clock clock, EventPublisher& events)
        : security_(security), repository_(repository), orders_(orders), pool_(pool),
          clock_(std::move(clock)), events_(events) {}
    void register_routes();
    drogon::HttpResponsePtr handle(const drogon::HttpRequestPtr& request);
private:
    void dispatch(const drogon::HttpRequestPtr& request, Callback callback);
    void authorize_layout_edit(const ValidatedProof& principal, int hall_id);
    void authorize_hall_view(const ValidatedProof& principal, int hall_id);
    void authorize_order(const ValidatedProof& principal, int order_id);
    void record_activity(const ValidatedProof& principal, const std::string& type,
        const std::string& modification, std::optional<int> hall_id);
    void publish(int hall_id, long long layout_version, long long permissions_version,
        long long orders_version, const std::string& kind,
        std::optional<int> entity_id, Json::Value fields);
    void publish_order(const OrderChange& change, const std::string& kind);
    Security& security_;
    Repository& repository_;
    OrdersRepository& orders_;
    WorkerPool& pool_;
    Clock clock_;
    EventPublisher& events_;
};
}  // namespace operation
