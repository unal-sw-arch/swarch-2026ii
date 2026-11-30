#pragma once
#include "repository.h"
#include <string>
namespace operation {
class PostgresOrders final : public OrdersRepository {
public:
    explicit PostgresOrders(std::string conninfo);
    std::optional<OrdersSnapshot> orders_snapshot(int user_id, int hall_id) override;
    std::optional<HallProducts> products_for_hall(int user_id, int hall_id) override;
    std::optional<OrderWithHall> order_with_hall(int user_id, int order_id) override;
    std::optional<OrderHistory> order_history(
        int user_id, int hall_id, std::optional<OrderStatus> status, int limit,
        std::optional<std::string> from = std::nullopt,
        std::optional<std::string> to = std::nullopt,
        std::optional<std::string> payment_method = std::nullopt) override;
    std::optional<OrderHistorySummary> order_history_summary(int hall_id) override;
    OrderChange create_table_order(int hall_id, int table_id, int user_id) override;
    OrderChange create_external_order(int hall_id,
        const std::optional<std::string>& customer_name, int user_id) override;
    OrderChange add_item(int order_id, int product_id, int quantity) override;
    OrderChange add_item(int order_id, const AddItemCommand& command) override;
    OrderChange add_items_batch(int order_id, const BatchAddCommand& command) override;
    OrderChange update_item_quantity(int order_id, int item_id, int quantity) override;
    OrderChange update_order(int order_id,
        const UpdateOrderCommand& command) override;
    OrderChange update_item(int order_id, int item_id,
        const UpdateItemCommand& command) override;
    OrderChange undo_delivery(int order_id, int item_id) override;
    OrderChange remove_item(int order_id, int item_id) override;
    OrderChange deliver(int order_id, int item_id, int quantity) override;
    OrderChange deliver_all(int order_id) override;
    OrderChange transfer(int order_id, int table_id) override;
    OrderChange pay(int order_id, const PaymentCommand& command, int user_id) override;
    OrderChange close(int order_id, int user_id, const CloseCommand& command) override;
    OrderChange create_account(int order_id, const CreateAccountCommand& command,
        int user_id) override;
    OrderChange delete_account(int order_id, int account_id, int user_id) override;
    OrderChange pay_account(int order_id, int account_id,
        const AccountPaymentCommand& command, int user_id) override;
private:
    std::string conninfo_;
};
}  // namespace operation
