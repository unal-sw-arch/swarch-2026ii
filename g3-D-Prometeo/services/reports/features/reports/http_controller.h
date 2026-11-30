#pragma once
#include "repository.h"
#include "../auth/security.h"
#include "../../worker_pool.h"
#include <drogon/drogon.h>
namespace reports {
using Callback = std::function<void(const drogon::HttpResponsePtr&)>;
// Raw query names are validated before Drogon's decoded map collapses repeats.
// Exposed for tests so repeated parameters are rejected with 400 INVALID_QUERY.
void reject_repeated_query(const std::string& raw_query);
class HttpController {
public:
    HttpController(Security& security, ReportRepository& repository,
                   WorkerPool& pool, Clock clock)
        : security_(security), repository_(repository), pool_(pool),
          clock_(std::move(clock)) {}
    void register_routes();
    drogon::HttpResponsePtr handle(const drogon::HttpRequestPtr& request);
private:
    void dispatch(const drogon::HttpRequestPtr& request, Callback callback);
    Security& security_;
    ReportRepository& repository_;
    WorkerPool& pool_;
    Clock clock_;
};
}
