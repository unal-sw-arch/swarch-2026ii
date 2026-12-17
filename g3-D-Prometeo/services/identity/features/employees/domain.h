#pragma once
#include "features/auth/domain.h"
#include <json/json.h>
#include <optional>
#include <string>
#include <vector>
namespace identity {
// Identity-owned employee row. Deactivation is logical: active becomes false and
// the row survives, together with its sessions history and external assignments.
struct Employee {
    int id;
    std::string full_name;
    std::string username;
    Role role;
    bool active = true;
};

struct EmployeeDraft {
    std::string full_name;
    std::string username;  // raw; validation normalizes it once
    std::string password;
    Role role;
};

// At least one mutable field. Username and active are not mutable here.
struct EmployeePatch {
    std::optional<std::string> full_name;
    std::optional<Role> role;
    std::optional<std::string> password;
};

// Repository outcome for a logical deactivation.
enum class Deactivation { deactivated, not_found, last_admin };

// Strict create body: exact fields fullName, username, password and role.
EmployeeDraft parse_employee_draft(const Json::Value& body);
// Strict update body: at least one of fullName, role or password; no username.
EmployeePatch parse_employee_patch(const Json::Value& body);
// Normalizes value fields and enforces the approved bounds. Throws 422.
void validate_employee_draft(EmployeeDraft& draft);
void validate_employee_patch(EmployeePatch& patch);
// Role is a closed set: waiter or admin. A different string is a 422.
Role parse_employee_role(const std::string& value);
Json::Value employee_json(const Employee& employee);
Json::Value employees_json(const std::vector<Employee>& employees);
}  // namespace identity
