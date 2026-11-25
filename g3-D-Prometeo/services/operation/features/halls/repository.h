#pragma once
#include "domain.h"
#include <optional>
#include <vector>
namespace operation {
// Persistence port. It returns raw halls for the user; permission filtering is
// a pure domain rule so it can be tested without a database.
class Repository {
public:
    virtual ~Repository() = default;
    virtual bool healthy() = 0;
    virtual bool consume(const ValidatedProof& proof, Timestamp now) = 0;
    virtual std::vector<Hall> halls(int user_id) = 0;
    virtual std::optional<Layout> layout(int user_id, int hall_id) = 0;
    virtual Hall create_hall(const std::string& name) = 0;
    virtual std::optional<Hall> update_hall_hidden(int hall_id, bool hidden) = 0;
    virtual void assign_employee(int hall_id, int user_id) = 0;
    virtual void remove_employee(int hall_id, int user_id) = 0;
};
class PostgresRepository final : public Repository {
public:
    explicit PostgresRepository(std::string conninfo);
    bool healthy() override;
    bool consume(const ValidatedProof&, Timestamp) override;
    std::vector<Hall> halls(int user_id) override;
    std::optional<Layout> layout(int user_id, int hall_id) override;
    Hall create_hall(const std::string& name) override;
    std::optional<Hall> update_hall_hidden(int hall_id, bool hidden) override;
    void assign_employee(int hall_id, int user_id) override;
    void remove_employee(int hall_id, int user_id) override;
private:
    std::string conninfo_;
};
void require_verified_database(const std::string& conninfo);
}  // namespace operation
