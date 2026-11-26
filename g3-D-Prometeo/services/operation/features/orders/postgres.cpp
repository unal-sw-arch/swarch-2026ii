#include "postgres.h"
#include "features/halls/postgres.h"
#include "features/halls/repository.h"
#include <algorithm>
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
std::optional<long long> nullable_big_integer(const Result& result, int row, int column) {
    auto value = nullable_text(result, row, column);
    if (!value) return std::nullopt;
    long long parsed = 0;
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
        "to_char(created_at AT TIME ZONE 'UTC','YYYY-MM-DD\"T\"HH24:MI:SS\"Z\"'),"
        "account_id,tip,tendered,change "
        "FROM public.order_payments WHERE order_id=$1 ORDER BY id",
        {number(order_id)});
    std::vector<OrderPayment> payments;
    for (int row = 0; row < PQntuples(result.get()); ++row)
        payments.push_back({integer(result, row, 0), text(result, row, 1),
            big_integer(result, row, 2), integer(result, row, 3),
            text(result, row, 4), nullable_integer(result, row, 5),
            big_integer(result, row, 6),
            nullable_big_integer(result, row, 7),
            nullable_big_integer(result, row, 8)});
    return payments;
}

std::vector<OrderAccount> read_accounts(Database& db, int order_id) {
    auto result = db.query("SELECT id,kind,amount,status,"
        "CASE WHEN paid_at IS NULL THEN NULL ELSE "
        "to_char(paid_at AT TIME ZONE 'UTC','YYYY-MM-DD\"T\"HH24:MI:SS\"Z\"') END "
        "FROM public.order_accounts WHERE order_id=$1 ORDER BY id",
        {number(order_id)});
    std::vector<OrderAccount> accounts;
    for (int row = 0; row < PQntuples(result.get()); ++row) {
        auto kind = parse_account_kind(text(result, row, 1));
        if (!kind) throw AuthError(503, "DATABASE_UNAVAILABLE");
        OrderAccount account;
        account.id = integer(result, row, 0);
        account.kind = *kind;
        account.amount = nullable_big_integer(result, row, 2);
        account.status = text(result, row, 3) == "paid"
            ? AccountStatus::Paid : AccountStatus::Open;
        account.paid_at = nullable_text(result, row, 4);
        accounts.push_back(account);
    }
    if (accounts.empty()) return accounts;
    auto items = db.query("SELECT ai.account_id,ai.order_item_id,ai.quantity "
        "FROM public.order_account_items ai "
        "JOIN public.order_accounts a ON a.id=ai.account_id "
        "WHERE a.order_id=$1 ORDER BY ai.account_id,ai.order_item_id",
        {number(order_id)});
    std::size_t index = 0;
    for (int row = 0; row < PQntuples(items.get()); ++row) {
        auto account_id = integer(items, row, 0);
        while (index < accounts.size() && accounts[index].id < account_id) ++index;
        if (index >= accounts.size() || accounts[index].id != account_id) continue;
        accounts[index].items.push_back({integer(items, row, 1),
            integer(items, row, 2)});
    }
    return accounts;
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
    order.accounts = read_accounts(db, order.id);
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
    order.accounts = read_accounts(db, order.id);
    order.payments = read_payments(db, order.id);
    return order;
}

std::optional<int> order_hall(Database& db, int order_id) {
    auto result = db.query("SELECT hall_id FROM public.orders WHERE id=$1",
        {number(order_id)});
    if (PQntuples(result.get()) == 0) return std::nullopt;
    return integer(result, 0, 0);
}

struct ResolvedPayment {
    long long tip;
    std::optional<long long> tendered;
    std::optional<long long> change;
};

// Cash may overpay and returns change; every other method must be exact.
ResolvedPayment resolve_payment(const std::string& method, long long due,
    long long tip, const std::optional<long long>& tendered) {
    if (method == "cash") {
        if (tendered && *tendered < due) throw AuthError(422, "VALIDATION_ERROR");
        return {tip, tendered, tendered ? *tendered - due : 0};
    }
    if (tendered && *tendered != due) throw AuthError(422, "VALIDATION_ERROR");
    return {tip, tendered, 0};
}

