#pragma once
#include "domain.h"
#include <optional>
#include <string>
namespace operation {
// Result of a committed order command. `effective` is false for an idempotent
// no-op (reused table order, transfer to the same table, close of a closed
// order or a delivery with nothing pending); no event is published then.
struct OrderChange {
    Order order;
    long long layout_version = 1;
    long long permissions_version = 1;
    long long orders_version = 1;
    bool effective = true;
    bool created = false;
};

// Persistence port for orders and the catalog projection read model. The
// controller decides authorization from the Hall summary; every mutation
// re-checks existence and occupancy inside one transaction.
class OrdersRepository {
public:
    virtual ~OrdersRepository() = default;
    // Open orders and the hall summary in one consistent snapshot.
    virtual std::optional<OrdersSnapshot> orders_snapshot(int user_id, int hall_id) = 0;
    // Active products whose effective hall list contains this hall, ordered by
    // name and id, plus the hall summary for authorization.
    virtual std::optional<HallProducts> products_for_hall(int user_id, int hall_id) = 0;
    // Any order (open or closed) with its hall summary, for scoped reads and
    // authorization before order-scoped commands.
    virtual std::optional<OrderWithHall> order_with_hall(int user_id, int order_id) = 0;
    // Orders of one hall filtered by status, newest first. Closed uses
    // closed_at DESC, id DESC; all/open statuses use
    // COALESCE(closed_at, opened_at) DESC, id DESC. Nullopt means every status.
    // Limited to 1..200 rows. Nullopt result means the hall does not exist.
    virtual std::optional<OrderHistory> order_history(
        int user_id, int hall_id, std::optional<OrderStatus> status, int limit,
        std::optional<std::string> from = std::nullopt,
        std::optional<std::string> to = std::nullopt,
        std::optional<std::string> payment_method = std::nullopt) = 0;
    // Counts of every order of the hall by status. Nullopt means the hall does
    // not exist.
    virtual std::optional<OrderHistorySummary> order_history_summary(int hall_id) = 0;
    virtual OrderChange create_table_order(int hall_id, int table_id, int user_id) = 0;
    virtual OrderChange create_external_order(int hall_id,
        const std::optional<std::string>& customer_name, int user_id) = 0;
    virtual OrderChange add_item(int order_id, int product_id, int quantity) = 0;
    // Full add. The default keeps existing repositories source-compatible:
    // implementations that ignore customization are only used by unrelated
    // tests, never by the HTTP transport, which calls this overload.
    virtual OrderChange add_item(int order_id, const AddItemCommand& command) {
        return add_item(order_id, command.product_id, command.quantity);
    }
    virtual OrderChange add_items_batch(int order_id, const BatchAddCommand& command) {
        (void)order_id; (void)command;
        throw AuthError(503, "DATABASE_UNAVAILABLE");
    }
    virtual OrderChange update_item_quantity(int order_id, int item_id, int quantity) = 0;
    virtual OrderChange update_order(int order_id,
        const UpdateOrderCommand& command) {
        (void)order_id; (void)command;
        throw AuthError(503, "DATABASE_UNAVAILABLE");
    }
    virtual OrderChange update_item(int order_id, int item_id,
        const UpdateItemCommand& command) {
        if (!command.quantity) throw AuthError(422, "VALIDATION_ERROR");
        return update_item_quantity(order_id, item_id, *command.quantity);
    }
    virtual OrderChange undo_delivery(int order_id, int item_id) {
        (void)order_id; (void)item_id;
        throw AuthError(503, "DATABASE_UNAVAILABLE");
    }
    virtual OrderChange remove_item(int order_id, int item_id) = 0;
    virtual OrderChange deliver(int order_id, int item_id, int quantity) = 0;
    virtual OrderChange deliver_all(int order_id) = 0;
    virtual OrderChange transfer(int order_id, int table_id) = 0;
    // Collect one payment on an order without accounts. The transaction locks
    // the hall, the order and its payments; overpaying the applied amount is
    // rejected with PAYMENT_EXCEEDS_TOTAL. Card/transfer require an exact
    // tendered; cash may overpay through `tendered` and reports `change`.
    virtual OrderChange pay(int order_id, const PaymentCommand& command,
        int user_id) = 0;
    // Pay the remaining total with `payment_method` and close. An order that
    // is already closed or has no pending amount is an idempotent no-op.
    virtual OrderChange close(int order_id, int user_id, const CloseCommand& command) = 0;
    // Split accounts. Every mutation locks hall, order and then the account
    // rows, and bumps hall.orders_version exactly once per effective command.
    virtual OrderChange create_account(int order_id,
        const CreateAccountCommand& command, int user_id) = 0;
    // Delete an open account; a paid account is rejected with ACCOUNT_PAID.
    virtual OrderChange delete_account(int order_id, int account_id, int user_id) = 0;
    // Pay one open account for its whole subtotal. The account must be open;
    // the command tip is reported separately from the applied amount.
    virtual OrderChange pay_account(int order_id, int account_id,
        const AccountPaymentCommand& command, int user_id) = 0;
};
}  // namespace operation
