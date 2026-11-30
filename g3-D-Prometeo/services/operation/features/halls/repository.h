#pragma once
#include "domain.h"
#include "../activities/domain.h"
#include <optional>
#include <functional>
#include <string>
#include <vector>
namespace operation {
// Result of a committed hall mutation. `effective` is false for an idempotent
// no-op, where no event may be published.
struct HallChange : Hall {
    HallChange(Hall value, long long layout, long long permissions, bool changed = true)
        : Hall(std::move(value)), layout_version(layout),
          permissions_version(permissions), effective(changed),
          orders_version(Hall::orders_version) {}
    long long layout_version;
    long long permissions_version;
    bool effective;
    long long orders_version;
};
struct EmployeeChange {
    bool effective;
    long long layout_version;
    long long permissions_version;
    long long orders_version = 1;
};
struct TableChange : Table {
    TableChange(Table value, long long layout, long long permissions, bool changed = true,
                long long orders = 1)
        : Table(std::move(value)), layout_version(layout),
          permissions_version(permissions), effective(changed), orders_version(orders) {}
    long long layout_version;
    long long permissions_version;
    bool effective;
    long long orders_version;
};
struct WallChange : Wall {
    WallChange(Wall value, long long layout, long long permissions, bool changed = true,
               long long orders = 1)
        : Wall(std::move(value)), layout_version(layout),
          permissions_version(permissions), effective(changed), orders_version(orders) {}
    long long layout_version;
    long long permissions_version;
    bool effective;
    long long orders_version;
};
struct GroupChange : Group {
    GroupChange(Group value, long long layout, long long permissions,
                long long orders = 1)
        : Group(std::move(value)), layout_version(layout),
          permissions_version(permissions), orders_version(orders) {}
    long long layout_version;
    long long permissions_version;
    long long orders_version;
};
struct EntityChange {
    int entity_id;
    long long layout_version;
    long long permissions_version;
    bool effective;
    long long orders_version = 1;
};
struct TableUpdate {
    Table table;
    long long layout_version;
    long long permissions_version;
    bool effective = true;
    // Geometry properties actually changed by this command, in canonical order.
    std::vector<std::string> changed;
    long long orders_version = 1;
};
struct WallUpdate {
    Wall wall;
    long long layout_version;
    long long permissions_version;
    bool effective = true;
    std::vector<std::string> changed;
    long long orders_version = 1;
};
// Persistence port. It returns raw halls for the user; permission filtering is
// a pure domain rule so it can be tested without a database. Every mutation
// returns the committed versions and entity needed to build an event after the
// transaction, or marks an idempotent no-op so nothing is published.
class Repository {
public:
    virtual ~Repository() = default;
    virtual bool healthy() = 0;
    virtual bool consume(const ValidatedProof& proof, Timestamp now) = 0;
    virtual std::vector<Hall> halls(int user_id) = 0;
    virtual std::optional<Layout> layout(int user_id, int hall_id) = 0;
    virtual std::optional<HallVersions> versions(int user_id, int hall_id) = 0;
    // Hall visibility for one user, evaluated just before a layout command.
    virtual std::optional<Hall> hall_for_user(int user_id, int hall_id) = 0;
    virtual HallChange create_hall(const std::string& name) = 0;
    virtual std::optional<HallChange> update_hall_hidden(int hall_id, bool hidden) = 0;
    virtual EmployeeChange assign_employee(int hall_id, int user_id) = 0;
    virtual EmployeeChange remove_employee(int hall_id, int user_id) = 0;
    // Read-only assignments for one hall; nullopt means the hall does not
    // exist. Ids come ordered ascending and carry no identity data.
    virtual std::optional<std::vector<int>> employee_ids(int hall_id) = 0;
    // Read-only global assignment projection grouped by user, both ascending.
    virtual std::vector<UserAssignments> employee_assignments() = 0;
    virtual TableChange create_table(int hall_id, const TableDraft& draft) = 0;
    virtual EntityChange delete_table(int hall_id, int table_id) = 0;
    virtual WallChange create_wall(int hall_id, const WallDraft& draft) = 0;
    virtual EntityChange delete_wall(int hall_id, int wall_id) = 0;
    virtual GroupChange create_group(int hall_id, const std::string& visible_identifier) = 0;
    virtual EntityChange delete_group(int hall_id, int group_id) = 0;
    virtual EntityChange add_table_to_group(int hall_id, int group_id, int table_id) = 0;
    virtual EntityChange remove_table_from_group(int hall_id, int group_id, int table_id) = 0;
    virtual std::optional<TableUpdate> update_table_geometry(
        int hall_id, int table_id, const GeometryPatch& patch) = 0;
    virtual std::optional<WallUpdate> update_wall_geometry(
        int hall_id, int wall_id, const GeometryPatch& patch) = 0;
    // Administrative activity log. Recording is best effort at the transport
    // layer: it runs after the mutation is committed and its failure cannot
    // change the mutation response. Reads are newest first by created_at, id.
    virtual void record_activity(const Activity& activity) = 0;
    virtual std::vector<Activity> activities(int limit) = 0;
};
class PostgresRepository final : public Repository {
public:
    // Optional observer after the hall/version read, for deterministic
    // concurrent snapshot tests; production leaves it empty.
    explicit PostgresRepository(std::string conninfo,
        std::function<void()> snapshot_read = {});
    bool healthy() override;
    bool consume(const ValidatedProof&, Timestamp) override;
    std::vector<Hall> halls(int user_id) override;
    std::optional<Layout> layout(int user_id, int hall_id) override;
    std::optional<HallVersions> versions(int user_id, int hall_id) override;
    std::optional<Hall> hall_for_user(int user_id, int hall_id) override;
    HallChange create_hall(const std::string& name) override;
    std::optional<HallChange> update_hall_hidden(int hall_id, bool hidden) override;
    EmployeeChange assign_employee(int hall_id, int user_id) override;
    EmployeeChange remove_employee(int hall_id, int user_id) override;
    std::optional<std::vector<int>> employee_ids(int hall_id) override;
    std::vector<UserAssignments> employee_assignments() override;
    TableChange create_table(int hall_id, const TableDraft& draft) override;
    EntityChange delete_table(int hall_id, int table_id) override;
    WallChange create_wall(int hall_id, const WallDraft& draft) override;
    EntityChange delete_wall(int hall_id, int wall_id) override;
    GroupChange create_group(int hall_id, const std::string& visible_identifier) override;
    EntityChange delete_group(int hall_id, int group_id) override;
    EntityChange add_table_to_group(int hall_id, int group_id, int table_id) override;
    EntityChange remove_table_from_group(int hall_id, int group_id, int table_id) override;
    std::optional<TableUpdate> update_table_geometry(
        int hall_id, int table_id, const GeometryPatch& patch) override;
    std::optional<WallUpdate> update_wall_geometry(
        int hall_id, int wall_id, const GeometryPatch& patch) override;
    void record_activity(const Activity& activity) override;
    std::vector<Activity> activities(int limit) override;
private:
    std::string conninfo_;
    std::function<void()> snapshot_read_;
};
void require_verified_database(const std::string& conninfo);
}  // namespace operation