void insert_payment(Database& db, int order_id, const std::string& method,
    long long amount, const ResolvedPayment& payment,
    const std::optional<int>& account_id, int user_id) {
    std::optional<std::string> account = account_id
        ? std::optional<std::string>(number(*account_id)) : std::nullopt;
    std::optional<std::string> tendered = payment.tendered
        ? std::optional<std::string>(std::to_string(*payment.tendered)) : std::nullopt;
    std::optional<std::string> change = payment.change
        ? std::optional<std::string>(std::to_string(*payment.change)) : std::nullopt;
    db.query("INSERT INTO public.order_payments"
        "(order_id,method,amount,created_by,account_id,tip,tendered,change) "
        "VALUES($1,$2,$3,$4,$5,$6,$7,$8)",
        {number(order_id), method, std::to_string(amount), number(user_id),
        account, std::to_string(payment.tip), tendered, change});
}

void close_order(Database& db, int order_id, int user_id,
    const std::optional<std::string>& method) {
    db.query("UPDATE public.orders SET status='closed',closed_at=now(),closed_by=$1,"
        "payment_method=$2,version=version+1,updated_at=now() WHERE id=$3",
        {number(user_id), method, number(order_id)});
}

std::optional<OrderAccount> find_account(const Order& order, int account_id) {
    for (const auto& account : order.accounts)
        if (account.id == account_id) return account;
    return std::nullopt;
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
        "to_char(p.created_at AT TIME ZONE 'UTC','YYYY-MM-DD\"T\"HH24:MI:SS\"Z\"'),"
        "p.account_id,p.tip,p.tendered,p.change "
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
            integer(payments, row, 4), text(payments, row, 5),
            nullable_integer(payments, row, 6), big_integer(payments, row, 7),
            nullable_big_integer(payments, row, 8),
            nullable_big_integer(payments, row, 9)});
    }
    // Split accounts and their whole-unit assignments belong to the same open
    // snapshot and are attached with one scoped query each.
    auto accounts = db.query("SELECT a.order_id,a.id,a.kind,a.amount,a.status,"
        "CASE WHEN a.paid_at IS NULL THEN NULL ELSE "
        "to_char(a.paid_at AT TIME ZONE 'UTC','YYYY-MM-DD\"T\"HH24:MI:SS\"Z\"') END "
        "FROM public.order_accounts a JOIN public.orders o ON o.id=a.order_id "
        "WHERE o.hall_id=$1 AND o.closed_at IS NULL ORDER BY a.order_id,a.id",
        {number(hall_id)});
    std::map<int, std::pair<std::size_t, std::size_t>> account_positions;
    index = 0;
    for (int row = 0; row < PQntuples(accounts.get()); ++row) {
        auto order_id = integer(accounts, row, 0);
        while (index < snapshot.orders.size() && snapshot.orders[index].id < order_id)
            ++index;
        if (index >= snapshot.orders.size() || snapshot.orders[index].id != order_id)
            continue;
        OrderAccount account;
        account.id = integer(accounts, row, 1);
        auto kind = parse_account_kind(text(accounts, row, 2));
        if (!kind) throw AuthError(503, "DATABASE_UNAVAILABLE");
        account.kind = *kind;
        account.amount = nullable_big_integer(accounts, row, 3);
        account.status = text(accounts, row, 4) == "paid"
            ? AccountStatus::Paid : AccountStatus::Open;
        account.paid_at = nullable_text(accounts, row, 5);
        account_positions[account.id] = {index, snapshot.orders[index].accounts.size()};
        snapshot.orders[index].accounts.push_back(account);
    }
    auto account_items = db.query("SELECT ai.account_id,ai.order_item_id,ai.quantity "
        "FROM public.order_account_items ai "
        "JOIN public.order_accounts a ON a.id=ai.account_id "
        "JOIN public.orders o ON o.id=a.order_id "
        "WHERE o.hall_id=$1 AND o.closed_at IS NULL "
        "ORDER BY ai.account_id,ai.order_item_id", {number(hall_id)});
    for (int row = 0; row < PQntuples(account_items.get()); ++row) {
        auto found = account_positions.find(integer(account_items, row, 0));
        if (found == account_positions.end()) continue;
        snapshot.orders[found->second.first].accounts[found->second.second].items.push_back(
            {integer(account_items, row, 1), integer(account_items, row, 2)});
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
            "'YYYY-MM-DD\"T\"HH24:MI:SS\"Z\"'),p.account_id,p.tip,p.tendered,p.change "
            "FROM public.order_payments p "
            "WHERE p.order_id IN (SELECT o.id FROM public.orders o WHERE o.hall_id=$1") +
            filter + " ORDER BY " + order_by + " LIMIT $2) "
            "ORDER BY p.order_id,p.id", {number(hall_id), number(limit), status_text});
        for (int row = 0; row < PQntuples(payments.get()); ++row) {
            auto found = positions.find(integer(payments, row, 0));
            if (found == positions.end()) continue;
            history.orders[found->second].payments.push_back({integer(payments, row, 1),
                text(payments, row, 2), big_integer(payments, row, 3),
                integer(payments, row, 4), text(payments, row, 5),
                nullable_integer(payments, row, 6), big_integer(payments, row, 7),
                nullable_big_integer(payments, row, 8),
                nullable_big_integer(payments, row, 9)});
        }
        auto accounts = db.query(std::string("SELECT a.order_id,a.id,a.kind,a.amount,"
            "a.status,CASE WHEN a.paid_at IS NULL THEN NULL ELSE "
            "to_char(a.paid_at AT TIME ZONE 'UTC','YYYY-MM-DD\"T\"HH24:MI:SS\"Z\"') END "
            "FROM public.order_accounts a "
            "WHERE a.order_id IN (SELECT o.id FROM public.orders o WHERE o.hall_id=$1") +
            filter + " ORDER BY " + order_by + " LIMIT $2) "
            "ORDER BY a.order_id,a.id", {number(hall_id), number(limit), status_text});
        std::map<int, std::pair<std::size_t, std::size_t>> account_positions;
        for (int row = 0; row < PQntuples(accounts.get()); ++row) {
            auto found = positions.find(integer(accounts, row, 0));
            if (found == positions.end()) continue;
            OrderAccount account;
            account.id = integer(accounts, row, 1);
            auto kind = parse_account_kind(text(accounts, row, 2));
            if (!kind) throw AuthError(503, "DATABASE_UNAVAILABLE");
            account.kind = *kind;
            account.amount = nullable_big_integer(accounts, row, 3);
            account.status = text(accounts, row, 4) == "paid"
                ? AccountStatus::Paid : AccountStatus::Open;
            account.paid_at = nullable_text(accounts, row, 5);
            account_positions[account.id] = {found->second,
                history.orders[found->second].accounts.size()};
            history.orders[found->second].accounts.push_back(account);
        }
        if (!account_positions.empty()) {
            auto account_items = db.query(std::string("SELECT ai.account_id,"
                "ai.order_item_id,ai.quantity FROM public.order_account_items ai "
                "WHERE ai.account_id IN (SELECT a.id FROM public.order_accounts a "
                "WHERE a.order_id IN (SELECT o.id FROM public.orders o "
                "WHERE o.hall_id=$1") + filter +
                " ORDER BY " + order_by + " LIMIT $2)) "
                "ORDER BY ai.account_id,ai.order_item_id",
                {number(hall_id), number(limit), status_text});
            for (int row = 0; row < PQntuples(account_items.get()); ++row) {
                auto found = account_positions.find(integer(account_items, row, 0));
                if (found == account_positions.end()) continue;
                history.orders[found->second.first].accounts[found->second.second]
                    .items.push_back({integer(account_items, row, 1),
                        integer(account_items, row, 2)});
            }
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
    if (!order.accounts.empty()) throw AuthError(409, "ACCOUNTS_EXIST");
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
    auto order = require_open_order(db, order_id);
    if (!order.accounts.empty()) throw AuthError(409, "ACCOUNTS_EXIST");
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
    auto order = require_open_order(db, order_id);
    if (!order.accounts.empty()) throw AuthError(409, "ACCOUNTS_EXIST");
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

OrderChange PostgresOrders::pay(int order_id, const PaymentCommand& command,
    int user_id) {
    Database db(conninfo_);
    db.query("BEGIN");
    auto lock = lock_open_order(db, order_id);
    auto order = read_order(db, order_id);
    if (!order) throw AuthError(404, "ORDER_NOT_FOUND");
    if (order->status == OrderStatus::Closed) throw AuthError(409, "ORDER_CLOSED");
    if (!order->accounts.empty()) throw AuthError(409, "ACCOUNTS_REQUIRED");
    if (command.amount < 1) throw AuthError(422, "VALIDATION_ERROR");
    lock_payments(db, order_id);
    // The order row lock already serializes commands, but re-reading the
    // payments after locking them keeps the sum authoritative.
    order->payments = read_payments(db, order_id);
    auto remaining = order_remaining(*order);
    if (command.amount > remaining) throw AuthError(422, "PAYMENT_EXCEEDS_TOTAL");
    auto payment = resolve_payment(command.method, command.amount + command.tip,
        command.tip, command.tendered);
    insert_payment(db, order_id, command.method, command.amount, payment,
        std::nullopt, user_id);
    if (command.amount == remaining) {
        close_order(db, order_id, user_id, command.method);
    } else {
        db.query("UPDATE public.orders SET version=version+1,updated_at=now() "
            "WHERE id=$1", {number(order_id)});
    }
    return finish(db, lock, order_id, true);
}

OrderChange PostgresOrders::close(int order_id, int user_id,
    const CloseCommand& command) {
    Database db(conninfo_);
    db.query("BEGIN");
    auto lock = lock_open_order(db, order_id);
    auto order = read_order(db, order_id);
    if (!order) throw AuthError(404, "ORDER_NOT_FOUND");
    if (order->status == OrderStatus::Closed)
        return finish(db, lock, order_id, false);
    if (!order->accounts.empty()) {
        // A split order is closed from its accounts, never with a new payment.
        for (const auto& account : order->accounts)
            if (account.status == AccountStatus::Open)
                throw AuthError(409, "ACCOUNTS_OPEN");
        if (order_accounts_total(*order) != order_total(*order))
            throw AuthError(422, "ACCOUNTS_INCOMPLETE");
        db.query("UPDATE public.orders SET status='closed',closed_at=now(),"
            "closed_by=$1,version=version+1,updated_at=now() WHERE id=$2",
            {number(user_id), number(order_id)});
        return finish(db, lock, order_id, true);
    }
    lock_payments(db, order_id);
    order->payments = read_payments(db, order_id);
    auto remaining = order_remaining(*order);
    if (remaining > 0) {
        if (!command.payment_method) throw AuthError(422, "PAYMENT_METHOD_REQUIRED");
        auto payment = resolve_payment(*command.payment_method,
            remaining + command.tip, command.tip, command.tendered);
        insert_payment(db, order_id, *command.payment_method, remaining, payment,
            std::nullopt, user_id);
    } else {
        // A fully covered (or zero-total) order closes as paid without a new
        // payment; a tip needs a charged amount, so it is rejected here.
        if (command.tip > 0 || command.tendered)
            throw AuthError(422, "VALIDATION_ERROR");
    }
    // A pending free order is paid: remaining=0 already (zero-total order or
    // one fully covered by payments). It still closes and frees its table, so
    // an empty order cannot keep a table occupied forever.
    close_order(db, order_id, user_id, command.payment_method);
    return finish(db, lock, order_id, true);
}

OrderChange PostgresOrders::create_account(int order_id,
    const CreateAccountCommand& command, int user_id) {
    Database db(conninfo_);
    db.query("BEGIN");
    auto lock = lock_open_order(db, order_id);
    auto order = require_open_order(db, order_id);
    for (const auto& payment : order.payments)
        if (!payment.account_id) throw AuthError(409, "ORDER_HAS_PAYMENTS");
    long long subtotal = 0;
    if (command.kind == AccountKind::Amount) {
        subtotal = command.amount.value_or(0);
        if (subtotal < 1) throw AuthError(422, "VALIDATION_ERROR");
    } else {
        // Available quantity is the line quantity minus every assignment of
        // every account, paid or open.
        std::map<int, int> assigned;
        for (const auto& account : order.accounts)
            for (const auto& item : account.items) assigned[item.order_item_id] += item.quantity;
        for (const auto& assignment : command.items) {
            auto line = std::find_if(order.items.begin(), order.items.end(),
                [&](const OrderItem& item) { return item.id == assignment.order_item_id; });
            if (line == order.items.end()) throw AuthError(422, "VALIDATION_ERROR");
            if (assigned[assignment.order_item_id] + assignment.quantity > line->quantity)
                throw AuthError(422, "VALIDATION_ERROR");
            assigned[assignment.order_item_id] += assignment.quantity;
            subtotal += line->unit_value * assignment.quantity;
        }
    }
    if (order_accounts_total(order) + subtotal > order_total(order))
        throw AuthError(422, "VALIDATION_ERROR");
    auto inserted = db.query("INSERT INTO public.order_accounts"
        "(order_id,kind,amount,status,created_by) VALUES($1,$2,$3,'open',$4) "
        "RETURNING id", {number(order_id), account_kind_text(command.kind),
        command.kind == AccountKind::Amount
            ? std::optional<std::string>(std::to_string(subtotal)) : std::nullopt,
        number(user_id)});
    auto account_id = integer(inserted, 0, 0);
    for (const auto& item : command.items)
        db.query("INSERT INTO public.order_account_items"
            "(account_id,order_item_id,quantity) VALUES($1,$2,$3)",
            {number(account_id), number(item.order_item_id), number(item.quantity)});
    db.query("UPDATE public.orders SET version=version+1,updated_at=now() "
        "WHERE id=$1", {number(order_id)});
    return finish(db, lock, order_id, true);
}

OrderChange PostgresOrders::delete_account(int order_id, int account_id, int user_id) {
    (void)user_id;
    Database db(conninfo_);
    db.query("BEGIN");
    auto lock = lock_open_order(db, order_id);
    auto order = require_open_order(db, order_id);
    auto account = find_account(order, account_id);
    if (!account) throw AuthError(404, "ACCOUNT_NOT_FOUND");
    if (account->status == AccountStatus::Paid) throw AuthError(409, "ACCOUNT_PAID");
    db.query("DELETE FROM public.order_accounts WHERE id=$1 AND order_id=$2",
        {number(account_id), number(order_id)});
    db.query("UPDATE public.orders SET version=version+1,updated_at=now() "
        "WHERE id=$1", {number(order_id)});
    return finish(db, lock, order_id, true);
}

OrderChange PostgresOrders::pay_account(int order_id, int account_id,
    const AccountPaymentCommand& command, int user_id) {
    Database db(conninfo_);
    db.query("BEGIN");
    auto lock = lock_open_order(db, order_id);
    auto order = read_order(db, order_id);
    if (!order) throw AuthError(404, "ORDER_NOT_FOUND");
    if (order->status == OrderStatus::Closed) throw AuthError(409, "ORDER_CLOSED");
    auto account = find_account(*order, account_id);
    if (!account) throw AuthError(404, "ACCOUNT_NOT_FOUND");
    if (account->status == AccountStatus::Paid) throw AuthError(409, "ACCOUNT_PAID");
    auto subtotal = account_subtotal(*order, *account);
    auto payment = resolve_payment(command.method, subtotal + command.tip,
        command.tip, command.tendered);
    // A zero-value products account cannot carry a positive payment row; it is
    // only payable when no tip needs reporting.
    if (subtotal > 0) {
        lock_payments(db, order_id);
        insert_payment(db, order_id, command.method, subtotal, payment,
            account_id, user_id);
    } else if (command.tip > 0) {
        throw AuthError(422, "VALIDATION_ERROR");
    }
    db.query("UPDATE public.order_accounts SET status='paid',paid_at=now() "
        "WHERE id=$1 AND order_id=$2", {number(account_id), number(order_id)});
    db.query("UPDATE public.orders SET version=version+1,updated_at=now() "
        "WHERE id=$1", {number(order_id)});
    auto updated = read_order(db, order_id);
    auto all_paid = std::all_of(updated->accounts.begin(), updated->accounts.end(),
        [](const OrderAccount& candidate) { return candidate.status == AccountStatus::Paid; });
    if (all_paid && order_total_paid(*updated) == order_total(*updated))
        db.query("UPDATE public.orders SET status='closed',closed_at=now(),"
            "closed_by=$1,payment_method=$2,version=version+1,updated_at=now() "
            "WHERE id=$3", {number(user_id), command.method, number(order_id)});
    return finish(db, lock, order_id, true);
}
}  // namespace operation
