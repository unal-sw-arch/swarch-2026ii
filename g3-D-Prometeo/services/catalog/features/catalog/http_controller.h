#pragma once
#include "repository.h"
#include "product_events.h"
#include "../auth/security.h"
#include "../../worker_pool.h"
#include <drogon/drogon.h>
namespace catalog {
using Callback = std::function<void(const drogon::HttpResponsePtr&)>;
class HttpController {
public:
    HttpController(Security& security, Repository& repository, WorkerPool& pool, Clock clock,
                   ProductEventPublisher* products = nullptr)
        : security_(security), repository_(repository), pool_(pool), clock_(std::move(clock)),
          products_(products) {}
    void register_routes();
    drogon::HttpResponsePtr handle(const drogon::HttpRequestPtr& request);
private:
    void dispatch(const drogon::HttpRequestPtr& request, Callback callback);
    Security& security_;
    Repository& repository_;
    WorkerPool& pool_;
    Clock clock_;
    ProductEventPublisher* products_;
};
}
