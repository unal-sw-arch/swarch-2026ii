#include "domain.h"
#include <initializer_list>
namespace identity {
namespace {
void require_exact_fields(const Json::Value& body, std::initializer_list<const char*> fields) {
    if (!body.isObject() || body.size() != static_cast<Json::ArrayIndex>(fields.size()))
        throw AuthError(422, "VALIDATION_ERROR");
    for (auto it = body.begin(); it != body.end(); ++it) {
        bool known = false;
        for (const auto* field : fields)
            if (it.name() == field) { known = true; break; }
        if (!known) throw AuthError(422, "VALIDATION_ERROR");
    }
    for (const auto* field : fields)
        if (!body.isMember(field)) throw AuthError(422, "VALIDATION_ERROR");
}
void require_allowed_fields(const Json::Value& body, std::initializer_list<const char*> fields) {
    if (!body.isObject()) throw AuthError(422, "VALIDATION_ERROR");
    for (auto it = body.begin(); it != body.end(); ++it) {
        bool known = false;
        for (const auto* field : fields)
            if (it.name() == field) { known = true; break; }
        if (!known) throw AuthError(422, "VALIDATION_ERROR");
    }
}
std::string string_field(const Json::Value& body, const char* field) {
    if (!body[field].isString()) throw AuthError(422, "VALIDATION_ERROR");
    auto value = body[field].asString();
    if (value.find('\0') != std::string::npos) throw AuthError(422, "VALIDATION_ERROR");
    return value;
}
void validate_full_name(const std::string& value) {
    if (value.size() < 2 || value.size() > 80 || value.find('\0') != std::string::npos)
        throw AuthError(422, "VALIDATION_ERROR");
}
void validate_password(const std::string& value) {
    if (value.size() < 12 || value.size() > 4096 || value.find('\0') != std::string::npos)
        throw AuthError(422, "VALIDATION_ERROR");
}
}
Role parse_employee_role(const std::string& value) {
    if (value == "admin") return Role::admin;
    if (value == "waiter") return Role::waiter;
    throw AuthError(422, "VALIDATION_ERROR");
}
EmployeeDraft parse_employee_draft(const Json::Value& body) {
    require_exact_fields(body, {"fullName", "username", "password", "role"});
    return {string_field(body, "fullName"), string_field(body, "username"),
        string_field(body, "password"), parse_employee_role(string_field(body, "role"))};
}
EmployeePatch parse_employee_patch(const Json::Value& body) {
    require_allowed_fields(body, {"fullName", "role", "password"});
    EmployeePatch patch;
    if (body.isMember("fullName")) patch.full_name = string_field(body, "fullName");
    if (body.isMember("role")) patch.role = parse_employee_role(string_field(body, "role"));
    if (body.isMember("password")) patch.password = string_field(body, "password");
    if (!patch.full_name && !patch.role && !patch.password)
        throw AuthError(422, "VALIDATION_ERROR");
    return patch;
}
void validate_employee_draft(EmployeeDraft& draft) {
    validate_full_name(draft.full_name);
    // normalize_username rejects invalid UTF-8 with 422 before any SQL.
    draft.username = normalize_username(draft.username);
    if (draft.username.size() < 3 || draft.username.size() > 80)
        throw AuthError(422, "VALIDATION_ERROR");
    validate_password(draft.password);
}
void validate_employee_patch(EmployeePatch& patch) {
    if (patch.full_name) validate_full_name(*patch.full_name);
    if (patch.password) validate_password(*patch.password);
}
Json::Value employee_json(const Employee& employee) {
    Json::Value value;
    value["id"] = employee.id;
    value["fullName"] = employee.full_name;
    value["username"] = employee.username;
    value["role"] = text(employee.role);
    value["active"] = employee.active;
    return value;
}
Json::Value employees_json(const std::vector<Employee>& employees) {
    Json::Value body;
    body["employees"] = Json::Value(Json::arrayValue);
    for (const auto& employee : employees) body["employees"].append(employee_json(employee));
    return body;
}
}  // namespace identity
