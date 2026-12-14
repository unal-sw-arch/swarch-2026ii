#pragma once
#include "employee_service.h"
#include "features/auth/auth_service.h"
#include "../../worker_pool.h"
#include <drogon/drogon.h>
namespace identity {
using Callback = std::function<void(const drogon::HttpResponsePtr&)>;
// Administrative employee transport. Authentication is the same JWT/DPoP
// boundary as the rest of identity; authorization requires the admin role.
class EmployeeHttpController {
public:
    EmployeeHttpController(AuthService& auth, EmployeeService& employees, WorkerPool& pool)
        : auth_(auth), employees_(employees), pool_(pool) {}
    void register_routes();
    drogon::HttpResponsePtr handle(const drogon::HttpRequestPtr& request);
private:
    drogon::HttpResponsePtr create(const drogon::HttpRequestPtr& request);
    drogon::HttpResponsePtr update(const drogon::HttpRequestPtr& request, int id);
    void dispatch(const drogon::HttpRequestPtr& request, Callback callback);
    AuthService& auth_;
    EmployeeService& employees_;
    WorkerPool& pool_;
};
}  // namespace identity
