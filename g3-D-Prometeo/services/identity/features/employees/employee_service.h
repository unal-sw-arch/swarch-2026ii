#pragma once
#include "employee_repository.h"
namespace identity {
// Administrative employee rules. Identity is the only writer of users and
// sessions; operation only reads its own assignment table.
class EmployeeService {
public:
    EmployeeService(EmployeeRepository& repository, Clock clock)
        : repository_(repository), clock_(std::move(clock)) {}
    std::vector<Employee> list();
    Employee create(EmployeeDraft draft);
    Employee update(int id, EmployeePatch patch);
    // An administrator can never deactivate their own account. The repository
    // serializes and rejects the last active administrator.
    void deactivate(int requester_id, int id);
private:
    EmployeeRepository& repository_;
    Clock clock_;
};
}  // namespace identity
