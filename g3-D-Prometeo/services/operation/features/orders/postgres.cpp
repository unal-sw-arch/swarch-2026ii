#include "postgres.h"
#include "features/halls/postgres.h"
#include "features/halls/repository.h"
#include <charconv>
#include <map>
#include <optional>
namespace operation {
namespace {
long long big_integer(const Result& result, int row, int column) {
    auto value = text(result, row, column);
    long long parsed = 0;
    auto [end, error] = std::from_chars(value.data(), value.data() + value.size(), parsed);
    if (error != std::errc{} || end != value.data() + value.size())
        throw AuthError(503, "DATABASE_UNAVAILABLE");
    return parsed;
}
std::optional<std::string> nullable_text(const Result& result, int row, int column) {
    if (PQgetisnull(result.get(), row, column)) return std::nullopt;
    return text(result, row, column);
}
std::optional<int> nullable_integer(const Result& result, int row, int column) {
    auto value = nullable_text(result, row, column);
    if (!value) return std::nullopt;
    int parsed = 0;
    auto [end, error] = std::from_chars(value->data(), value->data() + value->size(), parsed);
    if (error != std::errc{} || end != value->data() + value->size())
        throw AuthError(503, "DATABASE_UNAVAILABLE");
    return parsed;
}
Hall read_hall(const Result& result, int row) {
    return {integer(result, row, 0), text(result, row, 1),
        boolean(result, row, 2), boolean(result, row, 3)};
}
std::string hall_summary_sql() {
    return "SELECT h.id,h.name,(h.hidden_at IS NOT NULL),"
        "EXISTS(SELECT 1 FROM public.employee_halls e "
        "WHERE e.hall_id=h.id AND e.user_id=$1),h.layout_version,h.permissions_version,"
        "h.orders_version FROM public.hall h";
}
struct OrderHallLock {
    long long layout_version, permissions_version, orders_version;
};

std::optional<OrderHallLock> lock_hall(Database& db, int hall_id) {
    auto result = db.query("SELECT layout_version,permissions_version,orders_version "
        "FROM public.hall WHERE id=$1 FOR UPDATE", {number(hall_id)});
    if (PQntuples(result.get()) == 0) return std::nullopt;
    return OrderHallLock{big_integer(result, 0, 0), big_integer(result, 0, 1),
        big_integer(result, 0, 2)};
}

std::string order_columns() {
    return "o.id,o.hall_id,o.table_id,o.external,o.customer_name,o.status,o.opened_by,"
        "to_char(o.opened_at AT TIME ZONE 'UTC','YYYY-MM-DD\"T\"HH24:MI:SS\"Z\"'),"
        "CASE WHEN o.closed_at IS NULL THEN NULL ELSE "
        "to_char(o.closed_at AT TIME ZONE 'UTC','YYYY-MM-DD\"T\"HH24:MI:SS\"Z\"') END,"
        "o.closed_by,o.payment_method,o.version";
}

Order read_order_row(const Result& result, int row) {
    Order order;
    order.id = integer(result, row, 0);
    order.hall_id = integer(result, row, 1);
    order.table_id = nullable_integer(result, row, 2);
    order.external = boolean(result, row, 3);
    order.customer_name = nullable_text(result, row, 4);
    auto status = parse_order_status(text(result, row, 5));
    if (!status) throw AuthError(503, "DATABASE_UNAVAILABLE");
    order.status = *status;
    order.opened_by = integer(result, row, 6);
    order.opened_at = text(result, row, 7);
    order.closed_at = nullable_text(result, row, 8);
    order.closed_by = nullable_integer(result, row, 9);
    order.payment_method = nullable_text(result, row, 10);
    order.version = big_integer(result, row, 11);
    return order;
}

std::vector<OrderItem> read_items(Database& db, int order_id) {
    auto result = db.query("SELECT id,product_id,product_name,unit_value,quantity,"
        "delivered_quantity FROM public.order_items WHERE order_id=$1 ORDER BY id",
        {number(order_id)});
    std::vector<OrderItem> items;
    for (int row = 0; row < PQntuples(result.get()); ++row)
        items.push_back({integer(result, row, 0), integer(result, row, 1),
            text(result, row, 2), big_integer(result, row, 3),
            integer(result, row, 4), integer(result, row, 5)});
    return items;
}

std::vector<OrderPayment> read_payments(Database& db, int order_id) {
    auto result = db.query("SELECT id,method,amount,created_by,"
        "to_char(created_at AT TIME ZONE 'UTC','YYYY-MM-DD\"T\"HH24:MI:SS\"Z\"') "
        "FROM public.order_payments WHERE order_id=$1 ORDER BY id",
        {number(order_id)});
    std::vector<OrderPayment> payments;
    for (int row = 0; row < PQntuples(result.get()); ++row)
        payments.push_back({integer(result, row, 0), text(result, row, 1),
            big_integer(result, row, 2), integer(result, row, 3),
            text(result, row, 4)});
    return payments;
}

// Payments of one order are locked after the hall and the order itself, the
// same order every other order command follows. The hall lock serializes the
// inserts, so two concurrent payments can never both pass the remaining check.
void lock_payments(Database& db, int order_id) {
    db.query("SELECT id FROM public.order_payments WHERE order_id=$1 FOR UPDATE",
        {number(order_id)});
}

std::optional<Order> read_order(Database& db, int order_id) {
    auto result = db.query("SELECT " + order_columns() +
        " FROM public.orders o WHERE o.id=$1", {number(order_id)});
    if (PQntuples(result.get()) == 0) return std::nullopt;
    auto order = read_order_row(result, 0);
    order.items = read_items(db, order.id);
    order.payments = read_payments(db, order.id);
    return order;
}

long long bump_orders_version(Database& db, int hall_id) {
    auto result = db.query("UPDATE public.hall "
        "SET orders_version=orders_version+1,updated_at=now() "
        "WHERE id=$1 RETURNING orders_version", {number(hall_id)});
    return big_integer(result, 0, 0);
}

struct LockedOrder {
    int order_id;
    int hall_id;
    long long layout_version, permissions_version, orders_version;
};

LockedOrder lock_open_order(Database& db, int order_id) {
    // Same global order as every other hall mutation: first the hall row, then
    // the entity. The hall id is immutable for an order.
    auto found = db.query("SELECT hall_id FROM public.orders WHERE id=$1",
        {number(order_id)});
    if (PQntuples(found.get()) == 0) throw AuthError(404, "ORDER_NOT_FOUND");
    auto hall_id = integer(found, 0, 0);
    auto hall = lock_hall(db, hall_id);
    if (!hall) throw AuthError(404, "HALL_NOT_FOUND");
    auto locked = db.query("SELECT id FROM public.orders WHERE id=$1 FOR UPDATE",
        {number(order_id)});
    if (PQntuples(locked.get()) == 0) throw AuthError(404, "ORDER_NOT_FOUND");
    return LockedOrder{order_id, hall_id, hall->layout_version,
        hall->permissions_version, hall->orders_version};
}

Order require_open_order(Database& db, int order_id) {
    auto order = read_order(db, order_id);
    if (!order) throw AuthError(404, "ORDER_NOT_FOUND");
    if (order->status == OrderStatus::Closed) throw AuthError(409, "ORDER_CLOSED");
    return *order;
}

void refresh_status(Database& db, int order_id) {
    auto result = db.query("SELECT count(*),"
        "COALESCE(bool_or(delivered_quantity < quantity),false) "
        "FROM public.order_items WHERE order_id=$1", {number(order_id)});
    auto count = big_integer(result, 0, 0);
    auto pending = boolean(result, 0, 1);
    auto status = count == 0 || pending ? OrderStatus::Waiting : OrderStatus::Eating;
    db.query("UPDATE public.orders SET status=$2,version=version+1,updated_at=now() "
        "WHERE id=$1", {number(order_id), order_status_text(status)});
}

OrderChange finish(Database& db, const LockedOrder& lock, int order_id,
    bool effective, bool created = false) {
    auto orders_version = effective ? bump_orders_version(db, lock.hall_id)
                                    : lock.orders_version;
    auto order = read_order(db, order_id);
    if (!order) throw AuthError(404, "ORDER_NOT_FOUND");
    db.query("COMMIT");
    return OrderChange{*order, lock.layout_version, lock.permissions_version,
        orders_version, effective, created};
}

std::optional<Order> open_order_for_table(Database& db, int hall_id, int table_id) {
    auto result = db.query("SELECT " + order_columns() +
        " FROM public.orders o WHERE o.hall_id=$1 AND o.table_id=$2 "
        "AND o.closed_at IS NULL ORDER BY o.id LIMIT 1",
        {number(hall_id), number(table_id)});
    if (PQntuples(result.get()) == 0) return std::nullopt;
    auto order = read_order_row(result, 0);
    order.items = read_items(db, order.id);
    return order;
}

std::optional<int> order_hall(Database& db, int order_id) {
    auto result = db.query("SELECT hall_id FROM public.orders WHERE id=$1",
        {number(order_id)});
    if (PQntuples(result.get()) == 0) return std::nullopt;
    return integer(result, 0, 0);
}
}  // namespace

PostgresOrders::PostgresOrders(std::string conninfo) : conninfo_(std::move(conninfo)) {
    require_verified_database(conninfo_);
}

std::optional<OrdersSnapshot> PostgresOrders::orders_snapshot(int user_id, int hall_id) {
    Database db(conninfo_);
    db.query("BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY");
    auto hall = db.query(hall_summary_sql() + " WHERE h.id=$2",
        {number(user_id), number(hall_id)});
    if (PQntuples(hall.get()) == 0) {
        db.query("COMMIT");
        return std::nullopt;
    }
    OrdersSnapshot snapshot;
    snapshot.hall = read_hall(hall, 0);
    snapshot.orders_version = big_integer(hall, 0, 6);
    auto orders = db.query("SELECT " + order_columns() +
        " FROM public.orders o WHERE o.hall_id=$1 AND o.closed_at IS NULL ORDER BY o.id",
        {number(hall_id)});
    for (int row = 0; row < PQntuples(orders.get()); ++row)
        snapshot.orders.push_back(read_order_row(orders, row));
    // One scoped items query keeps the snapshot consistent without N+1 reads.
    auto items = db.query("SELECT i.order_id,i.id,i.product_id,i.product_name,"
        "i.unit_value,i.quantity,i.delivered_quantity "
        "FROM public.order_items i JOIN public.orders o ON o.id=i.order_id "
        "WHERE o.hall_id=$1 AND o.closed_at IS NULL ORDER BY i.order_id,i.id",
        {number(hall_id)});
    std::size_t index = 0;
    for (int row = 0; row < PQntuples(items.get()); ++row) {
        auto order_id = integer(items, row, 0);
        while (index < snapshot.orders.size() && snapshot.orders[index].id < order_id)
            ++index;
        if (index >= snapshot.orders.size() || snapshot.orders[index].id != order_id)
            continue;
        snapshot.orders[index].items.push_back({integer(items, row, 1),
            integer(items, row, 2), text(items, row, 3), big_integer(items, row, 4),
            integer(items, row, 5), integer(items, row, 6)});
    }
    // Partial payments are part of the open snapshot too, ordered by id.
    auto payments = db.query("SELECT p.order_id,p.id,p.method,p.amount,p.created_by,"
        "to_char(p.created_at AT TIME ZONE 'UTC','YYYY-MM-DD\"T\"HH24:MI:SS\"Z\"') "
        "FROM public.order_payments p JOIN public.orders o ON o.id=p.order_id "
        "WHERE o.hall_id=$1 AND o.closed_at IS NULL ORDER BY p.order_id,p.id",
        {number(hall_id)});
    index = 0;
    for (int row = 0; row < PQntuples(payments.get()); ++row) {
        auto order_id = integer(payments, row, 0);
        while (index < snapshot.orders.size() && snapshot.orders[index].id < order_id)
            ++index;
        if (index >= snapshot.orders.size() || snapshot.orders[index].id != order_id)
            continue;
        snapshot.orders[index].payments.push_back({integer(payments, row, 1),
            text(payments, row, 2), big_integer(payments, row, 3),
            integer(payments, row, 4), text(payments, row, 5)});
    }
    db.query("COMMIT");
    return snapshot;
}

std::optional<HallProducts> PostgresOrders::products_for_hall(int user_id, int hall_id) {
    Database db(conninfo_);
    db.query("BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY");
    auto hall = db.query(hall_summary_sql() + " WHERE h.id=$2",
        {number(user_id), number(hall_id)});
    if (PQntuples(hall.get()) == 0) {
        db.query("COMMIT");
        return std::nullopt;
    }
    HallProducts result;
    result.hall = read_hall(hall, 0);
    auto products = db.query("SELECT id,name,value,active,menu_id,category_id,"
        "updated_at::text FROM public.catalog_products "
        "WHERE active AND $1 = ANY(hall_ids) ORDER BY name,id", {number(hall_id)});
    for (int row = 0; row < PQntuples(products.get()); ++row)
        result.products.push_back({integer(products, row, 0), text(products, row, 1),
            big_integer(products, row, 2), boolean(products, row, 3),
            integer(products, row, 4), integer(products, row, 5), {},
            text(products, row, 6)});
    db.query("COMMIT");
    return result;
}

std::optional<OrderWithHall> PostgresOrders::order_with_hall(int user_id, int order_id) {
    Database db(conninfo_);
    db.query("BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY");
    auto hall_id = order_hall(db, order_id);
    if (!hall_id) {
        db.query("COMMIT");
        return std::nullopt;
    }
    auto hall = db.query(hall_summary_sql() + " WHERE h.id=$2",
        {number(user_id), number(*hall_id)});
    if (PQntuples(hall.get()) == 0) {
        db.query("COMMIT");
        return std::nullopt;
    }
    auto order = read_order(db, order_id);
    if (!order) {
        db.query("COMMIT");
        return std::nullopt;
    }
    db.query("COMMIT");
    return OrderWithHall{read_hall(hall, 0), *order};
}

std::optional<OrderHistory> PostgresOrders::order_history(
    int user_id, int hall_id, std::optional<OrderStatus> status, int limit) {
    Database db(conninfo_);
    db.query("BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY");
    auto hall = db.query(hall_summary_sql() + " WHERE h.id=$2",
        {number(user_id), number(hall_id)});
    if (PQntuples(hall.get()) == 0) {
        db.query("COMMIT");
        return std::nullopt;
    }
    OrderHistory history;
    history.hall = read_hall(hall, 0);
    auto status_text = status ? order_status_text(*status) : std::string("all");
    // Closed keeps the historical order; all and open statuses use the last
    // known activity time so a still-open order is not hidden below closed ones.
    auto order_by = status && *status == OrderStatus::Closed
        ? "o.closed_at DESC,o.id DESC"
        : "COALESCE(o.closed_at,o.opened_at) DESC,o.id DESC";
    auto filter = " AND ($3='all' OR o.status=$3)";
    auto orders = db.query("SELECT " + order_columns() +
        " FROM public.orders o WHERE o.hall_id=$1" + filter +
        " ORDER BY " + order_by + " LIMIT $2",
        {number(hall_id), number(limit), status_text});
    std::map<int, std::size_t> positions;
    for (int row = 0; row < PQntuples(orders.get()); ++row) {
        history.orders.push_back(read_order_row(orders, row));
        positions[history.orders.back().id] = history.orders.size() - 1;
    }
    if (!history.orders.empty()) {
        auto items = db.query(std::string("SELECT i.order_id,i.id,i.product_id,"
            "i.product_name,i.unit_value,i.quantity,i.delivered_quantity "
            "FROM public.order_items i "
            "WHERE i.order_id IN (SELECT o.id FROM public.orders o WHERE o.hall_id=$1") +
            filter + " ORDER BY " + order_by + " LIMIT $2) "
            "ORDER BY i.order_id,i.id", {number(hall_id), number(limit), status_text});
        for (int row = 0; row < PQntuples(items.get()); ++row) {
            auto found = positions.find(integer(items, row, 0));
            if (found == positions.end()) continue;
            history.orders[found->second].items.push_back({integer(items, row, 1),
                integer(items, row, 2), text(items, row, 3),
                big_integer(items, row, 4), integer(items, row, 5),
                integer(items, row, 6)});
        }
        auto payments = db.query(std::string("SELECT p.order_id,p.id,p.method,p.amount,"
            "p.created_by,to_char(p.created_at AT TIME ZONE 'UTC',"
            "'YYYY-MM-DD\"T\"HH24:MI:SS\"Z\"') FROM public.order_payments p "
            "WHERE p.order_id IN (SELECT o.id FROM public.orders o WHERE o.hall_id=$1") +
            filter + " ORDER BY " + order_by + " LIMIT $2) "
            "ORDER BY p.order_id,p.id", {number(hall_id), number(limit), status_text});
        for (int row = 0; row < PQntuples(payments.get()); ++row) {
            auto found = positions.find(integer(payments, row, 0));
            if (found == positions.end()) continue;
            history.orders[found->second].payments.push_back({integer(payments, row, 1),
                text(payments, row, 2), big_integer(payments, row, 3),
                integer(payments, row, 4), text(payments, row, 5)});
        }
    }
    db.query("COMMIT");
    return history;
}

std::optional<OrderHistorySummary> PostgresOrders::order_history_summary(int hall_id) {
    Database db(conninfo_);
    db.query("BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY");
    auto hall = db.query("SELECT 1 FROM public.hall WHERE id=$1", {number(hall_id)});
    if (PQntuples(hall.get()) == 0) {
        db.query("COMMIT");
        return std::nullopt;
    }
    auto counts = db.query("SELECT count(*) FILTER (WHERE status='waiting'),"
        "count(*) FILTER (WHERE status='eating'),"
        "count(*) FILTER (WHERE status='closed') "
        "FROM public.orders WHERE hall_id=$1", {number(hall_id)});
    OrderHistorySummary summary{hall_id, integer(counts, 0, 0),
        integer(counts, 0, 1), integer(counts, 0, 2)};
    db.query("COMMIT");
    return summary;
}

OrderChange PostgresOrders::create_table_order(int hall_id, int table_id, int user_id) {
    Database db(conninfo_);
    db.query("BEGIN");
    auto lock = lock_hall(db, hall_id);
    if (!lock) throw AuthError(404, "HALL_NOT_FOUND");
    auto table = db.query("SELECT 1 FROM public.hall_tables WHERE id=$1 AND hall_id=$2",
        {number(table_id), number(hall_id)});
    if (PQntuples(table.get()) == 0) throw AuthError(404, "TABLE_NOT_FOUND");
    if (auto existing = open_order_for_table(db, hall_id, table_id)) {
        db.query("COMMIT");
        return OrderChange{*existing, lock->layout_version, lock->permissions_version,
            lock->orders_version, false, false};
    }
    auto inserted = db.query("INSERT INTO public.orders"
        "(hall_id,table_id,external,status,opened_by) VALUES($1,$2,false,'waiting',$3) "
        "RETURNING id", {number(hall_id), number(table_id), number(user_id)});
    auto order_id = integer(inserted, 0, 0);
    return finish(db, LockedOrder{order_id, hall_id, lock->layout_version,
        lock->permissions_version, lock->orders_version}, order_id, true, true);
}

OrderChange PostgresOrders::create_external_order(int hall_id,
    const std::optional<std::string>& customer_name, int user_id) {
    Database db(conninfo_);
    db.query("BEGIN");
    auto lock = lock_hall(db, hall_id);
    if (!lock) throw AuthError(404, "HALL_NOT_FOUND");
    auto inserted = db.query("INSERT INTO public.orders"
        "(hall_id,table_id,external,customer_name,status,opened_by) "
        "VALUES($1,NULL,true,$2,'waiting',$3) RETURNING id",
        {number(hall_id), customer_name, number(user_id)});
    auto order_id = integer(inserted, 0, 0);
    return finish(db, LockedOrder{order_id, hall_id, lock->layout_version,
        lock->permissions_version, lock->orders_version}, order_id, true, true);
}

OrderChange PostgresOrders::add_item(int order_id, int product_id, int quantity) {
    Database db(conninfo_);
    db.query("BEGIN");
    auto lock = lock_open_order(db, order_id);
    auto order = require_open_order(db, order_id);
    auto product = db.query("SELECT name,value FROM public.catalog_products "
        "WHERE id=$1 AND active AND $2 = ANY(hall_ids)",
        {number(product_id), number(order.hall_id)});
    if (PQntuples(product.get()) == 0) throw AuthError(422, "PRODUCT_UNAVAILABLE");
    db.query("INSERT INTO public.order_items"
        "(order_id,product_id,product_name,unit_value,quantity) "
        "VALUES($1,$2,$3,$4,$5)", {number(order_id), number(product_id),
        text(product, 0, 0), text(product, 0, 1), number(quantity)});
    refresh_status(db, order_id);
    return finish(db, lock, order_id, true);
}

OrderChange PostgresOrders::update_item_quantity(int order_id, int item_id, int quantity) {
    Database db(conninfo_);
    db.query("BEGIN");
    auto lock = lock_open_order(db, order_id);
    require_open_order(db, order_id);
    auto item = db.query("SELECT quantity,delivered_quantity FROM public.order_items "
        "WHERE id=$1 AND order_id=$2 FOR UPDATE", {number(item_id), number(order_id)});
    if (PQntuples(item.get()) == 0) throw AuthError(404, "ITEM_NOT_FOUND");
    auto delivered = integer(item, 0, 1);
    if (quantity < delivered) throw AuthError(409, "ITEM_ALREADY_DELIVERED");
    if (quantity == integer(item, 0, 0)) {
        auto current = read_order(db, order_id);
        if (!current) throw AuthError(404, "ORDER_NOT_FOUND");
        db.query("COMMIT");
        return OrderChange{*current, lock.layout_version, lock.permissions_version,
            lock.orders_version, false, false};
    }
    db.query("UPDATE public.order_items SET quantity=$1,updated_at=now() "
        "WHERE id=$2 AND order_id=$3", {number(quantity), number(item_id),
        number(order_id)});
    refresh_status(db, order_id);
    return finish(db, lock, order_id, true);
}

OrderChange PostgresOrders::remove_item(int order_id, int item_id) {
    Database db(conninfo_);
    db.query("BEGIN");
    auto lock = lock_open_order(db, order_id);
    require_open_order(db, order_id);
    auto item = db.query("SELECT delivered_quantity FROM public.order_items "
        "WHERE id=$1 AND order_id=$2 FOR UPDATE", {number(item_id), number(order_id)});
    if (PQntuples(item.get()) == 0) throw AuthError(404, "ITEM_NOT_FOUND");
    if (integer(item, 0, 0) != 0) throw AuthError(409, "ITEM_ALREADY_DELIVERED");
    db.query("DELETE FROM public.order_items WHERE id=$1 AND order_id=$2",
        {number(item_id), number(order_id)});
    refresh_status(db, order_id);
    return finish(db, lock, order_id, true);
}

OrderChange PostgresOrders::deliver(int order_id, int item_id, int quantity) {
    Database db(conninfo_);
    db.query("BEGIN");
    auto lock = lock_open_order(db, order_id);
    require_open_order(db, order_id);
    auto item = db.query("SELECT quantity,delivered_quantity FROM public.order_items "
        "WHERE id=$1 AND order_id=$2 FOR UPDATE", {number(item_id), number(order_id)});
    if (PQntuples(item.get()) == 0) throw AuthError(404, "ITEM_NOT_FOUND");
    auto total = integer(item, 0, 0), delivered = integer(item, 0, 1);
    if (quantity > total - delivered) throw AuthError(422, "INVALID_DELIVERY");
    db.query("UPDATE public.order_items SET delivered_quantity=delivered_quantity+$1,"
        "updated_at=now() WHERE id=$2 AND order_id=$3",
        {number(quantity), number(item_id), number(order_id)});
    refresh_status(db, order_id);
    return finish(db, lock, order_id, true);
}

OrderChange PostgresOrders::deliver_all(int order_id) {
    Database db(conninfo_);
    db.query("BEGIN");
    auto lock = lock_open_order(db, order_id);
    require_open_order(db, order_id);
    auto updated = db.query("UPDATE public.order_items "
        "SET delivered_quantity=quantity,updated_at=now() "
        "WHERE order_id=$1 AND delivered_quantity < quantity RETURNING id",
        {number(order_id)});
    bool effective = PQntuples(updated.get()) > 0;
    if (effective) refresh_status(db, order_id);
    return finish(db, lock, order_id, effective);
}

OrderChange PostgresOrders::transfer(int order_id, int table_id) {
    Database db(conninfo_);
    db.query("BEGIN");
    auto lock = lock_open_order(db, order_id);
    auto order = require_open_order(db, order_id);
    if (order.external || !order.table_id)
        throw AuthError(422, "VALIDATION_ERROR");
    if (*order.table_id == table_id) return finish(db, lock, order_id, false);
    auto table = db.query("SELECT 1 FROM public.hall_tables WHERE id=$1 AND hall_id=$2",
        {number(table_id), number(order.hall_id)});
    if (PQntuples(table.get()) == 0) throw AuthError(404, "TABLE_NOT_FOUND");
    if (open_order_for_table(db, order.hall_id, table_id))
        throw AuthError(409, "TABLE_OCCUPIED");
    db.query("UPDATE public.orders SET table_id=$1,version=version+1,updated_at=now() "
        "WHERE id=$2", {number(table_id), number(order_id)});
    return finish(db, lock, order_id, true);
}

OrderChange PostgresOrders::pay(int order_id, const std::string& method,
    long long amount, int user_id) {
    Database db(conninfo_);
    db.query("BEGIN");
    auto lock = lock_open_order(db, order_id);
    auto order = read_order(db, order_id);
    if (!order) throw AuthError(404, "ORDER_NOT_FOUND");
    if (order->status == OrderStatus::Closed) throw AuthError(409, "ORDER_CLOSED");
    if (amount < 1) throw AuthError(422, "VALIDATION_ERROR");
    lock_payments(db, order_id);
    // The order row lock already serializes commands, but re-reading the
    // payments after locking them keeps the sum authoritative.
    order->payments = read_payments(db, order_id);
    auto remaining = order_remaining(*order);
    if (amount > remaining) throw AuthError(422, "PAYMENT_EXCEEDS_TOTAL");
    db.query("INSERT INTO public.order_payments(order_id,method,amount,created_by) "
        "VALUES($1,$2,$3,$4)", {number(order_id), method, std::to_string(amount),
        number(user_id)});
    if (amount == remaining) {
        db.query("UPDATE public.orders SET status='closed',closed_at=now(),"
            "closed_by=$1,payment_method=$2,version=version+1,updated_at=now() "
            "WHERE id=$3", {number(user_id), method, number(order_id)});
    } else {
        db.query("UPDATE public.orders SET version=version+1,updated_at=now() "
            "WHERE id=$1", {number(order_id)});
    }
    return finish(db, lock, order_id, true);
}

OrderChange PostgresOrders::close(int order_id, int user_id,
    const std::optional<std::string>& payment_method) {
    Database db(conninfo_);
    db.query("BEGIN");
    auto lock = lock_open_order(db, order_id);
    auto order = read_order(db, order_id);
    if (!order) throw AuthError(404, "ORDER_NOT_FOUND");
    if (order->status == OrderStatus::Closed)
        return finish(db, lock, order_id, false);
    lock_payments(db, order_id);
    order->payments = read_payments(db, order_id);
    auto remaining = order_remaining(*order);
    if (remaining > 0) {
        if (!payment_method) throw AuthError(422, "PAYMENT_METHOD_REQUIRED");
        db.query("INSERT INTO public.order_payments(order_id,method,amount,created_by) "
            "VALUES($1,$2,$3,$4)", {number(order_id), *payment_method,
            std::to_string(remaining), number(user_id)});
    }
    // A pending free order is paid: remaining=0 already (zero-total order or
    // one fully covered by payments). It still closes and frees its table, so
    // an empty order cannot keep a table occupied forever.
    db.query("UPDATE public.orders SET status='closed',closed_at=now(),closed_by=$1,"
        "payment_method=$2,version=version+1,updated_at=now() WHERE id=$3",
        {number(user_id), payment_method, number(order_id)});
    return finish(db, lock, order_id, true);
}
}  // namespace operation
