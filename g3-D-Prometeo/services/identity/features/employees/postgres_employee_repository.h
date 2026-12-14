#pragma once
#include "employee_repository.h"
namespace identity {
// Each operation owns its own libpq connection; no shared PGconn.
class PostgresEmployeeRepository : public EmployeeRepository {
public:
    explicit PostgresEmployeeRepository(std::string conninfo)
        : conninfo_(std::move(conninfo)) {}
    std::vector<Employee> list() override;
    Employee create(const NewEmployee& employee) override;
    std::optional<Employee> update(int id, const EmployeeUpdate& patch,
        Timestamp revoked_at) override;
    Deactivation deactivate(int id, Timestamp revoked_at) override;
private:
    std::string conninfo_;
};
}  // namespace identity
