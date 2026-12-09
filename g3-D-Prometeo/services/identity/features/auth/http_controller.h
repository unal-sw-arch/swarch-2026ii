#pragma once
#include "auth_service.h"
#include "worker_pool.h"
#include <drogon/drogon.h>
namespace identity {
using Callback = std::function<void(const drogon::HttpResponsePtr&)>;
using HealthCheck = std::function<bool()>;
class HttpController {
public:
    HttpController(AuthService& service, AccessTokens& tokens, WorkerPool& pool, HealthCheck health)
        : service_(service), tokens_(tokens), pool_(pool), health_(std::move(health)) {}
    void register_routes();
    // Synchronous boundary, always executed on WorkerPool in production.
    drogon::HttpResponsePtr handle(const drogon::HttpRequestPtr& request);
private:
    drogon::HttpResponsePtr login(const drogon::HttpRequestPtr& request);
    drogon::HttpResponsePtr authenticated(const drogon::HttpRequestPtr& request);
    void dispatch(const drogon::HttpRequestPtr& request, Callback callback);
    AuthService& service_;
    AccessTokens& tokens_;
    WorkerPool& pool_;
    HealthCheck health_;
};
}
