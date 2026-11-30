#include "features/halls/repository.h"
#include "features/halls/postgres.h"
#include "features/permissions/postgres_repository.h"
#include "features/orders/postgres.h"
#include "features/catalog/projection.h"
#include "features/auth/crypto.h"
#include <algorithm>
#include <atomic>
#include <chrono>
#include <cstdlib>
#include <future>
#include <iostream>
#include <thread>
using namespace operation;
namespace {
void check_at(bool condition, int line) {
    if (!condition) throw std::runtime_error("assertion failed at line " +
        std::to_string(line));
}
#define check(condition) check_at(condition, __LINE__)
template<class F> void rejects(F action, int status, const std::string& code) {
    try { action(); } catch (const AuthError& error) {
        check(error.status == status && error.what() == code); return;
    }
    throw std::runtime_error("accepted invalid request");
}
int insert(Database& db, const std::string& sql, const Params& params = {}) {
    auto result = db.query(sql + " RETURNING id", params);
    return integer(result, 0, 0);
}
bool listed(const std::vector<Hall>& halls, int id, bool hidden, bool assigned) {
    auto found = std::find_if(halls.begin(), halls.end(), [&](const Hall& hall) { return hall.id == id; });
    return found != halls.end() && found->hidden == hidden && found->assigned == assigned;
}
struct HallState {
    long long layout_version, permissions_version, orders_version;
    bool hidden;
    std::string updated_at;
};
HallState hall_state(Database& db, int id) {
    auto result = db.query("SELECT layout_version,permissions_version,"
        "(hidden_at IS NOT NULL),updated_at::text,orders_version "
        "FROM public.hall WHERE id=$1", {number(id)});
    check(PQntuples(result.get()) == 1);
    return {std::stoll(text(result, 0, 0)), std::stoll(text(result, 0, 1)),
        std::stoll(text(result, 0, 4)), boolean(result, 0, 2), text(result, 0, 3)};
}
bool assigned(Database& db, int hall_id, int user_id) {
    auto result = db.query("SELECT 1 FROM public.employee_halls "
        "WHERE hall_id=$1 AND user_id=$2", {number(hall_id), number(user_id)});
    return PQntuples(result.get()) == 1;
}
}  // namespace
int main() {
    const auto* conninfo = std::getenv("OPERATION_TEST_DATABASE_URL");
    if (!conninfo) { std::cout << "SKIP: isolated TLS PostgreSQL not configured\n"; return 77; }
    try {
        PostgresRepository repo(conninfo);
        check(repo.healthy());
        PostgresRepository wrong_host(std::string(conninfo) + " host=wrong.invalid hostaddr=127.0.0.1");
        check(!wrong_host.healthy());
        PostgresRepository missing_ca(std::string(conninfo) + " sslrootcert=/missing-ca.crt");
        check(!missing_ca.healthy());
        check(repo.halls(7).empty());
        Database db(conninfo);
        auto visible = insert(db, "INSERT INTO public.hall(name) VALUES('Comedor')");
        auto hidden = insert(db, "INSERT INTO public.hall(name,hidden_at) VALUES('Reservado',now())");
        auto other = insert(db, "INSERT INTO public.hall(name) VALUES('Terraza')");
        auto table = insert(db, "INSERT INTO public.hall_tables(hall_id,identifier,x,y,width,height,rotation) "
            "VALUES($1,'T1',1.5,2,80,60,45)", {number(visible)});
        auto second_table = insert(db, "INSERT INTO public.hall_tables(hall_id,identifier,x,y,width,height) "
            "VALUES($1,'T2',10,20,30,40)", {number(visible)});
        auto wall = insert(db, "INSERT INTO public.hall_walls(hall_id,x,y,width,height) "
            "VALUES($1,0,0,200,100)", {number(visible)});
        insert(db, "INSERT INTO public.table_groups(hall_id,visible_identifier) VALUES($1,'G1')", {number(visible)});
        auto empty_group = insert(db, "INSERT INTO public.table_groups(hall_id,visible_identifier) VALUES($1,'G2')",
            {number(visible)});
        db.query("INSERT INTO public.table_group_members(group_id,table_id) "
            "SELECT id,$1 FROM public.table_groups WHERE hall_id=$2 AND visible_identifier='G1'",
            {number(second_table), number(visible)});
        db.query("INSERT INTO public.employee_halls(user_id,hall_id) VALUES(7,$1),(7,$2)",
            {number(visible), number(hidden)});
        check(wall > 0 && empty_group > 0);

        auto halls = repo.halls(7);
        check(halls.size() == 3);
        check(halls[0].id == visible && halls[0].name == "Comedor" && !halls[0].hidden && halls[0].assigned);
        check(halls[1].id == hidden && halls[1].hidden && halls[1].assigned);
        check(halls[2].id == other && !halls[2].hidden && !halls[2].assigned);
        auto admin_halls = repo.halls(1);
        check(admin_halls.size() == 3 && !admin_halls[1].assigned);

        auto layout = repo.layout(7, visible);
        check(layout.has_value() && layout->hall.id == visible && layout->hall.assigned);
        check(layout->tables.size() == 2 && layout->tables[0].id == table && layout->tables[0].identifier == "T1");
        check(layout->tables[0].x == 1.5 && layout->tables[0].width == 80 && layout->tables[0].rotation == 45);
        check(layout->tables[1].rotation == 0);
        check(layout->walls.size() == 1 && layout->walls[0].width == 200);
        check(layout->groups.size() == 2 && layout->groups[0].visible_identifier == "G1");
        check(layout->groups[0].table_ids.size() == 1 && layout->groups[0].table_ids[0] == second_table);
        check(layout->groups[1].visible_identifier == "G2" && layout->groups[1].table_ids.empty());
        auto hidden_layout = repo.layout(1, hidden);
        check(hidden_layout.has_value() && hidden_layout->hall.hidden);
        check(!repo.layout(7, 9999999).has_value());

        // P4c: the authorization lookup reuses the hall summary and reports
        // per-user assignment independently of the stored hall row.
        auto visible_hall = repo.hall_for_user(7, visible);
        check(visible_hall.has_value() && visible_hall->id == visible &&
            !visible_hall->hidden && visible_hall->assigned);
        auto hidden_hall = repo.hall_for_user(7, hidden);
        check(hidden_hall.has_value() && hidden_hall->hidden && hidden_hall->assigned);
        auto unassigned_hall = repo.hall_for_user(7, other);
        check(unassigned_hall.has_value() && !unassigned_hall->hidden &&
            !unassigned_hall->assigned);
        auto admin_hall = repo.hall_for_user(1, hidden);
        check(admin_hall.has_value() && admin_hall->hidden && !admin_hall->assigned);
        check(!repo.hall_for_user(7, 9999999).has_value());

        // P5b-contract: permission lookup is assignment/hidden/versions only;
        // the identity role never exists in this database.
        PostgresPermissionRepository permissions(conninfo);
        auto visible_permission = permissions.lookup(7, visible);
        check(visible_permission.has_value() && visible_permission->assigned &&
            !visible_permission->hidden);
        auto visible_state = hall_state(db, visible);
        check(visible_permission->layout_version == visible_state.layout_version &&
            visible_permission->permissions_version == visible_state.permissions_version);
        auto hidden_permission = permissions.lookup(7, hidden);
        check(hidden_permission.has_value() && hidden_permission->assigned &&
            hidden_permission->hidden);
        auto unassigned_permission = permissions.lookup(7, other);
        check(unassigned_permission.has_value() && !unassigned_permission->assigned &&
            !unassigned_permission->hidden);
        auto admin_permission = permissions.lookup(1, visible);
        check(admin_permission.has_value() && !admin_permission->assigned);
        check(!permissions.lookup(7, 9999999).has_value());

        // P3-3a writes: real uniqueness, logical hiding, assignments and versions.
        auto created = repo.create_hall("P3-3a Sala");
        check(created.id > 0 && created.name == "P3-3a Sala" && !created.hidden && !created.assigned);
        check(created.layout_version == 1 && created.permissions_version == 1 && created.effective);
        auto state = hall_state(db, created.id);
        check(state.layout_version == 1 && state.permissions_version == 1 && !state.hidden);
        rejects([&] { repo.create_hall("P3-3a Sala"); }, 409, "HALL_EXISTS");
        auto concurrent_create = [&](const char* name) -> std::string {
            try { repo.create_hall(name); return "created"; }
            catch (const AuthError& error) { return error.what(); }
        };
        auto first_create = std::async(std::launch::async,
            [&] { return concurrent_create("P3-3a Concurrente"); });
        auto second_create = std::async(std::launch::async,
            [&] { return concurrent_create("P3-3a Concurrente"); });
        auto first_result = first_create.get(), second_result = second_create.get();
        check((first_result == "created") != (second_result == "created"));
        check(first_result == "HALL_EXISTS" || second_result == "HALL_EXISTS");

        auto hidden_update = repo.update_hall_hidden(created.id, true);
        check(hidden_update.has_value() && hidden_update->id == created.id && hidden_update->hidden);
        check(hidden_update->layout_version == 1 && hidden_update->permissions_version == 2 &&
            hidden_update->effective);
        state = hall_state(db, created.id);
        check(state.hidden && state.permissions_version == 2 && state.layout_version == 1);
        auto hidden_stamp = state.updated_at;
        auto unchanged = repo.update_hall_hidden(created.id, true);
        check(unchanged.has_value() && unchanged->hidden && !unchanged->effective);
        check(unchanged->layout_version == 1 && unchanged->permissions_version == 2);
        state = hall_state(db, created.id);
        check(state.permissions_version == 2 && state.updated_at == hidden_stamp);
        auto visible_update = repo.update_hall_hidden(created.id, false);
        check(visible_update.has_value() && !visible_update->hidden);
        state = hall_state(db, created.id);
        check(!state.hidden && state.permissions_version == 3 && state.updated_at != hidden_stamp);
        auto visible_stamp = state.updated_at;
        check(!repo.update_hall_hidden(9999999, true).has_value());

        check(!repo.hall_for_user(41, created.id)->assigned);
        auto assignment = repo.assign_employee(created.id, 41);
        check(assignment.effective && assignment.layout_version == 1 &&
            assignment.permissions_version == 4);
        check(assigned(db, created.id, 41));
        check(repo.hall_for_user(41, created.id)->assigned);
        state = hall_state(db, created.id);
        check(state.permissions_version == 4 && state.updated_at != visible_stamp);
        auto assigned_stamp = state.updated_at;
        auto repeated_assignment = repo.assign_employee(created.id, 41);
        check(!repeated_assignment.effective);
        state = hall_state(db, created.id);
        check(state.permissions_version == 4 && state.updated_at == assigned_stamp);
        auto first_assign = std::async(std::launch::async,
            [&] { repo.assign_employee(created.id, 42); });
        auto second_assign = std::async(std::launch::async,
            [&] { repo.assign_employee(created.id, 42); });
        first_assign.get(); second_assign.get();
        check(assigned(db, created.id, 42));
        state = hall_state(db, created.id);
        check(state.permissions_version == 5);
        rejects([&] { repo.assign_employee(9999999, 42); }, 404, "HALL_NOT_FOUND");

        auto removal = repo.remove_employee(created.id, 41);
        check(removal.effective && removal.permissions_version == 6);
        check(!assigned(db, created.id, 41));
        check(!repo.hall_for_user(41, created.id)->assigned);
        state = hall_state(db, created.id);
        check(state.permissions_version == 6 && state.updated_at != assigned_stamp);
        auto removed_stamp = state.updated_at;
        repo.remove_employee(created.id, 41);
        state = hall_state(db, created.id);
        check(state.permissions_version == 6 && state.updated_at == removed_stamp);
        rejects([&] { repo.remove_employee(9999999, 41); }, 404, "HALL_NOT_FOUND");

        // P3-5: assignments are read back ordered by user id, scoped to the
        // hall, and a missing hall is distinguishable from an empty list.
        auto assignment_list = repo.employee_ids(created.id);
        check(assignment_list.has_value() && *assignment_list == std::vector<int>{42});
        repo.assign_employee(created.id, 12);
        repo.assign_employee(created.id, 3);
        assignment_list = repo.employee_ids(created.id);
        check(assignment_list.has_value() &&
            *assignment_list == std::vector<int>({3, 12, 42}));
        repo.remove_employee(created.id, 12);
        assignment_list = repo.employee_ids(created.id);
        check(assignment_list.has_value() &&
            *assignment_list == std::vector<int>({3, 42}));
        auto empty_assignments = repo.employee_ids(other);
        check(empty_assignments.has_value() && empty_assignments->empty());
        check(!repo.employee_ids(9999999).has_value());

        // P8: global projection grouped by user and ordered ascending.
        auto assignments_projection = repo.employee_assignments();
        check(assignments_projection.size() == 3);
        check(assignments_projection[0].user_id == 3 &&
            assignments_projection[0].hall_ids == std::vector<int>{created.id});
        check(assignments_projection[1].user_id == 7 &&
            assignments_projection[1].hall_ids == std::vector<int>({visible, hidden}));
        check(assignments_projection[2].user_id == 42 &&
            assignments_projection[2].hall_ids == std::vector<int>{created.id});
        check(std::none_of(assignments_projection.begin(), assignments_projection.end(),
            [](const UserAssignments& row) { return row.user_id == 41 || row.hall_ids.empty(); }));

        // P3-3b: layout structure writes, strict hall scoping and versions.
        auto layout_hall = repo.create_hall("P3-3b Sala");
        auto empty_state = hall_state(db, layout_hall.id);
        check(empty_state.layout_version == 1 && empty_state.permissions_version == 1);
        auto first_table = repo.create_table(layout_hall.id, {"T1", 1.5, 2, 80, 60, 0});
        check(first_table.id > 0 && first_table.identifier == "T1");
        check(first_table.x == 1.5 && first_table.rotation == 0);
        check(first_table.layout_version == 2 && first_table.permissions_version == 1);
        auto table_state = hall_state(db, layout_hall.id);
        check(table_state.layout_version == 2 && table_state.permissions_version == 1);
        check(table_state.updated_at != empty_state.updated_at);
        auto table_stamp = table_state.updated_at;
        rejects([&] { repo.create_table(layout_hall.id, {"T1", 0, 0, 1, 1, 0}); },
            409, "TABLE_EXISTS");
        state = hall_state(db, layout_hall.id);
        check(state.layout_version == 2 && state.updated_at == table_stamp);
        auto second_layout_table = repo.create_table(layout_hall.id, {"T2", 0, 0, 10, 20, 45});
        check(second_layout_table.rotation == 45);
        auto foreign_table = repo.create_table(other, {"T1", 0, 0, 1, 1, 0});
        check(foreign_table.id > 0);
        rejects([&] { repo.create_table(9999999, {"T1", 0, 0, 1, 1, 0}); },
            404, "HALL_NOT_FOUND");

        auto first_wall = repo.create_wall(layout_hall.id, {0, 0, 200, 100, 0});
        check(first_wall.id > 0 && first_wall.width == 200 && first_wall.rotation == 0);
        rejects([&] { repo.create_wall(9999999, {0, 0, 1, 1, 0}); }, 404, "HALL_NOT_FOUND");

        auto first_group = repo.create_group(layout_hall.id, "G1");
        check(first_group.id > 0 && first_group.visible_identifier == "G1" &&
            first_group.table_ids.empty());
        rejects([&] { repo.create_group(layout_hall.id, "G1"); }, 409, "GROUP_EXISTS");
        rejects([&] { repo.create_group(9999999, "G1"); }, 404, "HALL_NOT_FOUND");
        auto second_group = repo.create_group(layout_hall.id, "G2");
        auto foreign_group = repo.create_group(other, "G1");
        check(foreign_group.id > 0);

        auto before_link = hall_state(db, layout_hall.id);
        repo.add_table_to_group(layout_hall.id, first_group.id, first_table.id);
        auto linked = hall_state(db, layout_hall.id);
        check(linked.layout_version == before_link.layout_version + 1);
        check(linked.permissions_version == 1 &&
            linked.updated_at != before_link.updated_at);
        auto linked_stamp = linked.updated_at;
        repo.add_table_to_group(layout_hall.id, first_group.id, first_table.id);
        linked = hall_state(db, layout_hall.id);
        check(linked.layout_version == before_link.layout_version + 1 &&
            linked.updated_at == linked_stamp);
        repo.add_table_to_group(layout_hall.id, second_group.id, second_layout_table.id);
        rejects([&] { repo.add_table_to_group(layout_hall.id, first_group.id, second_layout_table.id); },
            409, "RESOURCE_IN_USE");
        rejects([&] { repo.add_table_to_group(layout_hall.id, first_group.id, foreign_table.id); },
            404, "TABLE_NOT_FOUND");
        rejects([&] { repo.add_table_to_group(layout_hall.id, foreign_group.id, first_table.id); },
            404, "GROUP_NOT_FOUND");
        rejects([&] { repo.add_table_to_group(layout_hall.id, 9999999, first_table.id); },
            404, "GROUP_NOT_FOUND");
        rejects([&] { repo.add_table_to_group(layout_hall.id, first_group.id, 9999999); },
            404, "TABLE_NOT_FOUND");
        rejects([&] { repo.delete_table(layout_hall.id, first_table.id); },
            409, "RESOURCE_IN_USE");
        auto still_linked = db.query("SELECT 1 FROM public.table_group_members "
            "WHERE group_id=$1 AND table_id=$2", {number(first_group.id), number(first_table.id)});
        check(PQntuples(still_linked.get()) == 1);

        auto before_unlink = hall_state(db, layout_hall.id);
        repo.remove_table_from_group(layout_hall.id, first_group.id, first_table.id);
        auto unlinked = hall_state(db, layout_hall.id);
        check(unlinked.layout_version == before_unlink.layout_version + 1 &&
            unlinked.updated_at != before_unlink.updated_at);
        auto unlinked_stamp = unlinked.updated_at;
        repo.remove_table_from_group(layout_hall.id, first_group.id, first_table.id);
        unlinked = hall_state(db, layout_hall.id);
        check(unlinked.layout_version == before_unlink.layout_version + 1 &&
            unlinked.updated_at == unlinked_stamp);
        repo.remove_table_from_group(layout_hall.id, first_group.id, foreign_table.id);
        check(hall_state(db, layout_hall.id).layout_version ==
            before_unlink.layout_version + 1);
        rejects([&] { repo.remove_table_from_group(layout_hall.id, 9999999, first_table.id); },
            404, "GROUP_NOT_FOUND");

        auto before_delete = hall_state(db, layout_hall.id);
        repo.delete_table(layout_hall.id, first_table.id);
        auto deleted = hall_state(db, layout_hall.id);
        check(deleted.layout_version == before_delete.layout_version + 1 &&
            deleted.permissions_version == 1 && deleted.updated_at != before_delete.updated_at);
        rejects([&] { repo.delete_table(layout_hall.id, first_table.id); },
            404, "TABLE_NOT_FOUND");
        rejects([&] { repo.delete_table(other, second_layout_table.id); }, 404, "TABLE_NOT_FOUND");
        rejects([&] { repo.delete_table(layout_hall.id, foreign_table.id); }, 404, "TABLE_NOT_FOUND");
        rejects([&] { repo.delete_table(9999999, first_table.id); }, 404, "HALL_NOT_FOUND");
        auto scoped_layout = repo.layout(1, layout_hall.id);
        check(scoped_layout.has_value() && scoped_layout->tables.size() == 1);
        check(scoped_layout->tables[0].id == second_layout_table.id);

        // Deleting a group removes its links in the same transaction.
        auto before_group_delete = hall_state(db, layout_hall.id);
        repo.delete_group(layout_hall.id, second_group.id);
        auto group_deleted = hall_state(db, layout_hall.id);
        check(group_deleted.layout_version == before_group_delete.layout_version + 1 &&
            group_deleted.permissions_version == 1 &&
            group_deleted.updated_at != before_group_delete.updated_at);
        auto members = db.query("SELECT 1 FROM public.table_group_members WHERE group_id=$1",
            {number(second_group.id)});
        check(PQntuples(members.get()) == 0);
        rejects([&] { repo.delete_group(layout_hall.id, second_group.id); },
            404, "GROUP_NOT_FOUND");
        rejects([&] { repo.delete_group(layout_hall.id, foreign_group.id); },
            404, "GROUP_NOT_FOUND");
        rejects([&] { repo.delete_group(9999999, first_group.id); }, 404, "HALL_NOT_FOUND");
        repo.delete_table(layout_hall.id, second_layout_table.id);

        auto before_wall_delete = hall_state(db, layout_hall.id);
        repo.delete_wall(layout_hall.id, first_wall.id);
        auto wall_deleted = hall_state(db, layout_hall.id);
        check(wall_deleted.layout_version == before_wall_delete.layout_version + 1 &&
            wall_deleted.permissions_version == 1 &&
            wall_deleted.updated_at != before_wall_delete.updated_at);
        rejects([&] { repo.delete_wall(layout_hall.id, first_wall.id); }, 404, "WALL_NOT_FOUND");
        rejects([&] { repo.delete_wall(other, first_wall.id); }, 404, "WALL_NOT_FOUND");
        rejects([&] { repo.delete_wall(9999999, first_wall.id); }, 404, "HALL_NOT_FOUND");
        check(hall_state(db, layout_hall.id).permissions_version == 1);

        // Concurrent writes must still keep uniqueness and one effective link.
        auto concurrent_table = [&](const char* identifier) -> std::string {
            try { repo.create_table(layout_hall.id, {identifier, 0, 0, 1, 1, 0}); return "created"; }
            catch (const AuthError& error) { return error.what(); }
        };
        auto first_table_create = std::async(std::launch::async,
            [&] { return concurrent_table("TC"); });
        auto second_table_create = std::async(std::launch::async,
            [&] { return concurrent_table("TC"); });
        auto first_table_result = first_table_create.get(), second_table_result = second_table_create.get();
        check((first_table_result == "created") != (second_table_result == "created"));
        check(first_table_result == "TABLE_EXISTS" || second_table_result == "TABLE_EXISTS");
        auto concurrent_table_id = db.query("SELECT id FROM public.hall_tables "
            "WHERE hall_id=$1 AND identifier='TC'", {number(layout_hall.id)});
        check(PQntuples(concurrent_table_id.get()) == 1);
        auto concurrent_table_value = integer(concurrent_table_id, 0, 0);
        auto concurrent_group = repo.create_group(layout_hall.id, "GC");
        auto before_concurrent_links = hall_state(db, layout_hall.id);
        auto add_link = [&] { repo.add_table_to_group(layout_hall.id, concurrent_group.id,
            concurrent_table_value); };
        auto first_link = std::async(std::launch::async, add_link);
        auto second_link = std::async(std::launch::async, add_link);
        first_link.get(); second_link.get();
        auto after_concurrent_links = hall_state(db, layout_hall.id);
        check(after_concurrent_links.layout_version ==
            before_concurrent_links.layout_version + 1);
        auto concurrent_members = db.query("SELECT 1 FROM public.table_group_members "
            "WHERE group_id=$1 AND table_id=$2", {number(concurrent_group.id),
            number(concurrent_table_value)});
        check(PQntuples(concurrent_members.get()) == 1);

        // P4a: partial geometry commands, hall-scoped locking and one atomic
        // layout_version increment per effective PATCH.
        auto geometry_hall = repo.create_hall("P4a Sala");
        auto geometry_other = repo.create_hall("P4a Otra");
        auto geometry_table = repo.create_table(geometry_hall.id, {"GT", 1, 2, 10, 20, 0});
        auto geometry_wall = repo.create_wall(geometry_hall.id, {0, 0, 100, 50, 0});
        auto other_geometry_table = repo.create_table(geometry_other.id, {"OT", 1, 2, 3, 4, 0});
        auto other_geometry_wall = repo.create_wall(geometry_other.id, {0, 0, 5, 5, 0});
        auto geometry_base = hall_state(db, geometry_hall.id);

        auto single = repo.update_table_geometry(geometry_hall.id, geometry_table.id, {.x = 5});
        check(single.has_value() && single->table.id == geometry_table.id);
        check(single->table.x == 5 && single->table.y == 2 && single->table.width == 10);
        check(single->table.height == 20 && single->table.rotation == 0);
        check(single->layout_version == geometry_base.layout_version + 1);
        check(single->effective && single->changed == std::vector<std::string>{"x"});
        auto after_single = hall_state(db, geometry_hall.id);
        check(after_single.layout_version == geometry_base.layout_version + 1 &&
            after_single.permissions_version == geometry_base.permissions_version &&
            after_single.updated_at != geometry_base.updated_at);
        auto single_stamp = after_single.updated_at;

        auto multi = repo.update_table_geometry(geometry_hall.id, geometry_table.id,
            {.y = 7, .rotation = 90});
        check(multi.has_value() && multi->table.x == 5 && multi->table.y == 7);
        check(multi->table.width == 10 && multi->table.height == 20);
        check(multi->table.rotation == 90);
        check(multi->layout_version == geometry_base.layout_version + 2);
        auto after_multi = hall_state(db, geometry_hall.id);
        check(after_multi.layout_version == geometry_base.layout_version + 2 &&
            after_multi.permissions_version == geometry_base.permissions_version &&
            after_multi.updated_at != single_stamp);
        auto multi_stamp = after_multi.updated_at;

        auto geometry_unchanged = repo.update_table_geometry(geometry_hall.id, geometry_table.id,
            {.x = 5, .version = 1});
        check(geometry_unchanged.has_value() && geometry_unchanged->table.x == 5);
        check(geometry_unchanged->layout_version == geometry_base.layout_version + 2);
        check(!geometry_unchanged->effective && geometry_unchanged->changed.empty());
        auto after_unchanged = hall_state(db, geometry_hall.id);
        check(after_unchanged.layout_version == geometry_base.layout_version + 2 &&
            after_unchanged.updated_at == multi_stamp);

        auto wall_update = repo.update_wall_geometry(geometry_hall.id, geometry_wall.id,
            {.width = 250, .rotation = 359.5});
        check(wall_update.has_value() && wall_update->wall.id == geometry_wall.id);
        check(wall_update->effective &&
            wall_update->changed == std::vector<std::string>({"width", "rotation"}));
        check(wall_update->wall.x == 0 && wall_update->wall.y == 0);
        check(wall_update->wall.width == 250 && wall_update->wall.height == 50);
        check(wall_update->wall.rotation == 359.5);
        check(wall_update->layout_version == geometry_base.layout_version + 3);
        auto after_wall = hall_state(db, geometry_hall.id);
        check(after_wall.layout_version == geometry_base.layout_version + 3 &&
            after_wall.permissions_version == geometry_base.permissions_version);
        auto wall_stamp = after_wall.updated_at;
        auto wall_noop = repo.update_wall_geometry(geometry_hall.id, geometry_wall.id,
            {.rotation = 359.5});
        check(wall_noop.has_value() &&
            wall_noop->layout_version == geometry_base.layout_version + 3);
        check(hall_state(db, geometry_hall.id).updated_at == wall_stamp);

        rejects([&] { repo.update_table_geometry(geometry_other.id, geometry_table.id,
            {.x = 9}); }, 404, "TABLE_NOT_FOUND");
        rejects([&] { repo.update_table_geometry(geometry_hall.id, other_geometry_table.id,
            {.x = 9}); }, 404, "TABLE_NOT_FOUND");
        rejects([&] { repo.update_table_geometry(9999999, geometry_table.id,
            {.x = 9}); }, 404, "HALL_NOT_FOUND");
        rejects([&] { repo.update_wall_geometry(geometry_other.id, geometry_wall.id,
            {.x = 9}); }, 404, "WALL_NOT_FOUND");
        rejects([&] { repo.update_wall_geometry(geometry_hall.id, other_geometry_wall.id,
            {.x = 9}); }, 404, "WALL_NOT_FOUND");
        rejects([&] { repo.update_wall_geometry(9999999, geometry_wall.id,
            {.x = 9}); }, 404, "HALL_NOT_FOUND");
        auto scoped = repo.layout(1, geometry_hall.id);
        check(scoped.has_value() && scoped->tables.size() == 1);
        check(scoped->tables[0].x == 5 && scoped->walls[0].x == 0);

        // Two concurrent PATCHes to one hall are serialized by the hall row;
        // neither update is lost and the version increments exactly twice.
        auto concurrent_geometry_table = repo.create_table(geometry_hall.id,
            {"GT2", 0, 0, 1, 1, 0});
        auto concurrent_base = hall_state(db, geometry_hall.id);
        auto patch_first = std::async(std::launch::async, [&] {
            return repo.update_table_geometry(geometry_hall.id, geometry_table.id,
                {.x = 11});
        });
        auto patch_second = std::async(std::launch::async, [&] {
            return repo.update_table_geometry(geometry_hall.id, concurrent_geometry_table.id,
                {.y = 22});
        });
        auto first_patch = patch_first.get(), second_patch = patch_second.get();
        check(first_patch.has_value() && second_patch.has_value());
        auto concurrent_after = hall_state(db, geometry_hall.id);
        check(concurrent_after.layout_version == concurrent_base.layout_version + 2);
        auto concurrent_layout = repo.layout(1, geometry_hall.id);
        check(concurrent_layout.has_value() && concurrent_layout->tables.size() == 2);
        check(concurrent_layout->tables[0].x == 11 &&
            concurrent_layout->tables[1].y == 22);

        // Same field: whichever transaction runs last wins, both count once.
        auto same_field_base = hall_state(db, geometry_hall.id);
        auto first_value = std::async(std::launch::async, [&] {
            return repo.update_table_geometry(geometry_hall.id, geometry_table.id,
                {.width = 40});
        });
        auto second_value = std::async(std::launch::async, [&] {
            return repo.update_table_geometry(geometry_hall.id, geometry_table.id,
                {.width = 80});
        });
        auto first_same = first_value.get(), second_same = second_value.get();
        check(first_same.has_value() && second_same.has_value());
        check(hall_state(db, geometry_hall.id).layout_version ==
            same_field_base.layout_version + 2);
        auto same_field_layout = repo.layout(1, geometry_hall.id);
        check(same_field_layout.has_value());
        auto same_width = same_field_layout->tables[0].width;
        check(same_width == 40 || same_width == 80);

        // A lock held on one hall must not block a PATCH to another hall.
        auto other_base = hall_state(db, geometry_other.id);
        Database blocker(conninfo);
        blocker.query("BEGIN");
        blocker.query("SELECT id FROM public.hall WHERE id=$1 FOR UPDATE",
            {number(geometry_hall.id)});
        auto blocked_patch = std::async(std::launch::async, [&] {
            return repo.update_table_geometry(geometry_hall.id, geometry_table.id,
                {.height = 12});
        });
        auto independent_patch = std::async(std::launch::async, [&] {
            return repo.update_table_geometry(geometry_other.id, other_geometry_table.id,
                {.width = 33});
        });
        bool independent_done = independent_patch.wait_for(std::chrono::milliseconds(2000)) ==
            std::future_status::ready;
        blocker.query("ROLLBACK");
        auto independent_result = independent_patch.get();
        auto blocked_result = blocked_patch.get();
        check(independent_done);
        check(independent_result.has_value() && independent_result->table.width == 33);
        check(blocked_result.has_value() && blocked_result->table.height == 12);
        check(hall_state(db, geometry_other.id).layout_version ==
            other_base.layout_version + 1);

        // P4b: every hall mutation takes the hall row lock first. A DELETE
        // blocked on a table row must already hold its hall lock, which is the
        // ordering that prevents the 40P01 cycle against geometry PATCHes.
        auto ordered_hall = repo.create_hall("P4b Lock Sala");
        auto ordered_table = repo.create_table(ordered_hall.id, {"LT", 0, 0, 10, 10, 0});
        auto ordered_base = hall_state(db, ordered_hall.id);
        Database table_blocker(conninfo);
        table_blocker.query("BEGIN");
        table_blocker.query("SELECT id FROM public.hall_tables WHERE id=$1 FOR UPDATE",
            {number(ordered_table.id)});
        auto blocked_delete = std::async(std::launch::async, [&] {
            try {
                repo.delete_table(ordered_hall.id, ordered_table.id);
                return std::string("deleted");
            } catch (const AuthError& error) { return std::string(error.what()); }
        });
        Database observer(conninfo);
        bool holds_hall_while_waiting = false;
        auto deadline = std::chrono::steady_clock::now() + std::chrono::seconds(2);
        while (std::chrono::steady_clock::now() < deadline) {
            auto waiting = observer.query(
                "SELECT EXISTS(SELECT 1 FROM pg_stat_activity a "
                "JOIN pg_locks h ON h.pid=a.pid AND h.granted "
                "AND h.locktype='relation' AND h.relation='public.hall'::regclass "
                "WHERE a.pid <> pg_backend_pid() AND a.wait_event_type='Lock' "
                "AND a.query LIKE 'DELETE FROM public.hall_tables%')");
            if (text(waiting, 0, 0) == "t") {
                holds_hall_while_waiting = true;
                break;
            }
            std::this_thread::yield();
        }
        table_blocker.query("ROLLBACK");
        auto ordered_delete_result = blocked_delete.get();
        check(holds_hall_while_waiting);
        check(ordered_delete_result == "deleted");
        check(hall_state(db, ordered_hall.id).layout_version ==
            ordered_base.layout_version + 1);

        // Concurrent geometry PATCH and DELETE on the same table: both orders
        // are valid, but a deadlock/503 or a lost version is not.
        auto race_hall = repo.create_hall("P4b Race Sala");
        auto race_table = repo.create_table(race_hall.id, {"RT", 1, 2, 10, 20, 0});
        auto race_base = hall_state(db, race_hall.id);
        std::atomic<int> race_ready{0};
        auto race_delete = std::async(std::launch::async, [&] {
            ++race_ready;
            while (race_ready.load() < 2) std::this_thread::yield();
            try {
                repo.delete_table(race_hall.id, race_table.id);
                return std::string("deleted");
            } catch (const AuthError& error) { return std::string(error.what()); }
        });
        auto race_patch = std::async(std::launch::async, [&] {
            ++race_ready;
            while (race_ready.load() < 2) std::this_thread::yield();
            try {
                auto updated = repo.update_table_geometry(race_hall.id, race_table.id,
                    {.x = 9});
                return updated ? std::string("patched") : std::string("missing");
            } catch (const AuthError& error) { return std::string(error.what()); }
        });
        auto delete_outcome = race_delete.get(), patch_outcome = race_patch.get();
        check(delete_outcome == "deleted");
        check(patch_outcome == "patched" || patch_outcome == "TABLE_NOT_FOUND");
        auto race_after = hall_state(db, race_hall.id);
        long long expected_versions = race_base.layout_version + 1 +
            (patch_outcome == "patched" ? 1 : 0);
        check(race_after.layout_version == expected_versions);
        check(race_after.permissions_version == race_base.permissions_version);
        auto race_rows = db.query("SELECT count(*) FROM public.hall_tables WHERE id=$1",
            {number(race_table.id)});
        check(text(race_rows, 0, 0) == "0");

        // Concurrent geometry PATCH and table creation on one hall: the hall
        // lock serializes both, so both effects and both increments survive.
        auto create_hall = repo.create_hall("P4b Create Sala");
        auto create_existing = repo.create_table(create_hall.id, {"CE", 1, 2, 3, 4, 0});
        auto create_base = hall_state(db, create_hall.id);
        std::atomic<int> create_ready{0};
        auto create_new = std::async(std::launch::async, [&] {
            ++create_ready;
            while (create_ready.load() < 2) std::this_thread::yield();
            try {
                repo.create_table(create_hall.id, {"CN", 5, 6, 7, 8, 0});
                return std::string("created");
            } catch (const AuthError& error) { return std::string(error.what()); }
        });
        auto create_patch = std::async(std::launch::async, [&] {
            ++create_ready;
            while (create_ready.load() < 2) std::this_thread::yield();
            try {
                auto updated = repo.update_table_geometry(create_hall.id,
                    create_existing.id, {.x = 42});
                return updated ? std::string("patched") : std::string("missing");
            } catch (const AuthError& error) { return std::string(error.what()); }
        });
        auto create_outcome = create_new.get(), create_patch_outcome = create_patch.get();
        check(create_outcome == "created");
        check(create_patch_outcome == "patched");
        auto create_after = hall_state(db, create_hall.id);
        check(create_after.layout_version == create_base.layout_version + 2);
        check(create_after.permissions_version == create_base.permissions_version);
        auto created_layout = repo.layout(1, create_hall.id);
        check(created_layout.has_value() && created_layout->tables.size() == 2);
        check(created_layout->tables[0].x == 42);

        // Orders v1: occupation, status derivation, items, transfer, close,
        // one orders_version increment per effective command and snapshots.
        PostgresOrders order_repo(conninfo);
        PostgresCatalogProjection projection(conninfo);
        auto order_hall = repo.create_hall("Orders Sala");
        auto order_table = repo.create_table(order_hall.id, {"OT1", 0, 0, 80, 80, 0});
        auto order_table_two = repo.create_table(order_hall.id, {"OT2", 0, 0, 80, 80, 0});
        projection.upsert({900001, "Café", 3500, true, 1, 2, {order_hall.id}, {}});
        projection.upsert({900002, "Agua", 1000, false, 1, 2, {order_hall.id}, {}});
        projection.upsert({900003, "Té", 2000, true, 1, 2, {other}, {}});
        auto order_base = hall_state(db, order_hall.id);
        check(order_base.orders_version == 1);

        auto first_order = order_repo.create_table_order(order_hall.id, order_table.id, 7);
        check(first_order.effective && first_order.created);
        check(first_order.order.table_id == order_table.id && !first_order.order.external);
        check(first_order.order.status == OrderStatus::Waiting);
        check(first_order.order.opened_by == 7);
        check(first_order.orders_version == 2);
        check(hall_state(db, order_hall.id).orders_version == 2);
        auto reopened = order_repo.create_table_order(order_hall.id, order_table.id, 9);
        check(!reopened.effective && !reopened.created &&
            reopened.order.id == first_order.order.id);
        check(reopened.orders_version == 2 &&
            hall_state(db, order_hall.id).orders_version == 2);
        rejects([&] { order_repo.create_table_order(order_hall.id, 9999999, 7); },
            404, "TABLE_NOT_FOUND");
        rejects([&] { order_repo.create_table_order(9999999, order_table.id, 7); },
            404, "HALL_NOT_FOUND");

        auto with_item = order_repo.add_item(first_order.order.id, 900001, 2);
        check(with_item.order.status == OrderStatus::Waiting);
        check(with_item.order.items.size() == 1 &&
            with_item.order.items[0].product_name == "Café" &&
            with_item.order.items[0].unit_value == 3500 &&
            with_item.order.items[0].quantity == 2);
        check(order_total(with_item.order) == 7000 && with_item.orders_version == 3);
        rejects([&] { order_repo.add_item(first_order.order.id, 900002, 1); },
            422, "PRODUCT_UNAVAILABLE");
        rejects([&] { order_repo.add_item(first_order.order.id, 900003, 1); },
            422, "PRODUCT_UNAVAILABLE");
        check(hall_state(db, order_hall.id).orders_version == 3);
        auto item_id = with_item.order.items[0].id;
        auto updated = order_repo.update_item_quantity(first_order.order.id, item_id, 3);
        check(updated.order.items[0].quantity == 3 && updated.orders_version == 4);
        auto same = order_repo.update_item_quantity(first_order.order.id, item_id, 3);
        check(!same.effective && same.orders_version == 4);
        auto delivered = order_repo.deliver(first_order.order.id, item_id, 1);
        check(delivered.order.status == OrderStatus::Waiting &&
            delivered.order.items[0].delivered_quantity == 1 &&
            delivered.orders_version == 5);
        rejects([&] { order_repo.deliver(first_order.order.id, item_id, 3); },
            422, "INVALID_DELIVERY");
        rejects([&] { order_repo.remove_item(first_order.order.id, item_id); },
            409, "ITEM_ALREADY_DELIVERED");
        auto eating = order_repo.deliver_all(first_order.order.id);
        check(eating.effective && eating.order.status == OrderStatus::Eating &&
            eating.orders_version == 6);
        auto no_delivery = order_repo.deliver_all(first_order.order.id);
        check(!no_delivery.effective && no_delivery.orders_version == 6);
        auto second_line = order_repo.add_item(first_order.order.id, 900001, 1);
        check(second_line.order.status == OrderStatus::Waiting &&
            second_line.orders_version == 7);
        auto removed = order_repo.remove_item(first_order.order.id,
            second_line.order.items.back().id);
        check(removed.effective && removed.order.status == OrderStatus::Eating &&
            removed.orders_version == 8);
        rejects([&] { order_repo.remove_item(first_order.order.id, 9999999); },
            404, "ITEM_NOT_FOUND");

        auto transferred = order_repo.transfer(first_order.order.id, order_table_two.id);
        check(transferred.effective && transferred.order.table_id == order_table_two.id &&
            transferred.orders_version == 9);
        auto same_transfer = order_repo.transfer(first_order.order.id, order_table_two.id);
        check(!same_transfer.effective && same_transfer.orders_version == 9);
        auto occupying = order_repo.create_table_order(order_hall.id, order_table.id, 7);
        check(occupying.effective && occupying.created &&
            occupying.orders_version == 10);
        rejects([&] { order_repo.transfer(occupying.order.id, order_table_two.id); },
            409, "TABLE_OCCUPIED");
        rejects([&] { order_repo.transfer(first_order.order.id, 9999999); },
            404, "TABLE_NOT_FOUND");

        auto closed = order_repo.close(first_order.order.id, 9, CloseCommand{"cash"});
        check(closed.effective && closed.order.status == OrderStatus::Closed &&
            closed.order.closed_at.has_value() && closed.order.closed_by == 9 &&
            closed.order.payment_method == "cash" && closed.orders_version == 11);
        auto close_again = order_repo.close(first_order.order.id, 9, CloseCommand{"card"});
        check(!close_again.effective && close_again.orders_version == 11);
        check(close_again.order.payment_method == "cash");
        rejects([&] { order_repo.add_item(first_order.order.id, 900001, 1); },
            409, "ORDER_CLOSED");
        auto freed = order_repo.create_table_order(order_hall.id, order_table_two.id, 7);
        check(freed.effective && freed.created && freed.orders_version == 12);

        auto snapshot = order_repo.orders_snapshot(7, order_hall.id);
        check(snapshot.has_value() && snapshot->hall.id == order_hall.id &&
            snapshot->orders_version == 12);
        check(snapshot->orders.size() == 2);
        check(snapshot->orders[0].id == occupying.order.id ||
            snapshot->orders[1].id == occupying.order.id);
        auto products = order_repo.products_for_hall(7, order_hall.id);
        check(products.has_value() && products->products.size() == 1 &&
            products->products[0].id == 900001);
        auto single_order = order_repo.order_with_hall(7, first_order.order.id);
        check(single_order.has_value() &&
            single_order->order.status == OrderStatus::Closed &&
            single_order->order.id == first_order.order.id);
        check(!order_repo.order_with_hall(7, 9999999).has_value());
        check(hall_state(db, order_hall.id).orders_version == 12);

        // Two concurrent creations on the same free table never create two
        // orders: the hall lock serializes them and the loser reuses the order.
        auto order_race_hall = repo.create_hall("Orders Race");
        auto order_race_table = repo.create_table(order_race_hall.id,
            {"ORT", 0, 0, 1, 1, 0});
        std::atomic<int> order_ready{0};
        auto create_first = std::async(std::launch::async, [&] {
            ++order_ready;
            while (order_ready.load() < 2) std::this_thread::yield();
            return order_repo.create_table_order(order_race_hall.id,
                order_race_table.id, 7);
        });
        auto create_second = std::async(std::launch::async, [&] {
            ++order_ready;
            while (order_ready.load() < 2) std::this_thread::yield();
            return order_repo.create_table_order(order_race_hall.id,
                order_race_table.id, 7);
        });
        auto race_first = create_first.get(), race_second = create_second.get();
        check(race_first.order.id == race_second.order.id);
        check(race_first.created != race_second.created);
        check(hall_state(db, order_race_hall.id).orders_version == 2);
        auto race_orders = db.query("SELECT count(*) FROM public.orders "
            "WHERE hall_id=$1 AND closed_at IS NULL",
            {number(order_race_hall.id)});
        check(text(race_orders, 0, 0) == "1");

        // Orders v1.1: partial payments, exact close, table release, history
        // and concurrent payments that never exceed the total.
        auto pay_hall = repo.create_hall("Orders Payments");
        auto pay_table = repo.create_table(pay_hall.id, {"PT1", 0, 0, 80, 80, 0});
        auto pay_table_two = repo.create_table(pay_hall.id, {"PT2", 0, 0, 80, 80, 0});
        projection.upsert({910001, "Café", 3000, true, 1, 2, {pay_hall.id}, {}});
        auto pay_base = hall_state(db, pay_hall.id);
        check(pay_base.orders_version == 1);

        auto pay_order = order_repo.create_table_order(pay_hall.id, pay_table.id, 7);
        check(pay_order.effective && pay_order.created &&
            pay_order.orders_version == 2);
        auto pay_lines = order_repo.add_item(pay_order.order.id, 910001, 2);
        check(order_total(pay_lines.order) == 6000 &&
            order_total_paid(pay_lines.order) == 0 &&
            order_remaining(pay_lines.order) == 6000 &&
            pay_lines.orders_version == 3);
        rejects([&] { order_repo.pay(pay_order.order.id, PaymentCommand{"cash", 0}, 7); },
            422, "VALIDATION_ERROR");

        auto partial = order_repo.pay(pay_order.order.id, PaymentCommand{"cash", 2000}, 7);
        check(partial.effective && partial.orders_version == 4);
        check(partial.order.payments.size() == 1 &&
            partial.order.payments[0].method == "cash" &&
            partial.order.payments[0].amount == 2000 &&
            partial.order.payments[0].created_by == 7 &&
            !partial.order.payments[0].created_at.empty());
        check(order_total_paid(partial.order) == 2000 &&
            order_remaining(partial.order) == 4000);
        check(partial.order.status == OrderStatus::Waiting &&
            !partial.order.closed_at.has_value());
        auto partial_snapshot = order_repo.orders_snapshot(7, pay_hall.id);
        check(partial_snapshot.has_value() && partial_snapshot->orders.size() == 1 &&
            partial_snapshot->orders[0].payments.size() == 1 &&
            order_remaining(partial_snapshot->orders[0]) == 4000);
        rejects([&] { order_repo.pay(pay_order.order.id, PaymentCommand{"cash", 4001}, 7); },
            422, "PAYMENT_EXCEEDS_TOTAL");
        check(hall_state(db, pay_hall.id).orders_version == 4);

        auto exact = order_repo.close(pay_order.order.id, 9, CloseCommand{"card"});
        check(exact.effective && exact.orders_version == 5);
        check(exact.order.status == OrderStatus::Closed &&
            exact.order.closed_by == 9 && exact.order.payment_method == "card" &&
            exact.order.closed_at.has_value());
        check(exact.order.payments.size() == 2 &&
            exact.order.payments[1].method == "card" &&
            exact.order.payments[1].amount == 4000 &&
            exact.order.payments[1].created_by == 9);
        check(order_total_paid(exact.order) == 6000 &&
            order_remaining(exact.order) == 0);
        rejects([&] { order_repo.pay(pay_order.order.id, PaymentCommand{"cash", 1}, 7); },
            409, "ORDER_CLOSED");
        auto payment_close_again = order_repo.close(pay_order.order.id, 7, CloseCommand{"cash"});
        check(!payment_close_again.effective &&
            payment_close_again.orders_version == 5 &&
            payment_close_again.order.payment_method == "card");
        auto freed_table = order_repo.create_table_order(pay_hall.id,
            pay_table.id, 7);
        check(freed_table.effective && freed_table.created &&
            freed_table.order.id != pay_order.order.id &&
            freed_table.orders_version == 6);

        // History is scoped to the hall, newest first, and carries payments.
        for (const char* customer : {"A", "B", "C"}) {
            auto history_order = order_repo.create_external_order(pay_hall.id,
                customer, 7);
            order_repo.add_item(history_order.order.id, 910001, 1);
            auto history_closed = order_repo.close(history_order.order.id, 7, CloseCommand{"cash"});
            check(history_closed.effective &&
                history_closed.order.status == OrderStatus::Closed &&
                order_remaining(history_closed.order) == 0 &&
                history_closed.order.payments.size() == 1);
        }
        auto history = order_repo.order_history(7, pay_hall.id, OrderStatus::Closed, 50);
        check(history.has_value() && history->hall.id == pay_hall.id);
        check(history->orders.size() == 4);
        for (std::size_t index = 0; index < history->orders.size(); ++index) {
            check(history->orders[index].status == OrderStatus::Closed);
            check(order_remaining(history->orders[index]) == 0);
            check(!history->orders[index].payments.empty());
            if (index == 0) continue;
            const auto& newer = history->orders[index - 1];
            const auto& older = history->orders[index];
            check(newer.closed_at.has_value() && older.closed_at.has_value());
            check(*newer.closed_at > *older.closed_at ||
                (*newer.closed_at == *older.closed_at && newer.id > older.id));
        }
        auto limited_history = order_repo.order_history(7, pay_hall.id, OrderStatus::Closed, 2);
        check(limited_history.has_value() && limited_history->orders.size() == 2 &&
            limited_history->orders[0].id == history->orders[0].id &&
            limited_history->orders[1].id == history->orders[1].id);
        check(!order_repo.order_history(7, 9999999, OrderStatus::Closed, 50).has_value());

        // Two concurrent payments of 4000 on a 6000 order: one is accepted and
        // the other is rejected, so the sum never exceeds the total and only
        // one orders_version increment happens.
        auto payment_race_order = order_repo.create_table_order(pay_hall.id,
            pay_table_two.id, 7);
        auto payment_race_lines = order_repo.add_item(payment_race_order.order.id,
            910001, 2);
        auto payment_race_version = payment_race_lines.orders_version;
        std::atomic<int> payment_ready{0};
        auto concurrent_payment = [&]() -> std::string {
            ++payment_ready;
            while (payment_ready.load() < 2) std::this_thread::yield();
            try {
                order_repo.pay(payment_race_order.order.id, PaymentCommand{"cash", 4000}, 7);
                return "paid";
            } catch (const AuthError& error) { return error.what(); }
        };
        auto first_payment = std::async(std::launch::async, concurrent_payment);
        auto second_payment = std::async(std::launch::async, concurrent_payment);
        auto first_payment_result = first_payment.get();
        auto second_payment_result = second_payment.get();
        check((first_payment_result == "paid") !=
            (second_payment_result == "paid"));
        check(first_payment_result == "PAYMENT_EXCEEDS_TOTAL" ||
            second_payment_result == "PAYMENT_EXCEEDS_TOTAL");
        check(hall_state(db, pay_hall.id).orders_version ==
            payment_race_version + 1);
        auto race_saved = order_repo.order_with_hall(7, payment_race_order.order.id);
        check(race_saved.has_value() &&
            order_total_paid(race_saved->order) == 4000 &&
            order_remaining(race_saved->order) == 2000 &&
            race_saved->order.payments.size() == 1);
        auto race_sum = db.query("SELECT COALESCE(sum(amount),0) "
            "FROM public.order_payments WHERE order_id=$1",
            {number(payment_race_order.order.id)});
        check(text(race_sum, 0, 0) == "4000");
        auto race_close = order_repo.close(payment_race_order.order.id, 7, CloseCommand{"cash"});
        check(race_close.effective && race_close.order.status == OrderStatus::Closed &&
            race_close.order.payments.size() == 2 &&
            order_total_paid(race_close.order) == 6000 &&
            order_remaining(race_close.order) == 0 &&
            race_close.orders_version == payment_race_version + 2);
        auto race_freed = order_repo.create_table_order(pay_hall.id,
            pay_table_two.id, 7);
        check(race_freed.effective && race_freed.created &&
            race_freed.order.id != payment_race_order.order.id &&
            race_freed.orders_version == payment_race_version + 3);

        // A zero-total table order closes as already paid (totalPaid=0,
        // remaining=0), bumps the version, publishes through the returned
        // change and frees its table.
        auto zero_hall = repo.create_hall("Orders Zero Total");
        auto zero_table = repo.create_table(zero_hall.id, {"ZT", 0, 0, 80, 80, 0});
        auto zero_order = order_repo.create_table_order(zero_hall.id,
            zero_table.id, 7);
        check(zero_order.effective && zero_order.created &&
            zero_order.orders_version == 2 &&
            order_total(zero_order.order) == 0 &&
            order_remaining(zero_order.order) == 0);
        auto zero_closed = order_repo.close(zero_order.order.id, 7, CloseCommand{});
        check(zero_closed.effective && zero_closed.orders_version == 3);
        check(zero_closed.order.status == OrderStatus::Closed &&
            zero_closed.order.closed_by == 7 &&
            zero_closed.order.closed_at.has_value() &&
            zero_closed.order.payments.empty() &&
            order_total_paid(zero_closed.order) == 0 &&
            order_remaining(zero_closed.order) == 0);
        auto zero_again = order_repo.close(zero_order.order.id, 7, CloseCommand{});
        check(!zero_again.effective && zero_again.orders_version == 3);
        auto zero_snapshot = order_repo.orders_snapshot(7, zero_hall.id);
        check(zero_snapshot.has_value() && zero_snapshot->orders.empty());
        auto zero_history = order_repo.order_history(7, zero_hall.id, OrderStatus::Closed, 50);
        check(zero_history.has_value() && zero_history->orders.size() == 1 &&
            zero_history->orders[0].id == zero_order.order.id &&
            zero_history->orders[0].payments.empty() &&
            order_remaining(zero_history->orders[0]) == 0);
        auto zero_freed = order_repo.create_table_order(zero_hall.id,
            zero_table.id, 7);
        check(zero_freed.effective && zero_freed.created &&
            zero_freed.order.id != zero_order.order.id &&
            zero_freed.orders_version == 4);

        // v1 closed orders had no payment rows. Migration 0004 backfills a
        // synthetic 'legacy' payment for their total. This mirrors that
        // statement on a row created after the migration was applied and
        // proves it is idempotent.
        auto legacy_hall = repo.create_hall("Orders Legacy");
        auto legacy_table = repo.create_table(legacy_hall.id,
            {"LT", 0, 0, 80, 80, 0});
        auto legacy_order = insert(db, "INSERT INTO public.orders"
            "(hall_id,table_id,external,status,opened_by,closed_at,closed_by,"
            "payment_method) VALUES($1,$2,false,'closed',7,"
            "now() - interval '1 hour',9,'cash')",
            {number(legacy_hall.id), number(legacy_table.id)});
        insert(db, "INSERT INTO public.order_items"
            "(order_id,product_id,product_name,unit_value,quantity,"
            "delivered_quantity) VALUES($1,910001,'Café',3000,2,2)",
            {number(legacy_order)});
        auto backfill_legacy = [&](Database& connection) {
            connection.query("INSERT INTO public.order_payments"
                "(order_id,method,amount,created_by,created_at) "
                "SELECT o.id,'legacy',totals.total,"
                "COALESCE(o.closed_by,o.opened_by),o.closed_at "
                "FROM public.orders o CROSS JOIN LATERAL ("
                "SELECT COALESCE(SUM(i.unit_value*i.quantity),0)::bigint AS total "
                "FROM public.order_items i WHERE i.order_id=o.id) totals "
                "WHERE o.status='closed' AND totals.total>0 AND NOT EXISTS ("
                "SELECT 1 FROM public.order_payments p WHERE p.order_id=o.id)");
        };
        backfill_legacy(db);
        auto legacy = order_repo.order_with_hall(7, legacy_order);
        check(legacy.has_value() && legacy->order.status == OrderStatus::Closed &&
            legacy->order.payments.size() == 1 &&
            legacy->order.payments[0].method == "legacy" &&
            legacy->order.payments[0].amount == 6000 &&
            legacy->order.payments[0].created_by == 9 &&
            legacy->order.payments[0].created_at == *legacy->order.closed_at);
        check(!legacy->order.payments[0].account_id.has_value() &&
            legacy->order.payments[0].tip == 0 &&
            !legacy->order.payments[0].tendered.has_value() &&
            !legacy->order.payments[0].change.has_value() &&
            order_total_tip(legacy->order) == 0);
        check(order_total_paid(legacy->order) == 6000 &&
            order_remaining(legacy->order) == 0);
        backfill_legacy(db);
        auto legacy_rows = db.query("SELECT count(*) FROM public.order_payments "
            "WHERE order_id=$1", {number(legacy_order)});
        check(text(legacy_rows, 0, 0) == "1");
        auto legacy_history = order_repo.order_history(7, legacy_hall.id, OrderStatus::Closed, 50);
        check(legacy_history.has_value() &&
            legacy_history->orders.size() == 1 &&
            legacy_history->orders[0].id == legacy_order &&
            legacy_history->orders[0].payments.size() == 1 &&
            order_remaining(legacy_history->orders[0]) == 0);

        // Administrative summary and history filters are additive reads over
        // the same orders. The open order is newer than the legacy closed one.
        auto open_order = order_repo.create_external_order(legacy_hall.id, "Open", 7);
        check(open_order.effective && open_order.order.status == OrderStatus::Waiting);
        auto summary = order_repo.order_history_summary(legacy_hall.id);
        check(summary.has_value() && summary->hall_id == legacy_hall.id &&
            summary->waiting == 1 && summary->eating == 0 && summary->closed == 1);
        check(!order_repo.order_history_summary(9999999).has_value());
        auto waiting_history = order_repo.order_history(
            7, legacy_hall.id, OrderStatus::Waiting, 50);
        check(waiting_history.has_value() && waiting_history->orders.size() == 1 &&
            waiting_history->orders[0].id == open_order.order.id);
        auto eating_history = order_repo.order_history(
            7, legacy_hall.id, OrderStatus::Eating, 50);
        check(eating_history.has_value() && eating_history->orders.empty());
        auto all_history = order_repo.order_history(7, legacy_hall.id, std::nullopt, 50);
        check(all_history.has_value() && all_history->orders.size() == 2 &&
            all_history->orders[0].id == open_order.order.id &&
            all_history->orders[1].id == legacy_order);
        auto closed_history = order_repo.order_history(
            7, legacy_hall.id, OrderStatus::Closed, 50);
        check(closed_history.has_value() && closed_history->orders.size() == 1 &&
            closed_history->orders[0].id == legacy_order);

        // Orders v1.2: split accounts, tips, change and their PostgreSQL
        // constraints. Every account command bumps orders_version once.
        auto split_hall = repo.create_hall("Orders Split");
        auto split_table = repo.create_table(split_hall.id, {"ST", 0, 0, 80, 80, 0});
        projection.upsert({920001, "Plato", 3500, true, 1, 2, {split_hall.id}, {}});
        auto split_order = order_repo.create_table_order(split_hall.id,
            split_table.id, 7);
        auto split_lines = order_repo.add_item(split_order.order.id, 920001, 2);
        auto split_item = split_lines.order.items[0].id;
        auto split_base = split_lines.orders_version;
        check(order_total(split_lines.order) == 7000 && split_lines.order.accounts.empty() &&
            order_unassigned(split_lines.order) == 7000);

        auto product_account = order_repo.create_account(split_order.order.id,
            CreateAccountCommand{AccountKind::Products, {{split_item, 1}}, std::nullopt}, 7);
        check(product_account.effective && product_account.orders_version == split_base + 1);
        check(product_account.order.accounts.size() == 1 &&
            product_account.order.accounts[0].kind == AccountKind::Products &&
            product_account.order.accounts[0].items.size() == 1 &&
            product_account.order.accounts[0].items[0].quantity == 1);
        check(order_accounts_total(product_account.order) == 3500 &&
            order_unassigned(product_account.order) == 3500 &&
            order_total_tip(product_account.order) == 0);
        auto product_account_id = product_account.order.accounts[0].id;
        rejects([&] { order_repo.create_account(split_order.order.id,
            CreateAccountCommand{AccountKind::Products, {{split_item, 2}}, std::nullopt}, 7); },
            422, "VALIDATION_ERROR");
        rejects([&] { order_repo.create_account(split_order.order.id,
            CreateAccountCommand{AccountKind::Amount, {}, 4000}, 7); },
            422, "VALIDATION_ERROR");
        rejects([&] { order_repo.add_item(split_order.order.id, 920001, 1); },
            409, "ACCOUNTS_EXIST");
        rejects([&] { order_repo.update_item_quantity(split_order.order.id, split_item, 1); },
            409, "ACCOUNTS_EXIST");
        rejects([&] { order_repo.remove_item(split_order.order.id, split_item); },
            409, "ACCOUNTS_EXIST");

        auto second_product = order_repo.create_account(split_order.order.id,
            CreateAccountCommand{AccountKind::Products, {{split_item, 1}}, std::nullopt}, 7);
        check(order_accounts_total(second_product.order) == 7000 &&
            order_unassigned(second_product.order) == 0);
        auto second_account_id = second_product.order.accounts[1].id;

        auto account_paid = order_repo.pay_account(split_order.order.id,
            product_account_id, AccountPaymentCommand{"cash", 500, 5000}, 7);
        check(account_paid.effective && account_paid.order.status == OrderStatus::Waiting);
        check(account_paid.order.accounts[0].status == AccountStatus::Paid &&
            account_paid.order.accounts[0].paid_at.has_value() &&
            account_paid.order.accounts[1].status == AccountStatus::Open);
        check(order_total_paid(account_paid.order) == 3500 &&
            order_remaining(account_paid.order) == 3500 &&
            order_total_tip(account_paid.order) == 500);
        check(account_paid.order.payments.size() == 1 &&
            account_paid.order.payments[0].account_id == product_account_id &&
            account_paid.order.payments[0].amount == 3500 &&
            account_paid.order.payments[0].tip == 500 &&
            account_paid.order.payments[0].tendered == 5000 &&
            account_paid.order.payments[0].change == 1000);
        rejects([&] { order_repo.delete_account(split_order.order.id,
            product_account_id, 7); }, 409, "ACCOUNT_PAID");
        auto account_snapshot = order_repo.orders_snapshot(7, split_hall.id);
        check(account_snapshot.has_value() && account_snapshot->orders.size() == 1 &&
            account_snapshot->orders[0].accounts.size() == 2 &&
            account_snapshot->orders[0].payments.size() == 1 &&
            order_total_tip(account_snapshot->orders[0]) == 500);

        auto split_closed = order_repo.pay_account(split_order.order.id,
            second_account_id, AccountPaymentCommand{"card", 0, std::nullopt}, 7);
        check(split_closed.effective &&
            split_closed.order.status == OrderStatus::Closed &&
            split_closed.order.closed_at.has_value() &&
            split_closed.order.payment_method == "card");
        check(order_total_paid(split_closed.order) == 7000 &&
            order_remaining(split_closed.order) == 0 &&
            order_total_tip(split_closed.order) == 500 &&
            split_closed.order.payments.size() == 2 &&
            split_closed.order.payments[1].change == 0);
        auto split_history = order_repo.order_history(7, split_hall.id,
            OrderStatus::Closed, 50);
        check(split_history.has_value() && split_history->orders.size() == 1 &&
            split_history->orders[0].accounts.size() == 2 &&
            split_history->orders[0].payments.size() == 2 &&
            order_total_tip(split_history->orders[0]) == 500);
        auto split_again = order_repo.close(split_order.order.id, 7, CloseCommand{});
        check(!split_again.effective);

        // Direct payments keep partial amounts, report tips apart and only
        // accept cash overpayment through tendered.
        auto tip_hall = repo.create_hall("Orders Tips");
        auto tip_table = repo.create_table(tip_hall.id, {"TT", 0, 0, 80, 80, 0});
        projection.upsert({920002, "Café", 3000, true, 1, 2, {tip_hall.id}, {}});
        auto tip_order = order_repo.create_table_order(tip_hall.id, tip_table.id, 7);
        order_repo.add_item(tip_order.order.id, 920002, 1);
        auto tip_partial = order_repo.pay(tip_order.order.id,
            PaymentCommand{"cash", 2000, 100, 3000}, 7);
        check(tip_partial.order.status == OrderStatus::Waiting &&
            order_total_paid(tip_partial.order) == 2000 &&
            order_remaining(tip_partial.order) == 1000 &&
            order_total_tip(tip_partial.order) == 100);
        check(tip_partial.order.payments[0].change == 900 &&
            tip_partial.order.payments[0].tendered == 3000);
        rejects([&] { order_repo.create_account(tip_order.order.id,
            CreateAccountCommand{AccountKind::Amount, {}, 1000}, 7); },
            409, "ORDER_HAS_PAYMENTS");
        rejects([&] { order_repo.pay(tip_order.order.id,
            PaymentCommand{"card", 1000, 100, 1050}, 7); },
            422, "VALIDATION_ERROR");
        auto tip_closed = order_repo.close(tip_order.order.id, 7,
            CloseCommand{"card", 100, 1100});
        check(tip_closed.effective && tip_closed.order.status == OrderStatus::Closed &&
            order_total_paid(tip_closed.order) == 3000 &&
            order_total_tip(tip_closed.order) == 200 &&
            tip_closed.order.payments[1].change == 0 &&
            tip_closed.order.payments[1].tendered == 1100);

        // Incomplete splits stay open until an amount account covers the
        // remainder; close never creates a new payment.
        auto incomplete_hall = repo.create_hall("Orders Incomplete");
        auto incomplete_table = repo.create_table(incomplete_hall.id,
            {"IT", 0, 0, 80, 80, 0});
        auto incomplete_order = order_repo.create_table_order(incomplete_hall.id,
            incomplete_table.id, 7);
        projection.upsert({920003, "Café", 3000, true, 1, 2, {incomplete_hall.id}, {}});
        order_repo.add_item(incomplete_order.order.id, 920003, 1);
        auto amount_account = order_repo.create_account(incomplete_order.order.id,
            CreateAccountCommand{AccountKind::Amount, {}, 1000}, 7);
        auto amount_account_id = amount_account.order.accounts[0].id;
        rejects([&] { order_repo.close(incomplete_order.order.id, 7, CloseCommand{}); },
            409, "ACCOUNTS_OPEN");
        auto amount_paid = order_repo.pay_account(incomplete_order.order.id,
            amount_account_id, AccountPaymentCommand{"cash", 0, std::nullopt}, 7);
        check(amount_paid.order.status == OrderStatus::Waiting &&
            order_total_paid(amount_paid.order) == 1000 &&
            order_remaining(amount_paid.order) == 2000);
        rejects([&] { order_repo.close(incomplete_order.order.id, 7, CloseCommand{}); },
            422, "ACCOUNTS_INCOMPLETE");
        auto remainder = order_repo.create_account(incomplete_order.order.id,
            CreateAccountCommand{AccountKind::Amount, {}, 2000}, 7);
        auto remainder_id = remainder.order.accounts[1].id;
        auto completed = order_repo.pay_account(incomplete_order.order.id,
            remainder_id, AccountPaymentCommand{"transfer", 0, std::nullopt}, 7);
        check(completed.order.status == OrderStatus::Closed &&
            order_total_paid(completed.order) == 3000 &&
            order_remaining(completed.order) == 0);
        rejects([&] { order_repo.create_account(completed.order.id,
            CreateAccountCommand{AccountKind::Amount, {}, 1}, 7); },
            409, "ORDER_CLOSED");

        // Deleting an open account releases its assignments; a deleted
        // account with a payment cannot happen because paid accounts are
        // rejected before the delete.
        auto delete_hall = repo.create_hall("Orders Delete Account");
        auto delete_table = repo.create_table(delete_hall.id, {"DT", 0, 0, 80, 80, 0});
        auto delete_order = order_repo.create_table_order(delete_hall.id,
            delete_table.id, 7);
        projection.upsert({920004, "Café", 3000, true, 1, 2, {delete_hall.id}, {}});
        auto delete_lines = order_repo.add_item(delete_order.order.id, 920004, 1);
        auto delete_item = delete_lines.order.items[0].id;
        auto delete_account = order_repo.create_account(delete_order.order.id,
            CreateAccountCommand{AccountKind::Products, {{delete_item, 1}}, std::nullopt}, 7);
        auto delete_account_id = delete_account.order.accounts[0].id;
        auto delete_base = delete_account.orders_version;
        rejects([&] { order_repo.delete_account(delete_order.order.id, 999999, 7); },
            404, "ACCOUNT_NOT_FOUND");
        auto deleted_account = order_repo.delete_account(delete_order.order.id,
            delete_account_id, 7);
        check(deleted_account.effective &&
            deleted_account.orders_version == delete_base + 1 &&
            deleted_account.order.accounts.empty() &&
            order_unassigned(deleted_account.order) == 3000);

        // Migration 0006 constraints: kind coherence, whole positive units and
        // a payment account that exists.
        rejects([&] { db.query("INSERT INTO public.order_accounts"
            "(order_id,kind,amount,status,created_by) "
            "VALUES($1,'products',1,'open',7)", {number(delete_order.order.id)}); },
            503, "DATABASE_UNAVAILABLE");
        auto constraint_account = insert(db, "INSERT INTO public.order_accounts"
            "(order_id,kind,amount,status,created_by) "
            "VALUES($1,'amount',100,'open',7)", {number(delete_order.order.id)});
        rejects([&] { db.query("INSERT INTO public.order_account_items"
            "(account_id,order_item_id,quantity) VALUES($1,$2,0)",
            {number(constraint_account), number(delete_item)}); },
            503, "DATABASE_UNAVAILABLE");
        auto constraint_rows = db.query("SELECT kind,amount,status,paid_at "
            "FROM public.order_accounts WHERE id=$1", {number(constraint_account)});
        check(text(constraint_rows, 0, 0) == "amount" &&
            text(constraint_rows, 0, 1) == "100" &&
            text(constraint_rows, 0, 2) == "open" &&
            PQgetisnull(constraint_rows.get(), 0, 3));
        db.query("DELETE FROM public.order_accounts WHERE id=$1",
            {number(constraint_account)});

        // Activity log persistence: the insert assigns id and created_at, and
        // reads are newest first. Identity is denormalized, with no FK.
        check(repo.activities(100).empty());
        repo.record_activity(Activity{0, 7, "Ana Pérez",
            std::optional<int>(legacy_hall.id), "Salones", "Salón creado", {}});
        repo.record_activity(Activity{0, 9, "Usuario #9", std::nullopt, "Pedidos",
            "Pedido abierto", {}});
        auto activities = repo.activities(100);
        check(activities.size() == 2 &&
            activities[0].author_id == 9 && activities[0].author_name == "Usuario #9" &&
            !activities[0].hall_id.has_value() && activities[0].type == "Pedidos" &&
            activities[0].modification == "Pedido abierto" &&
            activities[0].id > activities[1].id &&
            activities[0].created_at.size() == 20 &&
            activities[0].created_at.ends_with("Z"));
        check(repo.activities(1).size() == 1 &&
            repo.activities(1)[0].id == activities[0].id);
        auto stored_activity = db.query("SELECT count(*) FROM public.activity_log "
            "WHERE author_id=$1 AND author_name=$2", {number(7), "Ana Pérez"});
        check(text(stored_activity, 0, 0) == "1");

        // Orders v1.3: customization metadata, parent/child lines, batch,
        // order note patch, undo delivery and history filters.
        auto custom_hall = repo.create_hall("Orders Custom");
        auto custom_table = repo.create_table(custom_hall.id,
            {"CT", 0, 0, 80, 80, 0});
        CatalogProduct base_product;
        base_product.id = 930001;
        base_product.name = "Café";
        base_product.value = 3000;
        base_product.active = true;
        base_product.menu_id = 1;
        base_product.category_id = 2;
        base_product.hall_ids = {custom_hall.id};
        base_product.category_name = "Bebidas";
        base_product.ingredients = {{1, "Leche"}, {2, "Azúcar"}};
        projection.upsert(base_product);
        CatalogProduct special_product;
        special_product.id = 930002;
        special_product.name = "Postre";
        special_product.value = 1500;
        special_product.active = true;
        special_product.menu_id = 1;
        special_product.category_id = 3;
        special_product.hall_ids = {custom_hall.id};
        special_product.category_name = "Postres › Fríos";
        special_product.category_special = true;
        special_product.ingredients = {{3, "Crema"}, {4, "Salsa"}};
        projection.upsert(special_product);
        auto custom_products = order_repo.products_for_hall(7, custom_hall.id);
        check(custom_products.has_value() && custom_products->products.size() == 2);
        bool special_read = false;
        for (const auto& product : custom_products->products)
            if (product.id == 930002) {
                special_read = product.category_name == "Postres › Fríos" &&
                    product.category_special && product.ingredients.size() == 2 &&
                    product.ingredients[0].id == 3 &&
                    product.ingredients[0].name == "Crema";
            }
        check(special_read);

        auto custom_order = order_repo.create_table_order(custom_hall.id,
            custom_table.id, 7);
        auto custom_lines = order_repo.add_item(custom_order.order.id,
            AddItemCommand{930001, 2, std::optional<std::string>("sin hielo"),
                {2}, std::nullopt});
        auto custom_parent_id = custom_lines.order.items[0].id;
        check(custom_lines.order.items[0].specifications ==
                std::optional<std::string>("sin hielo") &&
            custom_lines.order.items[0].removed_ingredient_ids ==
                std::vector<int>({2}) &&
            custom_lines.order.items[0].category_name == "Bebidas" &&
            !custom_lines.order.items[0].category_special);
        auto custom_child = order_repo.add_item(custom_order.order.id,
            AddItemCommand{930002, 1, std::nullopt, {3},
                std::optional<int>(custom_parent_id)});
        auto custom_child_id = custom_child.order.items[1].id;
        check(custom_child.order.items[1].parent_order_item_id ==
                std::optional<int>(custom_parent_id) &&
            custom_child.order.items[1].category_special &&
            custom_child.order.items[1].category_name == "Postres › Fríos");
        rejects([&] { order_repo.add_item(custom_order.order.id,
            AddItemCommand{930002, 1, std::nullopt, {},
                std::optional<int>(custom_child_id)}); }, 422, "VALIDATION_ERROR");
        rejects([&] { order_repo.add_item(custom_order.order.id,
            AddItemCommand{930001, 1, std::nullopt, {},
                std::optional<int>(custom_parent_id)}); }, 422, "VALIDATION_ERROR");
        rejects([&] { order_repo.add_item(custom_order.order.id,
            AddItemCommand{930001, 1, std::nullopt, {3}, std::nullopt}); },
            422, "VALIDATION_ERROR");
        rejects([&] { order_repo.add_item(custom_order.order.id,
            AddItemCommand{930002, 1, std::nullopt, {},
                std::optional<int>(9999999)}); }, 404, "ITEM_NOT_FOUND");
        rejects([&] { order_repo.remove_item(custom_order.order.id,
            custom_parent_id); }, 409, "ITEM_HAS_CHILDREN");

        auto noted = order_repo.update_order(custom_order.order.id,
            UpdateOrderCommand{std::optional<std::string>("mesa 4")});
        check(noted.effective && noted.order.description ==
            std::optional<std::string>("mesa 4"));
        auto note_version = noted.orders_version;
        auto same_note = order_repo.update_order(custom_order.order.id,
            UpdateOrderCommand{std::optional<std::string>("mesa 4")});
        check(!same_note.effective && same_note.orders_version == note_version);

        BatchAddCommand batch_command;
        batch_command.description_present = true;
        batch_command.description = std::string("lote");
        batch_command.items = {
            {930001, 1, std::optional<std::string>("tibio"), {1}, std::nullopt},
            {930002, 2, std::nullopt, {3}, std::optional<int>(0)}};
        auto batch = order_repo.add_items_batch(custom_order.order.id, batch_command);
        check(batch.effective && batch.order.description ==
                std::optional<std::string>("lote") &&
            batch.order.items.size() == 4 &&
            batch.order.items[2].specifications ==
                std::optional<std::string>("tibio") &&
            batch.order.items[3].parent_order_item_id ==
                std::optional<int>(batch.order.items[2].id));
        auto batch_count = batch.order.items.size();
        BatchAddCommand invalid_batch;
        invalid_batch.items = {{930001, 1, std::nullopt, {}, std::nullopt},
                               {9999999, 1, std::nullopt, {}, std::nullopt}};
        rejects([&] { order_repo.add_items_batch(custom_order.order.id,
            invalid_batch); }, 422, "PRODUCT_UNAVAILABLE");
        auto after_invalid_batch = order_repo.order_with_hall(7,
            custom_order.order.id);
        check(after_invalid_batch.has_value() &&
            after_invalid_batch->order.items.size() == batch_count);

        UpdateItemCommand patch_command;
        patch_command.specifications_present = true;
        patch_command.specifications = std::string("caliente");
        patch_command.removed_ingredients_present = true;
        patch_command.removed_ingredient_ids = {3, 4};
        auto patched = order_repo.update_item(custom_order.order.id,
            custom_child_id, patch_command);
        check(patched.order.items[1].specifications ==
                std::optional<std::string>("caliente") &&
            patched.order.items[1].removed_ingredient_ids ==
                std::vector<int>({3, 4}));
        rejects([&] { order_repo.update_item(custom_order.order.id,
            custom_child_id, UpdateItemCommand{.removed_ingredients_present = true,
                .removed_ingredient_ids = {9}}); }, 422, "VALIDATION_ERROR");

        auto custom_delivered = order_repo.deliver(custom_order.order.id,
            custom_child_id, 1);
        check(custom_delivered.order.items[1].delivered_quantity == 1);
        auto undone = order_repo.undo_delivery(custom_order.order.id,
            custom_child_id);
        check(undone.effective &&
            undone.order.items[1].delivered_quantity == 0);
        rejects([&] { order_repo.undo_delivery(custom_order.order.id,
            custom_child_id); }, 409, "ITEM_NOT_DELIVERED");

        auto cash_history = order_repo.order_history(7, pay_hall.id,
            OrderStatus::Closed, 50, std::optional<std::string>("2000-01-01T00:00:00Z"),
            std::optional<std::string>("2999-01-01T00:00:00Z"),
            std::optional<std::string>("cash"));
        check(cash_history.has_value() && cash_history->orders.size() == 5);
        auto card_history = order_repo.order_history(7, pay_hall.id,
            OrderStatus::Closed, 50, std::nullopt, std::nullopt,
            std::optional<std::string>("card"));
        check(card_history.has_value() && card_history->orders.size() == 1);
        auto future_history = order_repo.order_history(7, pay_hall.id,
            OrderStatus::Closed, 50,
            std::optional<std::string>("2999-01-01T00:00:00Z"));
        check(future_history.has_value() && future_history->orders.empty());

        // Migration 0007 constraints: no self-parent, positive removed
        // ingredients, and parent deletion cascades to children at DB level.
        rejects([&] { db.query("UPDATE public.order_items SET "
            "parent_order_item_id=id WHERE id=$1", {number(custom_parent_id)}); },
            503, "DATABASE_UNAVAILABLE");
        rejects([&] { db.query("INSERT INTO public.order_item_removed_ingredients"
            "(order_item_id,ingredient_id) VALUES($1,0)",
            {number(custom_parent_id)}); }, 503, "DATABASE_UNAVAILABLE");
        auto cascade_parent = insert(db, "INSERT INTO public.order_items"
            "(order_id,product_id,product_name,unit_value,quantity) "
            "VALUES($1,930001,'Café',3000,1)", {number(custom_order.order.id)});
        auto cascade_child = insert(db, "INSERT INTO public.order_items"
            "(order_id,product_id,product_name,unit_value,quantity,"
            "parent_order_item_id) VALUES($1,930002,'Postre',1500,1,$2)",
            {number(custom_order.order.id), number(cascade_parent)});
        db.query("DELETE FROM public.order_items WHERE id=$1",
            {number(cascade_parent)});
        auto cascade_rows = db.query("SELECT count(*) FROM public.order_items "
            "WHERE id=$1", {number(cascade_child)});
        check(text(cascade_rows, 0, 0) == "0");

        ValidatedProof replay{Role::Waiter, 7, "Usuario #7", "jkt", "jti", 1700000061};
        auto first = std::async(std::launch::async, [&] { return repo.consume(replay, 1700000000); });
        auto second = std::async(std::launch::async, [&] { return repo.consume(replay, 1700000000); });
        check(first.get() != second.get());
        PostgresRepository restarted(conninfo);
        check(!restarted.consume(replay, 1700000000));
        check(restarted.consume({Role::Waiter, 7, "Usuario #7", "jkt", "jti2", 1700000122}, 1700000061));
        db.query("DELETE FROM public.dpop_replays WHERE expires_at < now()");
        std::cout << "postgres passed: layout reads, structure writes, partial geometry,"
            " hall locking, orders v1 (occupation/status/versions/snapshots),"
            " orders v1.1 (payments/remaining/history), persistent replay\n";
    } catch (const std::exception& e) { std::cerr << e.what() << '\n'; return 1; }
}
