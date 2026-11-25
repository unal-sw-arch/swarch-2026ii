#include "features/halls/repository.h"
#include "features/halls/postgres.h"
#include "features/auth/crypto.h"
#include <algorithm>
#include <cstdlib>
#include <future>
#include <iostream>
using namespace operation;
namespace {
void check(bool condition) { if (!condition) throw std::runtime_error("assertion failed"); }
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

        ValidatedProof replay{Role::Waiter, 7, "jkt", "jti", 1700000061};
        auto first = std::async(std::launch::async, [&] { return repo.consume(replay, 1700000000); });
        auto second = std::async(std::launch::async, [&] { return repo.consume(replay, 1700000000); });
        check(first.get() != second.get());
        PostgresRepository restarted(conninfo);
        check(!restarted.consume(replay, 1700000000));
        check(restarted.consume({Role::Waiter, 7, "jkt", "jti2", 1700000122}, 1700000061));
        db.query("DELETE FROM public.dpop_replays WHERE expires_at < now()");
        std::cout << "postgres passed: layout reads, hidden/assignment flags, ordering, persistent replay\n";
    } catch (const std::exception& e) { std::cerr << e.what() << '\n'; return 1; }
}
