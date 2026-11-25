#pragma once
#include "repository.h"
#include "../auth/security.h"
#include "../events/publisher.h"
#include "../../worker_pool.h"
#include <drogon/drogon.h>
namespace operation {
using Callback = std::function<void(const drogon::HttpResponsePtr&)>;
class HttpController {
public:
    HttpController(Security& security, Repository& repository, WorkerPool& pool,
        Clock clock, EventPublisher& events)
        : security_(security), repository_(repository), pool_(pool),
          clock_(std::move(clock)), events_(events) {}
    void register_routes();
    drogon::HttpResponsePtr handle(const drogon::HttpRequestPtr& request);
private:
    void dispatch(const drogon::HttpRequestPtr& request, Callback callback);
    void authorize_layout_edit(const ValidatedProof& principal, int hall_id);
    void publish(int hall_id, long long layout_version, long long permissions_version,
        const std::string& kind, std::optional<int> entity_id, Json::Value fields);
    Security& security_;
    Repository& repository_;
    WorkerPool& pool_;
    Clock clock_;
    EventPublisher& events_;
};
}  // namespace operation
