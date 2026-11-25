#pragma once
#include "domain.h"
#include <optional>
#include <vector>
namespace operation {
struct TableUpdate {
    Table table;
    long long layout_version;
};
struct WallUpdate {
    Wall wall;
    long long layout_version;
};
// Persistence port. It returns raw halls for the user; permission filtering is
// a pure domain rule so it can be tested without a database.
class Repository {
public:
    virtual ~Repository() = default;
    virtual bool healthy() = 0;
    virtual bool consume(const ValidatedProof& proof, Timestamp now) = 0;
    virtual std::vector<Hall> halls(int user_id) = 0;
    virtual std::optional<Layout> layout(int user_id, int hall_id) = 0;
    // Hall visibility for one user, evaluated just before a layout command.
    virtual std::optional<Hall> hall_for_user(int user_id, int hall_id) = 0;
    virtual Hall create_hall(const std::string& name) = 0;
    virtual std::optional<Hall> update_hall_hidden(int hall_id, bool hidden) = 0;
    virtual void assign_employee(int hall_id, int user_id) = 0;
    virtual void remove_employee(int hall_id, int user_id) = 0;
    // Read-only assignments for one hall; nullopt means the hall does not
    // exist. Ids come ordered ascending and carry no identity data.
    virtual std::optional<std::vector<int>> employee_ids(int hall_id) = 0;
    virtual Table create_table(int hall_id, const TableDraft& draft) = 0;
    virtual void delete_table(int hall_id, int table_id) = 0;
    virtual Wall create_wall(int hall_id, const WallDraft& draft) = 0;
    virtual void delete_wall(int hall_id, int wall_id) = 0;
    virtual Group create_group(int hall_id, const std::string& visible_identifier) = 0;
    virtual void delete_group(int hall_id, int group_id) = 0;
    virtual void add_table_to_group(int hall_id, int group_id, int table_id) = 0;
    virtual void remove_table_from_group(int hall_id, int group_id, int table_id) = 0;
    virtual std::optional<TableUpdate> update_table_geometry(
        int hall_id, int table_id, const GeometryPatch& patch) = 0;
    virtual std::optional<WallUpdate> update_wall_geometry(
        int hall_id, int wall_id, const GeometryPatch& patch) = 0;
};
class PostgresRepository final : public Repository {
public:
    explicit PostgresRepository(std::string conninfo);
    bool healthy() override;
    bool consume(const ValidatedProof&, Timestamp) override;
    std::vector<Hall> halls(int user_id) override;
    std::optional<Layout> layout(int user_id, int hall_id) override;
    std::optional<Hall> hall_for_user(int user_id, int hall_id) override;
    Hall create_hall(const std::string& name) override;
    std::optional<Hall> update_hall_hidden(int hall_id, bool hidden) override;
    void assign_employee(int hall_id, int user_id) override;
    void remove_employee(int hall_id, int user_id) override;
    std::optional<std::vector<int>> employee_ids(int hall_id) override;
    Table create_table(int hall_id, const TableDraft& draft) override;
    void delete_table(int hall_id, int table_id) override;
    Wall create_wall(int hall_id, const WallDraft& draft) override;
    void delete_wall(int hall_id, int wall_id) override;
    Group create_group(int hall_id, const std::string& visible_identifier) override;
    void delete_group(int hall_id, int group_id) override;
    void add_table_to_group(int hall_id, int group_id, int table_id) override;
    void remove_table_from_group(int hall_id, int group_id, int table_id) override;
    std::optional<TableUpdate> update_table_geometry(
        int hall_id, int table_id, const GeometryPatch& patch) override;
    std::optional<WallUpdate> update_wall_geometry(
        int hall_id, int wall_id, const GeometryPatch& patch) override;
private:
    std::string conninfo_;
};
void require_verified_database(const std::string& conninfo);
}  // namespace operation
