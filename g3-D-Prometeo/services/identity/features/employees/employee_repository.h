#pragma once
#include "domain.h"
#include <optional>
#include <string>
#include <vector>
namespace identity {
struct NewEmployee {
    std::string full_name;
    std::string username;
    Role role;
    std::string password_hash;
};
struct EmployeeUpdate {
    std::optional<std::string> full_name;
    std::optional<Role> role;
    std::optional<std::string> password_hash;
};
// Persistence port for administrative employee management. Deactivation is
// logical and must revoke every session of the user in the same transaction.
class EmployeeRepository {
public:
    virtual ~EmployeeRepository() = default;
    // Active and inactive rows, ordered by id.
    virtual std::vector<Employee> list() = 0;
    // Throws 409 USERNAME_EXISTS when the normalized username already exists.
    virtual Employee create(const NewEmployee& employee) = 0;
    // Nullopt for a missing or inactive employee. Throws 409 LAST_ADMIN when a
    // role change would leave no active administrator. A role change revokes
    // every session of the user in the same transaction.
    virtual std::optional<Employee> update(int id, const EmployeeUpdate& patch,
        Timestamp revoked_at) = 0;
    // Deactivation keeps the row and revokes all of the user's sessions.
    virtual Deactivation deactivate(int id, Timestamp revoked_at) = 0;
};
}  // namespace identity
