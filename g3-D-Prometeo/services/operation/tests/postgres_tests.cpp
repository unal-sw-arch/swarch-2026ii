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

        auto closed = order_repo.close(first_order.order.id, 9, "cash");
        check(closed.effective && closed.order.status == OrderStatus::Closed &&
            closed.order.closed_at.has_value() && closed.order.closed_by == 9 &&
            closed.order.payment_method == "cash" && closed.orders_version == 11);
        auto close_again = order_repo.close(first_order.order.id, 9, "card");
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

        ValidatedProof replay{Role::Waiter, 7, "jkt", "jti", 1700000061};
        auto first = std::async(std::launch::async, [&] { return repo.consume(replay, 1700000000); });
        auto second = std::async(std::launch::async, [&] { return repo.consume(replay, 1700000000); });
        check(first.get() != second.get());
        PostgresRepository restarted(conninfo);
        check(!restarted.consume(replay, 1700000000));
        check(restarted.consume({Role::Waiter, 7, "jkt", "jti2", 1700000122}, 1700000061));
        db.query("DELETE FROM public.dpop_replays WHERE expires_at < now()");
        std::cout << "postgres passed: layout reads, structure writes, partial geometry,"
            " hall locking, orders v1 (occupation/status/versions/snapshots),"
            " persistent replay\n";
    } catch (const std::exception& e) { std::cerr << e.what() << '\n'; return 1; }
}
