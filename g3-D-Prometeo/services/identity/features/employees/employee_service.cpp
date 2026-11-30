#include "employee_service.h"
#include "features/auth/password.h"
namespace identity {
std::vector<Employee> EmployeeService::list() {
    return repository_.list();
}
Employee EmployeeService::create(EmployeeDraft draft) {
    validate_employee_draft(draft);
    return repository_.create({std::move(draft.full_name), std::move(draft.username),
        draft.role, hash_password(draft.password)});
}
Employee EmployeeService::update(int id, EmployeePatch patch) {
    validate_employee_patch(patch);
    EmployeeUpdate update;
    if (patch.full_name) update.full_name = std::move(patch.full_name);
    if (patch.role) update.role = patch.role;
    if (patch.password) update.password_hash = hash_password(*patch.password);
    auto employee = repository_.update(id, update, clock_());
    if (!employee) throw AuthError(404, "EMPLOYEE_NOT_FOUND");
    return *employee;
}
void EmployeeService::deactivate(int requester_id, int id) {
    if (requester_id == id) throw AuthError(409, "SELF_DEACTIVATION");
    switch (repository_.deactivate(id, clock_())) {
    case Deactivation::deactivated: return;
    case Deactivation::not_found: throw AuthError(404, "EMPLOYEE_NOT_FOUND");
    case Deactivation::last_admin: throw AuthError(409, "LAST_ADMIN");
    }
    throw AuthError(503, "DATABASE_UNAVAILABLE");
}
}  // namespace identity
