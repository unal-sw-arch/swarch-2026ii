#include "features/reports/consumer.h"
#include "fixtures.h"
#include <condition_variable>
#include <deque>
#include <iostream>
#include <map>
#include <memory>
#include <mutex>
#include <stdexcept>
using namespace reports;
struct State {
    std::mutex mutex;
    std::condition_variable condition;
    int target = 0;
    bool done = false;
    std::vector<std::uint64_t> acks;
    std::vector<std::chrono::milliseconds> delays;
};
class FakeLink final : public OperationLink {
public:
    FakeLink(std::shared_ptr<State> state, std::vector<std::string> bodies)
        : state_(std::move(state)), bodies_(std::move(bodies)) {
        for (std::size_t index = 0; index < bodies_.size(); ++index)
            deliveries_.push_back({bodies_[index], index + 1});
    }
    std::optional<OperationDelivery> poll(const timeval&) override {
        if (deliveries_.empty()) throw std::runtime_error("link ended");
        auto delivery = deliveries_.front();
        deliveries_.pop_front();
        return delivery;
    }
    void acknowledge(std::uint64_t tag) override {
        std::lock_guard lock(state_->mutex);
        state_->acks.push_back(tag);
        if (static_cast<int>(state_->acks.size()) >= state_->target) {
            state_->done = true;
            state_->condition.notify_all();
        }
    }
private:
    std::shared_ptr<State> state_;
    std::vector<std::string> bodies_;
    std::deque<OperationDelivery> deliveries_;
};
class FakeRepository final : public ReportRepository {
public:
    bool fail = false;
    int records = 0;
    std::map<int, Sale> stored;
    bool healthy() override { return true; }
    Json::Value summary(int hall_id, const std::string& date) override {
        std::vector<Sale> values;
        for (const auto& [id, sale] : stored) values.push_back(sale);
        return summary_json(hall_id, date, values);
    }
    Json::Value sales_json_for(int hall_id) {
        std::vector<Sale> values;
        for (const auto& [id, sale] : stored) values.push_back(sale);
        return sales_json(hall_id, values);
    }
    Json::Value sales(int hall_id, int) override { return sales_json_for(hall_id); }
    Json::Value overview(const std::string& period, int range,
                         Timestamp now) override {
        return overview_json(period, range, {}, now);
    }
    void record_sale(const Sale& sale) override {
        ++records;
        if (fail) throw DatabaseError();
        stored[sale.id] = sale;
    }
};
ReconnectWait waiting(std::shared_ptr<State> state, bool wait_for_done) {
    return [state, wait_for_done](std::stop_token, std::chrono::milliseconds delay) {
        std::unique_lock lock(state->mutex);
        state->delays.push_back(delay);
        if (!wait_for_done) return false;
        state->condition.wait_for(lock, std::chrono::seconds(2),
                                  [&] { return state->done; });
        return !state->done;
    };
}
ReconnectWait polling_wait(std::shared_ptr<State> state) {
    return [state](std::stop_token, std::chrono::milliseconds delay) {
        std::lock_guard lock(state->mutex);
        state->delays.push_back(delay);
        return !state->done;
    };
}
int main() {
    try {
        // Valid plus duplicated event: both are acknowledged but the sale is
        // stored once by the idempotent repository.
        {
            auto state = std::make_shared<State>();
            state->target = 2;
            FakeRepository repository;
            ReportConsumer consumer(
                [state] {
                    return std::make_unique<FakeLink>(state,
                        std::vector<std::string>{fixture::event(),
                                                 fixture::event()});
                },
                waiting(state, true), repository);
            std::unique_lock lock(state->mutex);
            if (!state->condition.wait_for(lock, std::chrono::seconds(2),
                                           [&] { return state->done; }))
                throw std::runtime_error("valid delivery timed out");
            lock.unlock();
            if (repository.records != 2 || repository.stored.size() != 1 ||
                repository.stored.at(10).total != 8000)
                throw std::runtime_error("duplicate was not idempotent");
            if (state->acks != std::vector<std::uint64_t>{1, 2})
                throw std::runtime_error("valid deliveries were not acknowledged");
        }
        // Malformed bodies and unrelated kinds are acknowledged and discarded.
        {
            auto state = std::make_shared<State>();
            state->target = 3;
            FakeRepository repository;
            ReportConsumer consumer(
                [state] {
                    return std::make_unique<FakeLink>(state,
                        std::vector<std::string>{"{", fixture::event("order.created"),
                                                 fixture::event()});
                },
                waiting(state, true), repository);
            std::unique_lock lock(state->mutex);
            if (!state->condition.wait_for(lock, std::chrono::seconds(2),
                                           [&] { return state->done; }))
                throw std::runtime_error("malformed delivery timed out");
            lock.unlock();
            if (repository.records != 1 || repository.stored.size() != 1 ||
                state->acks.size() != 3)
                throw std::runtime_error("malformed delivery was not discarded");
        }
        // A storage failure keeps the delivery unacknowledged and reconnects.
        {
            auto state = std::make_shared<State>();
            state->target = 100;
            FakeRepository repository;
            repository.fail = true;
            ReportConsumer consumer(
                [state] {
                    return std::make_unique<FakeLink>(state,
                        std::vector<std::string>{fixture::event()});
                },
                waiting(state, false), repository);
            std::unique_lock lock(state->mutex);
            state->condition.wait_for(lock, std::chrono::milliseconds(500));
            lock.unlock();
            if (repository.records != 1 || !state->acks.empty())
                throw std::runtime_error("storage failure acknowledged a sale");
        }
        // Factory failures back off 1 s then 2 s; after reconnect the event is
        // processed. No real sleep is used.
        {
            auto state = std::make_shared<State>();
            state->target = 1;
            FakeRepository repository;
            int calls = 0;
            ReportConsumer consumer(
                [state, &calls] {
                    ++calls;
                    if (calls < 3) throw std::runtime_error("broker offline");
                    return std::make_unique<FakeLink>(state,
                        std::vector<std::string>{fixture::event()});
                },
                polling_wait(state), repository);
            std::unique_lock lock(state->mutex);
            if (!state->condition.wait_for(lock, std::chrono::seconds(2),
                                           [&] { return state->done; }))
                throw std::runtime_error("reconnection timed out");
            lock.unlock();
            if (state->delays.size() < 2 ||
                state->delays[0] != std::chrono::milliseconds(1000) ||
                state->delays[1] != std::chrono::milliseconds(2000))
                throw std::runtime_error("backoff was not 1..30 seconds");
            if (repository.stored.size() != 1 || state->acks.size() != 1)
                throw std::runtime_error("reconnected delivery was not stored");
        }
        std::cout << "consumer passed\n";
    } catch (const std::exception& error) {
        std::cerr << error.what() << '\n';
        return 1;
    }
}
