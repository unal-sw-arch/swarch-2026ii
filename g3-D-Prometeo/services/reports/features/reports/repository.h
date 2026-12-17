#pragma once
#include "domain.h"
#include <stdexcept>
#include <string>
#include <vector>
namespace reports {
// The MongoDB projection is unavailable. Handlers answer 503; the consumer
// keeps the delivery unacknowledged and reconnects with bounded backoff.
struct DatabaseError : std::runtime_error {
    DatabaseError() : std::runtime_error("reports database unavailable") {}
};
// HTTP reads and the event projection. Implementations are expected to be
// idempotent for `record_sale`: a duplicated `order.closed` never duplicates a
// sale nor inflates the daily aggregate.
class ReportRepository {
public:
    virtual ~ReportRepository() = default;
    virtual bool healthy() = 0;
    virtual Json::Value summary(int hall_id, const std::string& date) = 0;
    virtual Json::Value sales(int hall_id, int limit) = 0;
    virtual Json::Value overview(const std::string& period, int range,
                                 Timestamp now) = 0;
    virtual void record_sale(const Sale& sale) = 0;
};
}
