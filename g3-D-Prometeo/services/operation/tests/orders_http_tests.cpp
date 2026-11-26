#include "features/halls/http_controller.h"
#include "features/orders/repository.h"
#include "fixtures.h"
#include <algorithm>
#include <iostream>
#include <map>
#include <set>
using namespace operation;
namespace {
void check_at(bool condition, int line) {
    if (!condition) throw std::runtime_error("assertion failed at line " +
        std::to_string(line));
}
#define check(condition) check_at(condition, __LINE__)
class FakeHalls final : public Repository {
public:
    std::vector<Hall> halls_store{{1, "Comedor", false, true, 4},
        {2, "Reservado", true, true, 2}, {3, "Terraza", false, false, 1}};
    int assignments = 0;
    long long next_activity_id = 1;
    std::vector<Activity> activity_store;
    bool fail_activity = false;
    bool healthy() override { return true; }
    bool consume(const ValidatedProof&, Timestamp) override { return true; }
    std::vector<Hall> halls(int) override { return halls_store; }
    std::optional<Layout> layout(int, int) override { return std::nullopt; }
    std::optional<HallVersions> versions(int, int hall_id) override {
        for (const auto& hall : halls_store)
            if (hall.id == hall_id)
                return HallVersions{hall, 4, 2, hall.orders_version};
        return std::nullopt;
    }
    std::optional<Hall> hall_for_user(int user_id, int hall_id) override {
        for (auto hall : halls_store)
            if (hall.id == hall_id) {
                hall.assigned = user_id == 7 && hall_id != 3;
                return hall;
            }
        return std::nullopt;
    }
    HallChange create_hall(const std::string&) override { throw AuthError(503, "DB"); }
    std::optional<HallChange> update_hall_hidden(int, bool) override { return std::nullopt; }
    EmployeeChange assign_employee(int, int) override { ++assignments; return {true, 4, 2, 1}; }
    EmployeeChange remove_employee(int, int) override { return {true, 4, 2, 1}; }
    std::optional<std::vector<int>> employee_ids(int) override { return std::nullopt; }
    std::vector<UserAssignments> employee_assignments() override { return {}; }
    TableChange create_table(int, const TableDraft&) override { throw AuthError(503, "DB"); }
    EntityChange delete_table(int, int) override { throw AuthError(503, "DB"); }
    WallChange create_wall(int, const WallDraft&) override { throw AuthError(503, "DB"); }
    EntityChange delete_wall(int, int) override { throw AuthError(503, "DB"); }
    GroupChange create_group(int, const std::string&) override { throw AuthError(503, "DB"); }
    EntityChange delete_group(int, int) override { throw AuthError(503, "DB"); }
    EntityChange add_table_to_group(int, int, int) override { throw AuthError(503, "DB"); }
    EntityChange remove_table_from_group(int, int, int) override { throw AuthError(503, "DB"); }
    std::optional<TableUpdate> update_table_geometry(int, int, const GeometryPatch&) override {
        return std::nullopt;
    }
    std::optional<WallUpdate> update_wall_geometry(int, int, const GeometryPatch&) override {
        return std::nullopt;
    }
    void record_activity(const Activity& activity) override {
        if (fail_activity) throw std::runtime_error("activity failure");
        Activity stored = activity;
        stored.id = next_activity_id++;
        stored.created_at = "2026-11-26T12:00:00Z";
        activity_store.push_back(stored);
    }
    std::vector<Activity> activities(int limit) override {
        std::vector<Activity> rows(activity_store.rbegin(), activity_store.rend());
        if (static_cast<int>(rows.size()) > limit)
            rows.resize(static_cast<std::size_t>(limit));
        return rows;
    }
};
CatalogProduct catalog_product(int id, const std::string& name, long long value,
    bool active, const std::vector<int>& halls,
    const std::optional<std::string>& description, const std::string& category_name,
    bool category_special, const std::vector<CatalogIngredient>& ingredients) {
    CatalogProduct product;
    product.id = id;
    product.name = name;
    product.value = value;
    product.active = active;
    product.menu_id = 1;
    product.category_id = 2;
    product.hall_ids = halls;
    product.updated_at = "x";
    product.description = description;
    product.category_name = category_name;
    product.category_special = category_special;
    product.ingredients = ingredients;
    return product;
}
class FakeOrders final : public OrdersRepository {
public:
    std::vector<Hall> halls{{1, "Comedor", false, true, 4},
        {2, "Reservado", true, true, 2}, {3, "Terraza", false, false, 1}};
    std::map<int, int> tables{{31, 1}, {32, 1}, {41, 2}};
    std::vector<Order> orders;
    std::vector<CatalogProduct> products{
        catalog_product(5, "Café", 3500, true, {1, 2}, std::nullopt, "Bebidas",
            false, {{1, "Leche"}, {2, "Azúcar"}}),
        catalog_product(6, "Té", 2000, true, {2}, std::nullopt, "Bebidas",
            false, {{2, "Azúcar"}}),
        catalog_product(7, "Agua", 1000, false, {1}, std::nullopt, "Bebidas",
            false, {}),
        catalog_product(9, "Postre", 1500, true, {1}, std::nullopt, "Postres",
            true, {{3, "Crema"}}),
        catalog_product(10, "Extra", 500, true, {1}, std::nullopt, "Extras",
            true, {{4, "Salsa"}})};
    CatalogProduct* find_product(int product_id, int hall_id) {
        auto found = std::find_if(products.begin(), products.end(),
            [&](const CatalogProduct& candidate) {
                return candidate.id == product_id && candidate.active &&
                    std::find(candidate.hall_ids.begin(), candidate.hall_ids.end(),
                        hall_id) != candidate.hall_ids.end();
            });
        return found == products.end() ? nullptr : &*found;
    }
    static void require_ingredients(const CatalogProduct& product,
        const std::vector<int>& removed) {
        for (int ingredient : removed) {
            bool found = std::any_of(product.ingredients.begin(), product.ingredients.end(),
                [&](const CatalogIngredient& candidate) {
                    return candidate.id == ingredient;
                });
            if (!found) throw AuthError(422, "VALIDATION_ERROR");
        }
    }
    int next_order = 1, next_item = 100, next_payment = 1, next_account = 1;
    long long version(int hall_id) const {
        for (const auto& hall : halls)
            if (hall.id == hall_id) return hall.orders_version;
        return 0;
    }
    Hall hall(int id) const {
        for (const auto& hall : halls) if (hall.id == id) return hall;
        throw AuthError(404, "HALL_NOT_FOUND");
    }
    Order* find(int id) {
        for (auto& order : orders) if (order.id == id) return &order;
        return nullptr;
    }
    static void refresh(Order& order) {
        if (order.status != OrderStatus::Closed) order.status = derived_order_status(order.items);
    }
    OrderChange change(int id, bool effective, bool created = false) {
        auto* order = find(id);
        if (!order) throw AuthError(404, "ORDER_NOT_FOUND");
        if (effective) halls[index(order->hall_id)].orders_version++;
        return OrderChange{*order, 4, 2, version(order->hall_id), effective, created};
    }
    std::size_t index(int hall_id) const {
        for (std::size_t i = 0; i < halls.size(); ++i)
            if (halls[i].id == hall_id) return i;
        throw AuthError(404, "HALL_NOT_FOUND");
    }
    std::optional<OrdersSnapshot> orders_snapshot(int, int hall_id) override {
        OrdersSnapshot snapshot;
        try { snapshot.hall = hall(hall_id); }
        catch (const AuthError&) { return std::nullopt; }
        snapshot.orders_version = version(hall_id);
        for (const auto& order : orders)
            if (order.hall_id == hall_id && order.status != OrderStatus::Closed)
                snapshot.orders.push_back(order);
        return snapshot;
    }
    std::optional<HallProducts> products_for_hall(int, int hall_id) override {
        HallProducts result;
        try { result.hall = hall(hall_id); }
        catch (const AuthError&) { return std::nullopt; }
        for (const auto& product : products)
            if (product.active &&
                std::find(product.hall_ids.begin(), product.hall_ids.end(), hall_id) !=
                    product.hall_ids.end())
                result.products.push_back(product);
        std::sort(result.products.begin(), result.products.end(),
            [](const CatalogProduct& left, const CatalogProduct& right) {
                return left.name != right.name ? left.name < right.name : left.id < right.id;
            });
        return result;
    }
    std::optional<OrderWithHall> order_with_hall(int, int order_id) override {
        auto* order = find(order_id);
        if (!order) return std::nullopt;
        return OrderWithHall{hall(order->hall_id), *order};
    }
    std::optional<OrderHistory> order_history(int, int hall_id,
        std::optional<OrderStatus> status, int limit,
        std::optional<std::string> from,
        std::optional<std::string> to,
        std::optional<std::string> payment_method) override {
        OrderHistory history;
        try { history.hall = hall(hall_id); }
        catch (const AuthError&) { return std::nullopt; }
        for (const auto& order : orders) {
            if (order.hall_id != hall_id || (status && order.status != *status))
                continue;
            if (from || to) {
                if (!order.closed_at) continue;
                if (from && *order.closed_at < *from) continue;
                if (to && *order.closed_at >= *to) continue;
            }
            if (payment_method) {
                bool matches = order.payment_method &&
                    *order.payment_method == *payment_method;
                for (const auto& payment : order.payments)
                    if (payment.method == *payment_method) matches = true;
                if (!matches) continue;
            }
            history.orders.push_back(order);
        }
        std::sort(history.orders.begin(), history.orders.end(),
            [&](const Order& left, const Order& right) {
                auto key = [&](const Order& order) {
                    return status && *status == OrderStatus::Closed
                        ? *order.closed_at
                        : order.closed_at ? *order.closed_at : order.opened_at;
                };
                if (key(left) != key(right)) return key(left) > key(right);
                return left.id > right.id;
            });
        if (static_cast<int>(history.orders.size()) > limit)
            history.orders.resize(static_cast<std::size_t>(limit));
        return history;
    }
    std::optional<OrderHistorySummary> order_history_summary(int hall_id) override {
        try { (void)hall(hall_id); }
        catch (const AuthError&) { return std::nullopt; }
        OrderHistorySummary summary{hall_id, 0, 0, 0};
        for (const auto& order : orders) {
            if (order.hall_id != hall_id) continue;
            if (order.status == OrderStatus::Waiting) ++summary.waiting;
            else if (order.status == OrderStatus::Eating) ++summary.eating;
            else ++summary.closed;
        }
        return summary;
    }
    OrderChange create_table_order(int hall_id, int table_id, int user_id) override {
        (void)hall(hall_id);
        if (!tables.count(table_id) || tables[table_id] != hall_id)
            throw AuthError(404, "TABLE_NOT_FOUND");
        for (const auto& order : orders)
            if (order.hall_id == hall_id && order.table_id == table_id &&
                order.status != OrderStatus::Closed)
                return OrderChange{order, 4, 2, version(hall_id), false, false};
        Order order;
        order.id = next_order++;
        order.hall_id = hall_id;
        order.table_id = table_id;
        order.opened_by = user_id;
        order.opened_at = "2026-11-26T12:00:00Z";
        orders.push_back(order);
        return change(order.id, true, true);
    }
    OrderChange create_external_order(int hall_id,
        const std::optional<std::string>& customer_name, int user_id) override {
        (void)hall(hall_id);
        Order order;
        order.id = next_order++;
        order.hall_id = hall_id;
        order.external = true;
        order.customer_name = customer_name;
        order.opened_by = user_id;
        order.opened_at = "2026-11-26T12:00:00Z";
        orders.push_back(order);
        return change(order.id, true, true);
    }
    Order* open(int id) {
        auto* order = find(id);
        if (!order) throw AuthError(404, "ORDER_NOT_FOUND");
        if (order->status == OrderStatus::Closed) throw AuthError(409, "ORDER_CLOSED");
        return order;
    }
    OrderChange add_item(int order_id, int product_id, int quantity) override {
        return add_item(order_id, AddItemCommand{product_id, quantity, std::nullopt, {}, std::nullopt});
    }
    OrderItem make_item(int product_id, int quantity, const CatalogProduct& product,
        const std::optional<std::string>& specifications,
        const std::optional<int>& parent_id, const std::vector<int>& removed) {
        OrderItem line;
        line.id = next_item++;
        line.product_id = product_id;
        line.product_name = product.name;
        line.unit_value = product.value;
        line.quantity = quantity;
        line.delivered_quantity = 0;
        line.specifications = specifications;
        line.parent_order_item_id = parent_id;
        line.removed_ingredient_ids = removed;
        line.category_name = product.category_name;
        line.category_special = product.category_special;
        return line;
    }
    OrderChange add_item(int order_id, const AddItemCommand& command) override {
        auto* order = open(order_id);
        if (!order->accounts.empty()) throw AuthError(409, "ACCOUNTS_EXIST");
        auto* product = find_product(command.product_id, order->hall_id);
        if (!product) throw AuthError(422, "PRODUCT_UNAVAILABLE");
        require_ingredients(*product, command.removed_ingredient_ids);
        if (command.parent_item_id) {
            auto* parent = item(*order, *command.parent_item_id);
            if (parent->category_special || !product->category_special)
                throw AuthError(422, "VALIDATION_ERROR");
        }
        order->items.push_back(make_item(command.product_id, command.quantity,
            *product, command.specifications, command.parent_item_id,
            command.removed_ingredient_ids));
        refresh(*order);
        return change(order_id, true);
    }
    OrderChange add_items_batch(int order_id, const BatchAddCommand& command) override {
        auto* order = open(order_id);
        if (!order->accounts.empty()) throw AuthError(409, "ACCOUNTS_EXIST");
        // Validate the whole batch before inserting anything.
        std::vector<const CatalogProduct*> selected;
        for (std::size_t index = 0; index < command.items.size(); ++index) {
            const auto& item_command = command.items[index];
            auto* product = find_product(item_command.product_id, order->hall_id);
            if (!product) throw AuthError(422, "PRODUCT_UNAVAILABLE");
            require_ingredients(*product, item_command.removed_ingredient_ids);
            if (item_command.parent_index) {
                if (*item_command.parent_index < 0 ||
                    static_cast<std::size_t>(*item_command.parent_index) >= index)
                    throw AuthError(422, "VALIDATION_ERROR");
                if (selected[*item_command.parent_index]->category_special ||
                    !product->category_special)
                    throw AuthError(422, "VALIDATION_ERROR");
            }
            selected.push_back(product);
        }
        if (command.description_present) order->description = command.description;
        std::vector<int> ids;
        for (std::size_t index = 0; index < command.items.size(); ++index) {
            const auto& item_command = command.items[index];
            std::optional<int> parent_id;
            if (item_command.parent_index)
                parent_id = ids[static_cast<std::size_t>(*item_command.parent_index)];
            auto line = make_item(item_command.product_id, item_command.quantity,
                *selected[index], item_command.specifications, parent_id,
                item_command.removed_ingredient_ids);
            ids.push_back(line.id);
            order->items.push_back(line);
        }
        refresh(*order);
        return change(order_id, true);
    }
    OrderItem* item(Order& order, int item_id) {
        for (auto& item : order.items) if (item.id == item_id) return &item;
        throw AuthError(404, "ITEM_NOT_FOUND");
    }
    OrderChange update_item_quantity(int order_id, int item_id, int quantity) override {
        UpdateItemCommand command;
        command.quantity = quantity;
        return update_item(order_id, item_id, command);
    }
    OrderChange update_order(int order_id,
        const UpdateOrderCommand& command) override {
        auto* order = open(order_id);
        if (order->description == command.description) return change(order_id, false);
        order->description = command.description;
        return change(order_id, true);
    }
    OrderChange update_item(int order_id, int item_id,
        const UpdateItemCommand& command) override {
        auto* order = open(order_id);
        if (!order->accounts.empty()) throw AuthError(409, "ACCOUNTS_EXIST");
        auto* line = item(*order, item_id);
        int quantity = command.quantity.value_or(line->quantity);
        if (quantity < line->delivered_quantity)
            throw AuthError(409, "ITEM_ALREADY_DELIVERED");
        std::vector<int> removed = command.removed_ingredients_present
            ? command.removed_ingredient_ids : line->removed_ingredient_ids;
        if (command.removed_ingredients_present) {
            auto* product = find_product(line->product_id, order->hall_id);
            if (!product) throw AuthError(422, "VALIDATION_ERROR");
            require_ingredients(*product, removed);
        }
        auto specifications = command.specifications_present
            ? command.specifications : line->specifications;
        auto parent_id = command.parent_present
            ? command.parent_item_id : line->parent_order_item_id;
        if (command.parent_present && parent_id) {
            if (*parent_id == item_id) throw AuthError(422, "VALIDATION_ERROR");
            auto* parent = item(*order, *parent_id);
            if (parent->category_special || !line->category_special)
                throw AuthError(422, "VALIDATION_ERROR");
        }
        bool changed = quantity != line->quantity ||
            specifications != line->specifications ||
            parent_id != line->parent_order_item_id ||
            removed != line->removed_ingredient_ids;
        if (!changed) return change(order_id, false);
        line->quantity = quantity;
        line->specifications = specifications;
        line->parent_order_item_id = parent_id;
        line->removed_ingredient_ids = removed;
        refresh(*order);
        return change(order_id, true);
    }
    OrderChange undo_delivery(int order_id, int item_id) override {
        auto* order = open(order_id);
        auto* line = item(*order, item_id);
        if (line->delivered_quantity < 1)
            throw AuthError(409, "ITEM_NOT_DELIVERED");
        --line->delivered_quantity;
        refresh(*order);
        return change(order_id, true);
    }
    OrderChange remove_item(int order_id, int item_id) override {
        auto* order = open(order_id);
        if (!order->accounts.empty()) throw AuthError(409, "ACCOUNTS_EXIST");
        auto* line = item(*order, item_id);
        if (line->delivered_quantity != 0) throw AuthError(409, "ITEM_ALREADY_DELIVERED");
        for (const auto& candidate : order->items)
            if (candidate.parent_order_item_id == item_id)
                throw AuthError(409, "ITEM_HAS_CHILDREN");
        order->items.erase(std::remove_if(order->items.begin(), order->items.end(),
            [&](const OrderItem& candidate) { return candidate.id == item_id; }),
            order->items.end());
        refresh(*order);
        return change(order_id, true);
    }
    OrderChange deliver(int order_id, int item_id, int quantity) override {
        auto* order = open(order_id);
        auto* line = item(*order, item_id);
        if (quantity > line->quantity - line->delivered_quantity)
            throw AuthError(422, "INVALID_DELIVERY");
        line->delivered_quantity += quantity;
        refresh(*order);
        return change(order_id, true);
    }
    OrderChange deliver_all(int order_id) override {
        auto* order = open(order_id);
        bool effective = false;
        for (auto& line : order->items)
            if (line.delivered_quantity < line.quantity) {
                line.delivered_quantity = line.quantity;
                effective = true;
            }
        refresh(*order);
        return change(order_id, effective);
    }
    OrderChange transfer(int order_id, int table_id) override {
        auto* order = open(order_id);
        if (order->external || !order->table_id) throw AuthError(422, "VALIDATION_ERROR");
        if (*order->table_id == table_id) return change(order_id, false);
        if (!tables.count(table_id) || tables[table_id] != order->hall_id)
            throw AuthError(404, "TABLE_NOT_FOUND");
        for (const auto& other : orders)
            if (other.id != order_id && other.table_id == table_id &&
                other.status != OrderStatus::Closed)
                throw AuthError(409, "TABLE_OCCUPIED");
        order->table_id = table_id;
        return change(order_id, true);
    }
    OrderChange pay(int order_id, const PaymentCommand& command, int user_id) override {
        auto* order = open(order_id);
        if (!order->accounts.empty()) throw AuthError(409, "ACCOUNTS_REQUIRED");
        auto remaining = order_remaining(*order);
        if (command.amount < 1) throw AuthError(422, "VALIDATION_ERROR");
        if (command.amount > remaining) throw AuthError(422, "PAYMENT_EXCEEDS_TOTAL");
        auto payment = cash_or_exact(command.method, command.amount + command.tip,
            command.tip, command.tendered);
        order->payments.push_back({next_payment++, command.method, command.amount,
            user_id, "2026-11-26T13:00:00Z", std::nullopt, payment.tip,
            payment.tendered, payment.change});
        if (command.amount == remaining) close_values(*order, user_id, command.method);
        return change(order_id, true);
    }
    OrderChange close(int order_id, int user_id, const CloseCommand& command) override {
        auto* order = find(order_id);
        if (!order) throw AuthError(404, "ORDER_NOT_FOUND");
        if (order->status == OrderStatus::Closed) return change(order_id, false);
        if (!order->accounts.empty()) {
            for (const auto& account : order->accounts)
                if (account.status == AccountStatus::Open)
                    throw AuthError(409, "ACCOUNTS_OPEN");
            if (order_accounts_total(*order) != order_total(*order))
                throw AuthError(422, "ACCOUNTS_INCOMPLETE");
            close_values(*order, user_id, std::nullopt);
            return change(order_id, true);
        }
        auto remaining = order_remaining(*order);
        if (remaining > 0) {
            if (!command.payment_method) throw AuthError(422, "PAYMENT_METHOD_REQUIRED");
            auto payment = cash_or_exact(*command.payment_method,
                remaining + command.tip, command.tip, command.tendered);
            order->payments.push_back({next_payment++, *command.payment_method,
                remaining, user_id, "2026-11-26T13:00:00Z", std::nullopt,
                payment.tip, payment.tendered, payment.change});
        } else if (command.tip > 0 || command.tendered) {
            throw AuthError(422, "VALIDATION_ERROR");
        }
        close_values(*order, user_id, command.payment_method);
        return change(order_id, true);
    }
    OrderAccount* account(Order& order, int account_id) {
        for (auto& candidate : order.accounts)
            if (candidate.id == account_id) return &candidate;
        throw AuthError(404, "ACCOUNT_NOT_FOUND");
    }
    OrderChange create_account(int order_id, const CreateAccountCommand& command,
        int user_id) override {
        auto* order = open(order_id);
        for (const auto& payment : order->payments)
            if (!payment.account_id) throw AuthError(409, "ORDER_HAS_PAYMENTS");
        long long subtotal = 0;
        if (command.kind == AccountKind::Amount) {
            subtotal = command.amount.value_or(0);
            if (subtotal < 1) throw AuthError(422, "VALIDATION_ERROR");
        } else {
            std::map<int, int> assigned;
            for (const auto& existing : order->accounts)
                for (const auto& item : existing.items)
                    assigned[item.order_item_id] += item.quantity;
            for (const auto& item : command.items) {
                auto line = std::find_if(order->items.begin(), order->items.end(),
                    [&](const OrderItem& candidate) {
                        return candidate.id == item.order_item_id;
                    });
                if (line == order->items.end() ||
                    assigned[item.order_item_id] + item.quantity > line->quantity)
                    throw AuthError(422, "VALIDATION_ERROR");
                assigned[item.order_item_id] += item.quantity;
                subtotal += line->unit_value * item.quantity;
            }
        }
        if (order_accounts_total(*order) + subtotal > order_total(*order))
            throw AuthError(422, "VALIDATION_ERROR");
        OrderAccount created;
        created.id = next_account++;
        created.kind = command.kind;
        created.amount = command.amount;
        created.items = command.items;
        order->accounts.push_back(created);
        return change(order_id, true);
    }
    OrderChange delete_account(int order_id, int account_id, int user_id) override {
        auto* order = open(order_id);
        auto* target = account(*order, account_id);
        if (target->status == AccountStatus::Paid) throw AuthError(409, "ACCOUNT_PAID");
        order->accounts.erase(order->accounts.begin() +
            (target - order->accounts.data()));
        return change(order_id, true);
    }
    OrderChange pay_account(int order_id, int account_id,
        const AccountPaymentCommand& command, int user_id) override {
        auto* order = open(order_id);
        auto* target = account(*order, account_id);
        if (target->status == AccountStatus::Paid) throw AuthError(409, "ACCOUNT_PAID");
        auto subtotal = account_subtotal(*order, *target);
        auto payment = cash_or_exact(command.method, subtotal + command.tip,
            command.tip, command.tendered);
        order->payments.push_back({next_payment++, command.method, subtotal,
            user_id, "2026-11-26T13:00:00Z", account_id, payment.tip,
            payment.tendered, payment.change});
        target->status = AccountStatus::Paid;
        target->paid_at = "2026-11-26T13:00:00Z";
        auto all_paid = std::all_of(order->accounts.begin(), order->accounts.end(),
            [](const OrderAccount& candidate) {
                return candidate.status == AccountStatus::Paid;
            });
        if (all_paid && order_total_paid(*order) == order_total(*order))
            close_values(*order, user_id, command.method);
        return change(order_id, true);
    }
    static void close_values(Order& order, int user_id,
        const std::optional<std::string>& method) {
        order.status = OrderStatus::Closed;
        order.closed_at = "2026-11-26T13:00:00Z";
        order.closed_by = user_id;
        order.payment_method = method;
    }
    static OrderPayment cash_or_exact(const std::string& method, long long due,
        long long tip, const std::optional<long long>& tendered) {
        if (method == "cash") {
            if (tendered && *tendered < due) throw AuthError(422, "VALIDATION_ERROR");
            return {0, method, 0, 0, {}, std::nullopt, tip, tendered,
                tendered ? *tendered - due : 0};
        }
        if (tendered && *tendered != due) throw AuthError(422, "VALIDATION_ERROR");
        return {0, method, 0, 0, {}, std::nullopt, tip, tendered, 0};
    }
};
class FakePublisher final : public EventPublisher {
public:
    std::vector<Json::Value> events;
    void publish(const Json::Value& event) override { events.push_back(event); }
};
drogon::HttpRequestPtr request(const fixture::Session& session, const std::string& token,
    const std::string& path, drogon::HttpMethod method, const std::string& verb,
    const std::string& body = "{}") {
    auto value = drogon::HttpRequest::newHttpRequest();
    value->setPath(path);
    value->setMethod(method);
    value->addHeader("Authorization", "DPoP " + token);
    value->addHeader("DPoP", session.proof(token, verb, path,
        "orders-" + std::to_string(reinterpret_cast<std::uintptr_t>(value.get()))));
    if (method != drogon::Delete) {
        value->addHeader("Content-Type", "application/json");
        value->setBody(body);
    }
    return value;
}
int status(const drogon::HttpResponsePtr& value) {
    return static_cast<int>(value->statusCode());
}
void expect_error(const drogon::HttpResponsePtr& value, int expected, const std::string& code) {
    if (status(value) != expected ||
        (*value->getJsonObject())["error"].asString() != code)
        throw std::runtime_error("unexpected error (expected " +
            std::to_string(expected) + " " + code + "): " +
            std::to_string(status(value)) + " " +
            (*value->getJsonObject())["error"].asString());
    check(value->getHeader("cache-control") == "no-store");
}
void expect_ok(const drogon::HttpResponsePtr& value, int expected) {
    if (status(value) != expected)
        throw std::runtime_error("unexpected status: expected " +
            std::to_string(expected) + " got " + std::to_string(status(value)) +
            " " + (*value->getJsonObject())["error"].asString());
    check(value->getHeader("cache-control") == "no-store");
}
}  // namespace
int main() {
    try {
        fixture::Session session;
        FakeHalls rooms;
        FakeOrders orders;
        FakePublisher publisher;
        WorkerPool workers(1, 8);
        Security security(session.public_key(), "test", "issuer", "https://example.test",
            [&] { return session.now; }, 60);
        HttpController controller(security, rooms, orders, workers,
            [&] { return session.now; }, publisher);
        auto admin = session.token();
        auto waiter = session.token("waiter", "operational", 7);

        expect_ok(controller.handle(request(session, waiter,
            "/api/v1/operation/halls/1/products", drogon::Get, "GET")), 200);
        auto products = controller.handle(request(session, waiter,
            "/api/v1/operation/halls/1/products", drogon::Get, "GET"))->getJsonObject();
        check((*products)["hallId"].asInt() == 1 && (*products)["products"].size() == 3);
        check((*products)["products"][0]["id"].asInt() == 5);
        check((*products)["products"][0]["categoryName"] == "Bebidas" &&
            (*products)["products"][0]["categorySpecial"].isBool() &&
            (*products)["products"][0]["ingredients"].size() == 2 &&
            (*products)["products"][0]["ingredients"][0]["name"] == "Leche");
        expect_error(controller.handle(request(session, waiter,
            "/api/v1/operation/halls/3/products", drogon::Get, "GET")), 403, "HALL_FORBIDDEN");
        expect_error(controller.handle(request(session, waiter,
            "/api/v1/operation/halls/999/orders", drogon::Get, "GET")), 404, "HALL_NOT_FOUND");

        // Create/reuse a table order: 201 then 200, one version and one event.
        auto activities_before_create = rooms.activity_store.size();
        auto created = controller.handle(request(session, waiter,
            "/api/v1/operation/halls/1/tables/31/orders", drogon::Post, "POST"));
        expect_ok(created, 201);
        auto order_id = (*created->getJsonObject())["order"]["id"].asInt();
        check((*created->getJsonObject())["order"]["tableId"].asInt() == 31);
        check((*created->getJsonObject())["order"]["status"] == "waiting");
        check(orders.version(1) == 5 && publisher.events.size() == 1);
        check(rooms.activity_store.size() == activities_before_create + 1);
        check(rooms.activity_store.back().type == "Pedidos" &&
            rooms.activity_store.back().hall_id == 1 &&
            rooms.activity_store.back().author_name == "Usuario #7" &&
            rooms.activity_store.back().modification.find(std::to_string(order_id)) !=
                std::string::npos);
        check(publisher.events[0]["kind"] == "order.created" &&
            publisher.events[0]["entityId"].asInt() == order_id &&
            publisher.events[0]["ordersVersion"].asInt64() == 5 &&
            publisher.events[0]["fields"]["order"]["id"].asInt() == order_id);
        auto reused = controller.handle(request(session, waiter,
            "/api/v1/operation/halls/1/tables/31/orders", drogon::Post, "POST"));
        expect_ok(reused, 200);
        check((*reused->getJsonObject())["order"]["id"].asInt() == order_id);
        check(orders.version(1) == 5 && publisher.events.size() == 1);
        check(rooms.activity_store.size() == activities_before_create + 1);

        // External order.
        auto external = controller.handle(request(session, admin,
            "/api/v1/operation/halls/2/orders", drogon::Post, "POST",
            R"({"external":true,"customerName":"Mostrador"})"));
        expect_ok(external, 201);
        auto external_id = (*external->getJsonObject())["order"]["id"].asInt();
        check((*external->getJsonObject())["order"]["external"].asBool());
        check((*external->getJsonObject())["order"]["tableId"].isNull());
        check(orders.version(2) == 3 && publisher.events.back()["kind"] == "order.created");

        // Items: unavailable product, add, quantity and delivery rules.
        auto base = "/api/v1/operation/orders/" + std::to_string(order_id);
        expect_error(controller.handle(request(session, waiter, base + "/items",
            drogon::Post, "POST", R"({"productId":7,"quantity":1})")),
            422, "PRODUCT_UNAVAILABLE");
        auto added = controller.handle(request(session, waiter, base + "/items",
            drogon::Post, "POST", R"({"productId":5,"quantity":2})"));
        expect_ok(added, 200);
        auto item_id = (*added->getJsonObject())["order"]["items"][0]["id"].asInt();
        check((*added->getJsonObject())["order"]["total"].asInt64() == 7000);
        check(publisher.events.back()["kind"] == "order.item_added" &&
            publisher.events.back()["fields"]["order"]["items"].size() == 1);
        auto item_path = base + "/items/" + std::to_string(item_id);
        expect_error(controller.handle(request(session, waiter, item_path + "/deliver",
            drogon::Post, "POST", R"({"quantity":3})")), 422, "INVALID_DELIVERY");
        expect_ok(controller.handle(request(session, waiter, item_path + "/deliver",
            drogon::Post, "POST", R"({"quantity":2})")), 200);
        expect_error(controller.handle(request(session, waiter, item_path,
            drogon::Patch, "PATCH", R"({"quantity":1})")), 409, "ITEM_ALREADY_DELIVERED");
        expect_error(controller.handle(request(session, waiter, item_path,
            drogon::Delete, "DELETE")), 409, "ITEM_ALREADY_DELIVERED");
        auto patched = controller.handle(request(session, waiter, item_path,
            drogon::Patch, "PATCH", R"({"quantity":3})"));
        expect_ok(patched, 200);
        check(publisher.events.back()["kind"] == "order.item_updated");
        check(orders.find(order_id)->status == OrderStatus::Waiting);

        // deliver-all reaches eating, then a new line returns to waiting.
        auto delivered = controller.handle(request(session, waiter, base + "/deliver-all",
            drogon::Post, "POST"));
        expect_ok(delivered, 200);
        check((*delivered->getJsonObject())["order"]["status"] == "eating");
        check(publisher.events.back()["kind"] == "order.delivered");
        auto events = publisher.events.size();
        expect_ok(controller.handle(request(session, waiter, base + "/deliver-all",
            drogon::Post, "POST")), 200);
        check(publisher.events.size() == events);
        auto waiting_again = controller.handle(request(session, waiter, base + "/items",
            drogon::Post, "POST", R"({"productId":5,"quantity":1})"));
        expect_ok(waiting_again, 200);
        check((*waiting_again->getJsonObject())["order"]["status"] == "waiting");
        auto extra_item = (*waiting_again->getJsonObject())["order"]["items"].size() - 1;
        auto extra_id = (*waiting_again->getJsonObject())["order"]["items"][extra_item]["id"].asInt();
        auto removed = controller.handle(request(session, waiter,
            base + "/items/" + std::to_string(extra_id), drogon::Delete, "DELETE"));
        expect_ok(removed, 200);
        check((*removed->getJsonObject())["order"]["status"] == "eating");
        check(publisher.events.back()["kind"] == "order.item_removed");

        // Transfer: same table no-op, occupied table conflict, free table works.
        auto occupied = controller.handle(request(session, waiter,
            "/api/v1/operation/halls/1/tables/32/orders", drogon::Post, "POST"));
        expect_ok(occupied, 201);
        auto occupied_id = (*occupied->getJsonObject())["order"]["id"].asInt();
        auto before_transfer = orders.version(1);
        auto events_before = publisher.events.size();
        auto same = controller.handle(request(session, waiter, base + "/transfer",
            drogon::Post, "POST", R"({"tableId":31})"));
        expect_ok(same, 200);
        check(orders.version(1) == before_transfer && publisher.events.size() == events_before);
        expect_error(controller.handle(request(session, waiter, base + "/transfer",
            drogon::Post, "POST", R"({"tableId":32})")), 409, "TABLE_OCCUPIED");
        // Free the second table and transfer between tables. A v1.1 close with
        // no pending amount is idempotent, so the occupied order gets a line
        // and pays it before closing.
        expect_ok(controller.handle(request(session, waiter,
            "/api/v1/operation/orders/" + std::to_string(occupied_id) + "/items",
            drogon::Post, "POST", R"({"productId":5,"quantity":1})")), 200);
        expect_ok(controller.handle(request(session, waiter,
            "/api/v1/operation/orders/" + std::to_string(occupied_id) + "/close",
            drogon::Post, "POST", R"({"paymentMethod":"cash"})")), 200);
        auto moved = controller.handle(request(session, waiter, base + "/transfer",
            drogon::Post, "POST", R"({"tableId":32})"));
        expect_ok(moved, 200);
        check((*moved->getJsonObject())["order"]["tableId"].asInt() == 32);
        check(publisher.events.back()["kind"] == "order.transferred");
        expect_error(controller.handle(request(session, waiter, base + "/transfer",
            drogon::Post, "POST", R"({"tableId":999})")), 404, "TABLE_NOT_FOUND");

        // Close is idempotent, frees the table and publishes once.
        auto closing_version = orders.version(1);
        auto closed = controller.handle(request(session, waiter, base + "/close",
            drogon::Post, "POST", R"({"paymentMethod":"cash"})"));
        expect_ok(closed, 200);
        check((*closed->getJsonObject())["order"]["status"] == "closed");
        check((*closed->getJsonObject())["order"]["closedBy"].asInt() == 7);
        check((*closed->getJsonObject())["order"]["paymentMethod"] == "cash");
        check((*closed->getJsonObject())["order"]["payments"].size() == 1);
        check((*closed->getJsonObject())["order"]["totalPaid"].asInt64() ==
            (*closed->getJsonObject())["order"]["total"].asInt64());
        check((*closed->getJsonObject())["order"]["remaining"].asInt64() == 0);
        check(orders.version(1) == closing_version + 1);
        check(publisher.events.back()["kind"] == "order.closed");
        auto closed_events = publisher.events.size();
        auto reopened = controller.handle(request(session, waiter,
            "/api/v1/operation/halls/1/tables/32/orders", drogon::Post, "POST"));
        expect_ok(reopened, 201);
        check((*reopened->getJsonObject())["order"]["id"].asInt() != order_id);
        auto events_after_reopen = publisher.events.size();
        auto again = controller.handle(request(session, waiter, base + "/close",
            drogon::Post, "POST"));
        expect_ok(again, 200);
        check(orders.version(1) == closing_version + 2 &&  // one close + one create
            publisher.events.size() == events_after_reopen);

        // Snapshot only lists open orders and carries ordersVersion; a closed
        // order remains readable through GET /orders/{id}.
        auto snapshot = controller.handle(request(session, waiter,
            "/api/v1/operation/halls/1/orders", drogon::Get, "GET"));
        expect_ok(snapshot, 200);
        auto body = *snapshot->getJsonObject();
        check(body["hallId"].asInt() == 1 && body["ordersVersion"].asInt64() == orders.version(1));
        check(body["orders"].size() == 1);
        check(body["orders"][0]["id"].asInt() != order_id);
        auto read = controller.handle(request(session, waiter, base, drogon::Get, "GET"));
        expect_ok(read, 200);
        check((*read->getJsonObject())["order"]["status"] == "closed");
        expect_error(controller.handle(request(session, waiter,
            "/api/v1/operation/orders/999", drogon::Get, "GET")), 404, "ORDER_NOT_FOUND");
        expect_error(controller.handle(request(session, waiter, base + "/items",
            drogon::Post, "POST", R"({"productId":5,"quantity":1})")),
            409, "ORDER_CLOSED");

        // A waiter is denied a hidden hall even when assigned; admin keeps it.
        expect_error(controller.handle(request(session, waiter,
            "/api/v1/operation/orders/" + std::to_string(external_id) + "/close",
            drogon::Post, "POST")), 403, "HALL_FORBIDDEN");
        expect_ok(controller.handle(request(session, admin,
            "/api/v1/operation/halls/2/products", drogon::Get, "GET")), 200);
        expect_error(controller.handle(request(session, admin,
            "/api/v1/operation/orders/999/items", drogon::Post, "POST",
            R"({"productId":5,"quantity":1})")), 404, "ORDER_NOT_FOUND");

        // Cobro v1.1: partial payments, automatic close and event selection.
        auto payments_base = orders.version(1);
        auto payment_order = controller.handle(request(session, waiter,
            "/api/v1/operation/halls/1/orders", drogon::Post, "POST",
            R"({"external":true,"customerName":"Pagos"})"));
        expect_ok(payment_order, 201);
        auto payment_id = (*payment_order->getJsonObject())["order"]["id"].asInt();
        auto payment_path = "/api/v1/operation/orders/" + std::to_string(payment_id);
        expect_ok(controller.handle(request(session, waiter, payment_path + "/items",
            drogon::Post, "POST", R"({"productId":5,"quantity":1})")), 200);
        expect_ok(controller.handle(request(session, waiter, payment_path + "/items",
            drogon::Post, "POST", R"({"productId":5,"quantity":1})")), 200);
        check(orders.version(1) == payments_base + 3);
        auto partial_base = orders.version(1);
        auto partial_events = publisher.events.size();
        auto partial_payment = controller.handle(request(session, waiter,
            payment_path + "/payments", drogon::Post, "POST",
            R"({"method":"cash","amount":2000})"));
        expect_ok(partial_payment, 200);
        auto partial_order = (*partial_payment->getJsonObject())["order"];
        check(partial_order["status"] == "waiting");
        check(partial_order["total"].asInt64() == 7000 &&
            partial_order["totalPaid"].asInt64() == 2000 &&
            partial_order["remaining"].asInt64() == 5000);
        check(partial_order["payments"].size() == 1 &&
            partial_order["payments"][0]["method"] == "cash" &&
            partial_order["payments"][0]["amount"].asInt64() == 2000 &&
            partial_order["payments"][0]["createdBy"].asInt() == 7);
        check(orders.version(1) == partial_base + 1 &&
            publisher.events.size() == partial_events + 1);
        check(publisher.events.back()["kind"] == "order.payment_added" &&
            publisher.events.back()["entityId"].asInt() == payment_id &&
            publisher.events.back()["ordersVersion"].asInt64() == partial_base + 1 &&
            publisher.events.back()["fields"]["order"]["payments"].size() == 1);

        auto after_partial = orders.version(1);
        auto after_partial_events = publisher.events.size();
        expect_error(controller.handle(request(session, waiter,
            payment_path + "/payments", drogon::Post, "POST",
            R"({"method":"cash","amount":5001})")), 422, "PAYMENT_EXCEEDS_TOTAL");
        expect_error(controller.handle(request(session, waiter,
            payment_path + "/payments", drogon::Post, "POST",
            R"({"method":"cash","amount":0})")), 400, "INVALID_JSON");
        expect_error(controller.handle(request(session, waiter,
            payment_path + "/payments", drogon::Post, "POST",
            R"({"method":"","amount":1})")), 400, "VALIDATION_ERROR");
        check(orders.version(1) == after_partial &&
            publisher.events.size() == after_partial_events);

        auto completing = controller.handle(request(session, waiter,
            payment_path + "/payments", drogon::Post, "POST",
            R"({"method":"card","amount":5000})"));
        expect_ok(completing, 200);
        auto paid_order = (*completing->getJsonObject())["order"];
        check(paid_order["status"] == "closed" &&
            paid_order["totalPaid"].asInt64() == 7000 &&
            paid_order["remaining"].asInt64() == 0 &&
            paid_order["paymentMethod"] == "card");
        check(paid_order["payments"].size() == 2 &&
            paid_order["payments"][1]["amount"].asInt64() == 5000);
        check(publisher.events.back()["kind"] == "order.closed" &&
            publisher.events.back()["fields"]["order"]["payments"].size() == 2);
        expect_error(controller.handle(request(session, waiter,
            payment_path + "/payments", drogon::Post, "POST",
            R"({"method":"cash","amount":1})")), 409, "ORDER_CLOSED");
        auto paid_events = publisher.events.size();
        auto paid_version = orders.version(1);
        expect_ok(controller.handle(request(session, waiter, payment_path + "/close",
            drogon::Post, "POST")), 200);
        check(orders.version(1) == paid_version &&
            publisher.events.size() == paid_events);

        // Close pays the remainder, requires a method only when there is a
        // pending amount, and is idempotent once closed.
        auto close_order = controller.handle(request(session, waiter,
            "/api/v1/operation/halls/1/orders", drogon::Post, "POST",
            R"({"external":true,"customerName":"Cierre"})"));
        expect_ok(close_order, 201);
        auto close_id = (*close_order->getJsonObject())["order"]["id"].asInt();
        auto close_path = "/api/v1/operation/orders/" + std::to_string(close_id);
        expect_ok(controller.handle(request(session, waiter, close_path + "/items",
            drogon::Post, "POST", R"({"productId":5,"quantity":1})")), 200);
        auto close_base = orders.version(1);
        auto close_events_before = publisher.events.size();
        expect_error(controller.handle(request(session, waiter, close_path + "/close",
            drogon::Post, "POST")), 422, "PAYMENT_METHOD_REQUIRED");
        check(orders.version(1) == close_base &&
            publisher.events.size() == close_events_before);
        auto remainder = controller.handle(request(session, waiter, close_path + "/close",
            drogon::Post, "POST", R"({"paymentMethod":"cash"})"));
        expect_ok(remainder, 200);
        auto remainder_order = (*remainder->getJsonObject())["order"];
        check(remainder_order["status"] == "closed" &&
            remainder_order["totalPaid"].asInt64() == 3500 &&
            remainder_order["remaining"].asInt64() == 0 &&
            remainder_order["payments"].size() == 1 &&
            remainder_order["payments"][0]["amount"].asInt64() == 3500);
        check(orders.version(1) == close_base + 1 &&
            publisher.events.back()["kind"] == "order.closed");
        auto remainder_events = publisher.events.size();
        auto remainder_version = orders.version(1);
        expect_ok(controller.handle(request(session, waiter, close_path + "/close",
            drogon::Post, "POST", R"({"paymentMethod":"card"})")), 200);
        check(orders.version(1) == remainder_version &&
            publisher.events.size() == remainder_events);

        // An open zero-total order counts as fully paid when closed: it
        // closes, frees its table, bumps the version and publishes
        // order.closed. Closing it again is the idempotent no-op.
        auto empty_order = controller.handle(request(session, waiter,
            "/api/v1/operation/halls/1/tables/31/orders", drogon::Post, "POST"));
        expect_ok(empty_order, 201);
        auto empty_id = (*empty_order->getJsonObject())["order"]["id"].asInt();
        check((*empty_order->getJsonObject())["order"]["total"].asInt64() == 0 &&
            (*empty_order->getJsonObject())["order"]["totalPaid"].asInt64() == 0 &&
            (*empty_order->getJsonObject())["order"]["remaining"].asInt64() == 0);
        auto empty_path = "/api/v1/operation/orders/" + std::to_string(empty_id);
        auto empty_version = orders.version(1);
        auto empty_events = publisher.events.size();
        auto empty_close = controller.handle(request(session, waiter,
            empty_path + "/close", drogon::Post, "POST"));
        expect_ok(empty_close, 200);
        auto empty_closed = (*empty_close->getJsonObject())["order"];
        check(empty_closed["status"] == "closed" &&
            empty_closed["closedBy"].asInt() == 7 &&
            empty_closed["totalPaid"].asInt64() == 0 &&
            empty_closed["remaining"].asInt64() == 0 &&
            empty_closed["payments"].empty());
        check(orders.version(1) == empty_version + 1 &&
            publisher.events.size() == empty_events + 1);
        check(publisher.events.back()["kind"] == "order.closed" &&
            publisher.events.back()["entityId"].asInt() == empty_id &&
            publisher.events.back()["fields"]["order"]["status"] == "closed");
        auto empty_again = controller.handle(request(session, waiter,
            empty_path + "/close", drogon::Post, "POST"));
        expect_ok(empty_again, 200);
        check(orders.version(1) == empty_version + 1 &&
            publisher.events.size() == empty_events + 1);
        auto empty_freed = controller.handle(request(session, waiter,
            "/api/v1/operation/halls/1/tables/31/orders", drogon::Post, "POST"));
        expect_ok(empty_freed, 201);
        check((*empty_freed->getJsonObject())["order"]["id"].asInt() != empty_id);

        // Recent history: closed orders newest first, limit 1..200 and the
        // same visibility rule as the open snapshot.
        orders.products.push_back({8, "Plato", 1000, true, 1, 2, {3}, "x"});
        int newest_history_id = 0;
        for (int index = 0; index < 3; ++index) {
            auto created = controller.handle(request(session, admin,
                "/api/v1/operation/halls/3/orders", drogon::Post, "POST",
                R"({"external":true})"));
            expect_ok(created, 201);
            auto id = (*created->getJsonObject())["order"]["id"].asInt();
            newest_history_id = std::max(newest_history_id, id);
            expect_ok(controller.handle(request(session, admin,
                "/api/v1/operation/orders/" + std::to_string(id) + "/items",
                drogon::Post, "POST", R"({"productId":8,"quantity":1})")), 200);
            expect_ok(controller.handle(request(session, admin,
                "/api/v1/operation/orders/" + std::to_string(id) + "/close",
                drogon::Post, "POST", R"({"paymentMethod":"cash"})")), 200);
        }
        auto history = controller.handle(request(session, admin,
            "/api/v1/operation/halls/3/orders/history", drogon::Get, "GET"));
        expect_ok(history, 200);
        auto history_body = *history->getJsonObject();
        check(history_body["hallId"].asInt() == 3 &&
            history_body["orders"].size() == 3);
        check(history_body["orders"][0]["id"].asInt() == newest_history_id);
        check(history_body["orders"][0]["status"] == "closed" &&
            history_body["orders"][0]["remaining"].asInt64() == 0 &&
            history_body["orders"][0]["payments"].size() == 1);
        check(history_body["orders"][0]["id"].asInt() >
            history_body["orders"][1]["id"].asInt() &&
            history_body["orders"][1]["id"].asInt() >
            history_body["orders"][2]["id"].asInt());
        auto limited_request = request(session, admin,
            "/api/v1/operation/halls/3/orders/history", drogon::Get, "GET");
        limited_request->setQueryParameter("limit", "2");
        auto limited_history = controller.handle(limited_request);
        expect_ok(limited_history, 200);
        check((*limited_history->getJsonObject())["orders"].size() == 2 &&
            (*limited_history->getJsonObject())["orders"][0]["id"].asInt() ==
                newest_history_id);
        for (const auto* bad : {"0", "201", "abc"}) {
            auto invalid_request = request(session, admin,
                "/api/v1/operation/halls/3/orders/history", drogon::Get, "GET");
            invalid_request->setQueryParameter("limit", bad);
            expect_error(controller.handle(invalid_request), 400, "VALIDATION_ERROR");
        }
        expect_error(controller.handle(request(session, waiter,
            "/api/v1/operation/halls/3/orders/history", drogon::Get, "GET")),
            403, "HALL_FORBIDDEN");
        expect_error(controller.handle(request(session, admin,
            "/api/v1/operation/halls/999/orders/history", drogon::Get, "GET")),
            404, "HALL_NOT_FOUND");

        // History status filter and administrative summary. Hall 3 keeps three
        // closed orders; add one delivered (eating) external order.
        auto eating_created = controller.handle(request(session, admin,
            "/api/v1/operation/halls/3/orders", drogon::Post, "POST",
            R"({"external":true,"customerName":"Cocina"})"));
        expect_ok(eating_created, 201);
        auto eating_id = (*eating_created->getJsonObject())["order"]["id"].asInt();
        expect_ok(controller.handle(request(session, admin,
            "/api/v1/operation/orders/" + std::to_string(eating_id) + "/items",
            drogon::Post, "POST", R"({"productId":8,"quantity":1})")), 200);
        expect_ok(controller.handle(request(session, admin,
            "/api/v1/operation/orders/" + std::to_string(eating_id) + "/deliver-all",
            drogon::Post, "POST")), 200);
        check(orders.find(eating_id)->status == OrderStatus::Eating);

        auto summary = controller.handle(request(session, admin,
            "/api/v1/operation/halls/3/orders/history/summary", drogon::Get, "GET"));
        expect_ok(summary, 200);
        auto summary_body = *summary->getJsonObject();
        check(summary_body["hallId"].asInt() == 3 &&
            summary_body["waiting"].asInt() == 0 &&
            summary_body["eating"].asInt() == 1 &&
            summary_body["closed"].asInt() == 3);
        expect_error(controller.handle(request(session, waiter,
            "/api/v1/operation/halls/1/orders/history/summary", drogon::Get, "GET")),
            403, "ADMIN_REQUIRED");
        expect_error(controller.handle(request(session, admin,
            "/api/v1/operation/halls/999/orders/history/summary", drogon::Get, "GET")),
            404, "HALL_NOT_FOUND");
        expect_error(controller.handle(request(session, admin,
            "/api/v1/operation/halls/zero/orders/history/summary", drogon::Get, "GET")),
            404, "HALL_NOT_FOUND");

        auto filtered = [&](const std::string& status, const std::string& limit = "") {
            auto value = request(session, admin,
                "/api/v1/operation/halls/3/orders/history", drogon::Get, "GET");
            value->setQueryParameter("status", status);
            if (!limit.empty()) value->setQueryParameter("limit", limit);
            return controller.handle(value);
        };
        expect_ok(filtered("closed"), 200);
        check((*filtered("closed")->getJsonObject())["orders"].size() == 3);
        auto eating_history = filtered("eating");
        expect_ok(eating_history, 200);
        check((*eating_history->getJsonObject())["orders"].size() == 1 &&
            (*eating_history->getJsonObject())["orders"][0]["id"].asInt() == eating_id &&
            (*eating_history->getJsonObject())["orders"][0]["status"] == "eating" &&
            (*eating_history->getJsonObject())["orders"][0]["items"].size() == 1 &&
            (*eating_history->getJsonObject())["orders"][0]["remaining"].asInt64() == 1000);
        auto waiting_history = filtered("waiting");
        expect_ok(waiting_history, 200);
        check((*waiting_history->getJsonObject())["orders"].empty());
        auto all_history = filtered("all");
        expect_ok(all_history, 200);
        auto all_orders = (*all_history->getJsonObject())["orders"];
        check(all_orders.size() == 4 &&
            all_orders[0]["status"] == "closed" &&
            all_orders[3]["id"].asInt() == eating_id &&
            all_orders[3]["status"] == "eating");
        check(all_orders[0]["id"].asInt() > all_orders[1]["id"].asInt() &&
            all_orders[1]["id"].asInt() > all_orders[2]["id"].asInt() &&
            all_orders[0]["payments"].size() == 1 &&
            all_orders[0]["totalPaid"].asInt64() == all_orders[0]["total"].asInt64());
        auto all_limited = filtered("all", "1");
        expect_ok(all_limited, 200);
        check((*all_limited->getJsonObject())["orders"].size() == 1);
        for (const auto* bad : {"pending", "ALL"})
            expect_error(filtered(bad), 400, "VALIDATION_ERROR");
        for (const auto* bad : {"0", "201"})
            expect_error(filtered("all", bad), 400, "VALIDATION_ERROR");
        auto forbidden = request(session, waiter,
            "/api/v1/operation/halls/3/orders/history", drogon::Get, "GET");
        forbidden->setQueryParameter("status", "all");
        expect_error(controller.handle(forbidden), 403, "HALL_FORBIDDEN");

        // Split accounts, tips and change (v1.2). A products split pays every
        // account once, with tip reported apart from the applied amount.
        auto split_created = controller.handle(request(session, waiter,
            "/api/v1/operation/halls/1/orders", drogon::Post, "POST",
            R"({"external":true,"customerName":"Cuentas"})"));
        expect_ok(split_created, 201);
        auto split_id = (*split_created->getJsonObject())["order"]["id"].asInt();
        auto split_path = "/api/v1/operation/orders/" + std::to_string(split_id);
        expect_ok(controller.handle(request(session, waiter, split_path + "/items",
            drogon::Post, "POST", R"({"productId":5,"quantity":2})")), 200);
        auto split_item = orders.find(split_id)->items[0].id;
        auto split_events = publisher.events.size();
        auto split_version = orders.version(1);
        auto first_account = controller.handle(request(session, waiter,
            split_path + "/accounts", drogon::Post, "POST",
            "{\"kind\":\"products\",\"items\":[{\"itemId\":" +
                std::to_string(split_item) + ",\"quantity\":1}]}"));
        expect_ok(first_account, 200);
        auto first_account_id =
            (*first_account->getJsonObject())["order"]["accounts"][0]["id"].asInt();
        auto first_body = (*first_account->getJsonObject())["order"];
        check(first_body["accounts"].size() == 1 &&
            first_body["accounts"][0]["kind"] == "products" &&
            first_body["accounts"][0]["subtotal"].asInt64() == 3500 &&
            first_body["accountsTotal"].asInt64() == 3500 &&
            first_body["unassigned"].asInt64() == 3500 &&
            first_body["totalTip"].asInt64() == 0);
        check(orders.version(1) == split_version + 1 &&
            publisher.events.back()["kind"] == "order.accounts_changed" &&
            publisher.events.back()["entityId"].asInt() == split_id &&
            publisher.events.back()["fields"]["order"]["accounts"].size() == 1);
        expect_error(controller.handle(request(session, waiter, split_path + "/items",
            drogon::Post, "POST", R"({"productId":5,"quantity":1})")),
            409, "ACCOUNTS_EXIST");
        expect_error(controller.handle(request(session, waiter, split_path + "/items/" +
            std::to_string(split_item), drogon::Patch, "PATCH",
            R"({"quantity":1})")), 409, "ACCOUNTS_EXIST");
        expect_error(controller.handle(request(session, waiter, split_path + "/accounts",
            drogon::Post, "POST", R"({"kind":"amount","amount":5000})")),
            422, "VALIDATION_ERROR");
        auto second_account = controller.handle(request(session, waiter,
            split_path + "/accounts", drogon::Post, "POST",
            "{\"kind\":\"products\",\"items\":[{\"itemId\":" +
                std::to_string(split_item) + ",\"quantity\":1}]}"));
        expect_ok(second_account, 200);
        auto second_account_id =
            (*second_account->getJsonObject())["order"]["accounts"][1]["id"].asInt();
        check((*second_account->getJsonObject())["order"]["accountsTotal"].asInt64() == 7000 &&
            (*second_account->getJsonObject())["order"]["unassigned"].asInt64() == 0);
        expect_error(controller.handle(request(session, waiter, split_path + "/accounts",
            drogon::Post, "POST",
            "{\"kind\":\"products\",\"items\":[{\"itemId\":" +
                std::to_string(split_item) + ",\"quantity\":1}]}")),
            422, "VALIDATION_ERROR");

        auto paid_account = controller.handle(request(session, waiter,
            split_path + "/accounts/" + std::to_string(first_account_id) + "/pay",
            drogon::Post, "POST",
            R"({"method":"cash","tip":500,"tendered":5000})"));
        expect_ok(paid_account, 200);
        auto paid_body = (*paid_account->getJsonObject())["order"];
        check(paid_body["status"] == "waiting" &&
            paid_body["totalPaid"].asInt64() == 3500 &&
            paid_body["remaining"].asInt64() == 3500 &&
            paid_body["totalTip"].asInt64() == 500);
        check(paid_body["payments"].size() == 1 &&
            paid_body["payments"][0]["accountId"].asInt() == first_account_id &&
            paid_body["payments"][0]["amount"].asInt64() == 3500 &&
            paid_body["payments"][0]["tip"].asInt64() == 500 &&
            paid_body["payments"][0]["tendered"].asInt64() == 5000 &&
            paid_body["payments"][0]["change"].asInt64() == 1000);
        check(publisher.events.back()["kind"] == "order.account_paid");
        expect_error(controller.handle(request(session, waiter,
            split_path + "/accounts/" + std::to_string(first_account_id),
            drogon::Delete, "DELETE")), 409, "ACCOUNT_PAID");
        auto split_paid_events = publisher.events.size();
        auto paid_split_version = orders.version(1);
        auto closing_split = controller.handle(request(session, waiter,
            split_path + "/accounts/" + std::to_string(second_account_id) + "/pay",
            drogon::Post, "POST", R"({"method":"card","tip":0})"));
        expect_ok(closing_split, 200);
        auto closing_body = (*closing_split->getJsonObject())["order"];
        check(closing_body["status"] == "closed" &&
            closing_body["totalPaid"].asInt64() == 7000 &&
            closing_body["remaining"].asInt64() == 0 &&
            closing_body["totalTip"].asInt64() == 500 &&
            closing_body["payments"][1]["change"].asInt64() == 0);
        check(orders.version(1) == paid_split_version + 1 &&
            publisher.events.size() == split_paid_events + 1 &&
            publisher.events.back()["kind"] == "order.closed");
        expect_ok(controller.handle(request(session, waiter, split_path + "/close",
            drogon::Post, "POST")), 200);
        check(orders.version(1) == paid_split_version + 1 &&
            publisher.events.size() == split_paid_events + 1);

        // A direct payment overpays only through the cash tendered, reports
        // change and never makes the tip part of the applied amount.
        auto direct_created = controller.handle(request(session, waiter,
            "/api/v1/operation/halls/1/orders", drogon::Post, "POST",
            R"({"external":true,"customerName":"Propina"})"));
        expect_ok(direct_created, 201);
        auto direct_id = (*direct_created->getJsonObject())["order"]["id"].asInt();
        auto direct_path = "/api/v1/operation/orders/" + std::to_string(direct_id);
        expect_ok(controller.handle(request(session, waiter, direct_path + "/items",
            drogon::Post, "POST", R"({"productId":5,"quantity":1})")), 200);
        auto direct_partial = controller.handle(request(session, waiter,
            direct_path + "/payments", drogon::Post, "POST",
            R"({"method":"cash","amount":2000,"tip":100,"tendered":3000})"));
        expect_ok(direct_partial, 200);
        auto direct_body = (*direct_partial->getJsonObject())["order"];
        check(direct_body["totalPaid"].asInt64() == 2000 &&
            direct_body["remaining"].asInt64() == 1500 &&
            direct_body["totalTip"].asInt64() == 100 &&
            direct_body["payments"][0]["change"].asInt64() == 900);
        expect_error(controller.handle(request(session, waiter, direct_path + "/accounts",
            drogon::Post, "POST", R"({"kind":"amount","amount":1500})")),
            409, "ORDER_HAS_PAYMENTS");
        expect_error(controller.handle(request(session, waiter, direct_path + "/payments",
            drogon::Post, "POST", R"({"method":"card","amount":1500,"tendered":1400})")),
            422, "VALIDATION_ERROR");
        auto direct_exact = controller.handle(request(session, waiter,
            direct_path + "/payments", drogon::Post, "POST",
            R"({"method":"card","amount":1500,"tip":100,"tendered":1600})"));
        expect_ok(direct_exact, 200);
        check((*direct_exact->getJsonObject())["order"]["status"] == "closed" &&
            (*direct_exact->getJsonObject())["order"]["totalTip"].asInt64() == 200 &&
            publisher.events.back()["kind"] == "order.closed");

        // An amount account can complete a previously paid split, while a
        // split order never accepts direct payments and close enforces the
        // whole account total.
        auto amount_created = controller.handle(request(session, waiter,
            "/api/v1/operation/halls/1/orders", drogon::Post, "POST",
            R"({"external":true,"customerName":"Importe"})"));
        expect_ok(amount_created, 201);
        auto amount_id = (*amount_created->getJsonObject())["order"]["id"].asInt();
        auto amount_path = "/api/v1/operation/orders/" + std::to_string(amount_id);
        expect_ok(controller.handle(request(session, waiter, amount_path + "/items",
            drogon::Post, "POST", R"({"productId":5,"quantity":1})")), 200);
        auto amount_account = controller.handle(request(session, waiter,
            amount_path + "/accounts", drogon::Post, "POST",
            R"({"kind":"amount","amount":2000})"));
        expect_ok(amount_account, 200);
        auto amount_account_id =
            (*amount_account->getJsonObject())["order"]["accounts"][0]["id"].asInt();
        expect_error(controller.handle(request(session, waiter, amount_path + "/payments",
            drogon::Post, "POST", R"({"method":"cash","amount":2000})")),
            409, "ACCOUNTS_REQUIRED");
        expect_ok(controller.handle(request(session, waiter,
            amount_path + "/accounts/" + std::to_string(amount_account_id) + "/pay",
            drogon::Post, "POST", R"({"method":"cash"})")), 200);
        expect_error(controller.handle(request(session, waiter, amount_path + "/close",
            drogon::Post, "POST")), 422, "ACCOUNTS_INCOMPLETE");
        auto remainder_account = controller.handle(request(session, waiter,
            amount_path + "/accounts", drogon::Post, "POST",
            R"({"kind":"amount","amount":1500})"));
        expect_ok(remainder_account, 200);
        auto remainder_account_id =
            (*remainder_account->getJsonObject())["order"]["accounts"][1]["id"].asInt();
        auto amount_closed = controller.handle(request(session, waiter,
            amount_path + "/accounts/" + std::to_string(remainder_account_id) + "/pay",
            drogon::Post, "POST", R"({"method":"transfer"})"));
        expect_ok(amount_closed, 200);
        check((*amount_closed->getJsonObject())["order"]["status"] == "closed" &&
            (*amount_closed->getJsonObject())["order"]["remaining"].asInt64() == 0);

        auto open_split = controller.handle(request(session, waiter,
            "/api/v1/operation/halls/1/orders", drogon::Post, "POST",
            R"({"external":true,"customerName":"Abierta"})"));
        expect_ok(open_split, 201);
        auto open_split_id = (*open_split->getJsonObject())["order"]["id"].asInt();
        auto open_split_path = "/api/v1/operation/orders/" +
            std::to_string(open_split_id);
        expect_ok(controller.handle(request(session, waiter, open_split_path + "/items",
            drogon::Post, "POST", R"({"productId":5,"quantity":1})")), 200);
        expect_ok(controller.handle(request(session, waiter, open_split_path + "/accounts",
            drogon::Post, "POST", R"({"kind":"amount","amount":1000})")), 200);
        expect_error(controller.handle(request(session, waiter, open_split_path + "/close",
            drogon::Post, "POST")), 409, "ACCOUNTS_OPEN");
        expect_error(controller.handle(request(session, waiter, open_split_path +
            "/accounts/999", drogon::Delete, "DELETE")), 404, "ACCOUNT_NOT_FOUND");
        expect_error(controller.handle(request(session, waiter, open_split_path +
            "/accounts", drogon::Post, "POST", R"({"kind":"amount","amount":0})")),
            400, "INVALID_JSON");

        auto hidden_order = controller.handle(request(session, admin,
            "/api/v1/operation/halls/3/orders", drogon::Post, "POST",
            R"({"external":true})"));
        expect_ok(hidden_order, 201);
        auto hidden_id = (*hidden_order->getJsonObject())["order"]["id"].asInt();
        expect_error(controller.handle(request(session, waiter,
            "/api/v1/operation/orders/" + std::to_string(hidden_id) + "/accounts",
            drogon::Post, "POST", R"({"kind":"amount","amount":1})")),
            403, "HALL_FORBIDDEN");

        // Customization: notes, removed ingredients, parent/child lines,
        // batch all-or-nothing, PATCH, undo delivery and history filters.
        auto custom_created = controller.handle(request(session, waiter,
            "/api/v1/operation/halls/1/orders", drogon::Post, "POST",
            R"({"external":true,"customerName":"Personalización"})"));
        expect_ok(custom_created, 201);
        auto custom_id = (*custom_created->getJsonObject())["order"]["id"].asInt();
        auto custom_base = "/api/v1/operation/orders/" + std::to_string(custom_id);
        auto custom_parent = controller.handle(request(session, waiter,
            custom_base + "/items", drogon::Post, "POST",
            R"({"productId":5,"quantity":2,"specifications":"  sin hielo  ",
                "removedIngredientIds":[1]})"));
        expect_ok(custom_parent, 200);
        auto custom_order = (*custom_parent->getJsonObject())["order"];
        auto parent_item = custom_order["items"][0]["id"].asInt();
        check(custom_order["items"][0]["specifications"] == "sin hielo" &&
            custom_order["items"][0]["removedIngredientIds"].size() == 1 &&
            custom_order["items"][0]["removedIngredientIds"][0].asInt() == 1 &&
            custom_order["items"][0]["parentOrderItemId"].isNull() &&
            custom_order["items"][0]["categoryName"] == "Bebidas" &&
            !custom_order["items"][0]["categorySpecial"].asBool());
        // A child needs an explicit parent id.
        auto custom_child = controller.handle(request(session, waiter,
            custom_base + "/items", drogon::Post, "POST",
            "{\"productId\":9,\"quantity\":1,\"removedIngredientIds\":[3],"
            "\"parentItemId\":" + std::to_string(parent_item) + "}"));
        expect_ok(custom_child, 200);
        auto child_item = (*custom_child->getJsonObject())["order"]["items"][1]["id"].asInt();
        check((*custom_child->getJsonObject())["order"]["items"][1]
            ["parentOrderItemId"].asInt() == parent_item &&
            (*custom_child->getJsonObject())["order"]["items"][1]
                ["categorySpecial"].asBool() &&
            (*custom_child->getJsonObject())["order"]["items"][1]
                ["categoryName"] == "Postres");
        expect_error(controller.handle(request(session, waiter,
            custom_base + "/items", drogon::Post, "POST",
            R"({"productId":9,"quantity":1,"removedIngredientIds":[2]})")),
            422, "VALIDATION_ERROR");
        expect_error(controller.handle(request(session, waiter,
            custom_base + "/items", drogon::Post, "POST",
            R"({"productId":5,"quantity":1,"parentItemId":)" +
                std::to_string(parent_item) + "}")),
            422, "VALIDATION_ERROR");
        expect_error(controller.handle(request(session, waiter,
            custom_base + "/items", drogon::Post, "POST",
            "{\"productId\":9,\"quantity\":1,\"parentItemId\":" +
                std::to_string(child_item) + "}")),
            422, "VALIDATION_ERROR");
        expect_error(controller.handle(request(session, waiter,
            custom_base + "/items", drogon::Post, "POST",
            R"({"productId":9,"quantity":1,"parentItemId":999})")),
            404, "ITEM_NOT_FOUND");
        expect_error(controller.handle(request(session, waiter,
            custom_base + "/items/" + std::to_string(parent_item),
            drogon::Delete, "DELETE")), 409, "ITEM_HAS_CHILDREN");

        // The order-level note is patched independently from its lines.
        auto noted = controller.handle(request(session, waiter, custom_base,
            drogon::Patch, "PATCH", R"({"description":"  sin sal  "})"));
        expect_ok(noted, 200);
        check((*noted->getJsonObject())["order"]["description"] == "sin sal" &&
            publisher.events.back()["kind"] == "order.updated");
        auto events_with_note = publisher.events.size();
        auto note_version = orders.version(1);
        auto same_note = controller.handle(request(session, waiter, custom_base,
            drogon::Patch, "PATCH", R"({"description":"sin sal"})"));
        expect_ok(same_note, 200);
        check(orders.version(1) == note_version &&
            publisher.events.size() == events_with_note);
        auto cleared_note = controller.handle(request(session, waiter, custom_base,
            drogon::Patch, "PATCH", R"({"description":null})"));
        expect_ok(cleared_note, 200);
        check((*cleared_note->getJsonObject())["order"]["description"].isNull() &&
            publisher.events.back()["kind"] == "order.updated");
        expect_error(controller.handle(request(session, waiter, custom_base,
            drogon::Patch, "PATCH", R"({"description":"x","extra":1})")),
            400, "INVALID_JSON");
        expect_error(controller.handle(request(session, waiter, custom_base,
            drogon::Patch, "PATCH", R"({"description":1})")),
            400, "INVALID_JSON");
        expect_error(controller.handle(request(session, waiter,
            "/api/v1/operation/orders/" + std::to_string(external_id),
            drogon::Patch, "PATCH", R"({"description":"x"})")),
            403, "HALL_FORBIDDEN");

        // Batch add updates the note and links parentIndex in one transaction.
        auto batch_created = controller.handle(request(session, waiter,
            "/api/v1/operation/halls/1/orders", drogon::Post, "POST",
            R"({"external":true,"customerName":"Lote"})"));
        expect_ok(batch_created, 201);
        auto batch_id = (*batch_created->getJsonObject())["order"]["id"].asInt();
        auto batch_base = "/api/v1/operation/orders/" + std::to_string(batch_id);
        auto batch = controller.handle(request(session, waiter,
            batch_base + "/items/batch", drogon::Post, "POST",
            R"({"description":"  mesa 4  ","items":[
                {"productId":5,"quantity":1,"specifications":"sin azúcar",
                 "removedIngredientIds":[2]},
                {"productId":9,"quantity":2,"parentIndex":0,
                 "removedIngredientIds":[3]}]})"));
        expect_ok(batch, 200);
        auto batch_body = (*batch->getJsonObject())["order"];
        check(batch_body["description"] == "mesa 4" &&
            batch_body["items"].size() == 2 &&
            batch_body["items"][1]["parentOrderItemId"].asInt() ==
                batch_body["items"][0]["id"].asInt() &&
            batch_body["items"][0]["specifications"] == "sin azúcar" &&
            publisher.events.back()["kind"] == "order.item_added");
        auto batch_items = batch_body["items"].size();
        expect_error(controller.handle(request(session, waiter,
            batch_base + "/items/batch", drogon::Post, "POST",
            R"({"items":[{"productId":5,"quantity":1},
                          {"productId":7,"quantity":1}]})")),
            422, "PRODUCT_UNAVAILABLE");
        check((*controller.handle(request(session, waiter, batch_base,
            drogon::Get, "GET"))->getJsonObject())["order"]["items"].size() ==
            batch_items);
        expect_error(controller.handle(request(session, waiter,
            batch_base + "/items/batch", drogon::Post, "POST",
            R"({"items":[{"productId":9,"quantity":1,"parentIndex":0}]})")),
            422, "VALIDATION_ERROR");
        expect_error(controller.handle(request(session, waiter,
            batch_base + "/items/batch", drogon::Post, "POST",
            R"({"items":[{"productId":9,"quantity":1},
                          {"productId":10,"quantity":1,"parentIndex":0}]})")),
            422, "VALIDATION_ERROR");

        // PATCH revalidates quantity, ingredients and parentage; undo delivery
        // restores waiting and rejects a line with nothing delivered.
        auto patch_item = batch_body["items"][0]["id"].asInt();
        auto patched_child = controller.handle(request(session, waiter,
            batch_base + "/items/" + std::to_string(batch_body["items"][1]["id"].asInt()),
            drogon::Patch, "PATCH", R"({"specifications":"tibio"})"));
        expect_ok(patched_child, 200);
        check((*patched_child->getJsonObject())["order"]["items"][1]
            ["specifications"] == "tibio" &&
            publisher.events.back()["kind"] == "order.item_updated");
        expect_error(controller.handle(request(session, waiter,
            batch_base + "/items/" + std::to_string(patch_item),
            drogon::Patch, "PATCH", R"({"removedIngredientIds":[3]})")),
            422, "VALIDATION_ERROR");
        expect_error(controller.handle(request(session, waiter,
            batch_base + "/items/" + std::to_string(patch_item),
            drogon::Patch, "PATCH",
            R"({"parentItemId":)" + std::to_string(patch_item) + "}")),
            422, "VALIDATION_ERROR");
        expect_error(controller.handle(request(session, waiter,
            batch_base + "/items/" + std::to_string(patch_item),
            drogon::Patch, "PATCH", R"({"extra":1})")), 400, "INVALID_JSON");
        auto undo_path = batch_base + "/items/" + std::to_string(patch_item) +
            "/undo-delivery";
        expect_error(controller.handle(request(session, waiter, undo_path,
            drogon::Post, "POST")), 409, "ITEM_NOT_DELIVERED");
        expect_ok(controller.handle(request(session, waiter,
            batch_base + "/items/" + std::to_string(patch_item) + "/deliver",
            drogon::Post, "POST", R"({"quantity":1})")), 200);
        auto undone = controller.handle(request(session, waiter, undo_path,
            drogon::Post, "POST"));
        expect_ok(undone, 200);
        check((*undone->getJsonObject())["order"]["items"][0]
                ["deliveredQuantity"].asInt() == 0 &&
            (*undone->getJsonObject())["order"]["status"] == "waiting" &&
            publisher.events.back()["kind"] == "order.delivery_undone");

        // History date and payment method filters keep the status, limit and
        // authorization rules; invalid bounds never reach PostgreSQL.
        auto history_request = [&](const std::string& from = "",
            const std::string& to = "", const std::string& method = "") {
            auto value = request(session, admin,
                "/api/v1/operation/halls/3/orders/history", drogon::Get, "GET");
            if (!from.empty()) value->setQueryParameter("from", from);
            if (!to.empty()) value->setQueryParameter("to", to);
            if (!method.empty()) value->setQueryParameter("paymentMethod", method);
            return controller.handle(value);
        };
        auto filtered_by_method = history_request("", "", "cash");
        expect_ok(filtered_by_method, 200);
        check((*filtered_by_method->getJsonObject())["orders"].size() == 3);
        auto no_method = history_request("", "", "bitcoin");
        expect_ok(no_method, 200);
        check((*no_method->getJsonObject())["orders"].empty());
        auto future_history = history_request("2999-01-01T00:00:00Z", "", "");
        expect_ok(future_history, 200);
        check((*future_history->getJsonObject())["orders"].empty());
        auto past_history = history_request("", "2000-01-01T00:00:00Z", "");
        expect_ok(past_history, 200);
        check((*past_history->getJsonObject())["orders"].empty());
        for (const auto* bad : {"2026-13-01T00:00:00Z", "yesterday",
                 "2026-11-26T00:00:00+00:00"})
            expect_error(history_request(bad, "", ""), 400, "VALIDATION_ERROR");
        auto long_method = std::string(41, 'x');
        expect_error(history_request("", "", long_method), 400, "VALIDATION_ERROR");
        auto denied_history = request(session, waiter,
            "/api/v1/operation/halls/3/orders/history", drogon::Get, "GET");
        denied_history->setQueryParameter("paymentMethod", "cash");
        expect_error(controller.handle(denied_history), 403, "HALL_FORBIDDEN");

        // Versions includes ordersVersion for the hall (the split fake mirrors
        // the authoritative value produced by the order repository).
        rooms.halls_store[0].orders_version = orders.version(1);
        auto versions = controller.handle(request(session, admin,
            "/api/v1/operation/halls/1/versions", drogon::Get, "GET"));
        expect_ok(versions, 200);
        check((*versions->getJsonObject())["ordersVersion"].asInt64() == orders.version(1));
        std::cout << "orders http passed\n";
    } catch (const std::exception& error) {
        std::cerr << error.what() << '\n';
        return 1;
    }
}
