#pragma once
#include "repository.h"
#include <memory>
#include <mutex>
#include <string>
#include <bson/bson.h>
#include <mongoc/mongoc.h>
namespace reports {
// One client and one collection pair guarded by a mutex. The service is a
// read-mostly projection with a single consumer, so a bounded single client is
// simpler than a pool and keeps connection counts predictable.
class MongoReportRepository final : public ReportRepository {
public:
    MongoReportRepository(std::string uri, std::string database);
    ~MongoReportRepository() override;
    MongoReportRepository(const MongoReportRepository&) = delete;
    MongoReportRepository& operator=(const MongoReportRepository&) = delete;
    bool healthy() override;
    Json::Value summary(int hall_id, const std::string& date) override;
    Json::Value sales(int hall_id, int limit) override;
    Json::Value overview(const std::string& period, int range,
                         Timestamp now) override;
    void record_sale(const Sale& sale) override;
private:
    void ensure_schema();
    std::vector<Sale> stored_sales(int hall_id, const std::string& date);
    void store_daily(int hall_id, const std::string& date,
                     const std::vector<Sale>& sales);
    std::string database_;
    mongoc_client_t* client_ = nullptr;
    mongoc_database_t* database_handle_ = nullptr;
    mongoc_collection_t* sales_ = nullptr;
    mongoc_collection_t* daily_ = nullptr;
    std::mutex mutex_;
    bool schema_ready_ = false;
};
}
