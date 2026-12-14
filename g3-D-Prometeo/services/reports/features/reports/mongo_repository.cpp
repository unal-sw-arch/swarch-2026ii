#include "mongo_repository.h"
#include "../auth/crypto.h"
#include <chrono>
#include <ctime>
#include <iostream>
#include <tuple>
#include <vector>
namespace reports {
namespace {
void initialize_driver() {
    static std::once_flag once;
    std::call_once(once, [] { mongoc_init(); });
}
std::string compact(const Json::Value& value) {
    Json::StreamWriterBuilder writer;
    writer["indentation"] = "";
    return Json::writeString(writer, value);
}
bson_t* from_json(const Json::Value& value) {
    auto text = compact(value);
    bson_error_t error{};
    bson_t* document = bson_new_from_json(
        reinterpret_cast<const std::uint8_t*>(text.data()), text.size(), &error);
    if (!document) throw DatabaseError();
    return document;
}
void append_index(bson_t* command, const char* first, int first_order,
                  const char* second, int second_order, const char* name,
                  bool unique) {
    bson_t indexes, spec, key;
    bson_append_array_begin(command, "indexes", -1, &indexes);
    bson_append_document_begin(&indexes, "0", -1, &spec);
    bson_append_document_begin(&spec, "key", -1, &key);
    BSON_APPEND_INT32(&key, first, first_order);
    BSON_APPEND_INT32(&key, second, second_order);
    bson_append_document_end(&spec, &key);
    BSON_APPEND_UTF8(&spec, "name", name);
    if (unique) BSON_APPEND_BOOL(&spec, "unique", true);
    bson_append_document_end(&indexes, &spec);
    bson_append_array_end(command, &indexes);
}
std::string daily_key(int hall_id, const std::string& date) {
    return std::to_string(hall_id) + ":" + date;
}
}  // namespace

MongoReportRepository::MongoReportRepository(std::string uri, std::string database)
    : database_(std::move(database)) {
    initialize_driver();
    if (uri.empty() || database_.empty() ||
        uri.find_first_of("\r\n") != std::string::npos ||
        uri.find('\0') != std::string::npos || database_.find('\0') != std::string::npos)
        throw std::invalid_argument("invalid REPORTS_MONGO configuration");
    bson_error_t error{};
    mongoc_uri_t* parsed = mongoc_uri_new_with_error(uri.c_str(), &error);
    if (!parsed) throw std::invalid_argument("invalid REPORTS_MONGO_URL");
    mongoc_uri_set_option_as_int32(parsed, MONGOC_URI_SERVERSELECTIONTIMEOUTMS, 3000);
    client_ = mongoc_client_new_from_uri(parsed);
    mongoc_uri_destroy(parsed);
    if (!client_) throw std::invalid_argument("invalid REPORTS_MONGO_URL");
    mongoc_client_set_appname(client_, "prometeo-reports");
    database_handle_ = mongoc_client_get_database(client_, database_.c_str());
    sales_ = mongoc_client_get_collection(client_, database_.c_str(), "sales");
    daily_ = mongoc_client_get_collection(client_, database_.c_str(), "daily");
    if (!database_handle_ || !sales_ || !daily_) throw std::invalid_argument("invalid REPORTS_MONGO_URL");
}

MongoReportRepository::~MongoReportRepository() {
    if (daily_) mongoc_collection_destroy(daily_);
    if (sales_) mongoc_collection_destroy(sales_);
    if (database_handle_) mongoc_database_destroy(database_handle_);
    if (client_) mongoc_client_destroy(client_);
}

bool MongoReportRepository::healthy() {
    std::lock_guard lock(mutex_);
    bson_t command = BSON_INITIALIZER;
    BSON_APPEND_INT32(&command, "ping", 1);
    bson_t reply;
    bson_init(&reply);
    bson_error_t error{};
    bool ok = mongoc_client_command_simple(client_, "admin", &command, nullptr,
                                           &reply, &error);
    bson_destroy(&reply);
    bson_destroy(&command);
    return ok;
}

void MongoReportRepository::ensure_schema() {
    if (schema_ready_) return;
    bson_error_t error{};
    for (const auto& descriptor : {
             std::tuple{"sales", "hallId", 1, "closedAt", -1, "hall_closed", false},
             std::tuple{"daily", "hallId", 1, "date", 1, "hall_date", true}}) {
        bson_t command = BSON_INITIALIZER;
        BSON_APPEND_UTF8(&command, "createIndexes", std::get<0>(descriptor));
        append_index(&command, std::get<1>(descriptor), std::get<2>(descriptor),
                     std::get<3>(descriptor), std::get<4>(descriptor),
                     std::get<5>(descriptor), std::get<6>(descriptor));
        bson_t reply;
        bson_init(&reply);
        bool ok = mongoc_database_command_simple(database_handle_, &command, nullptr,
                                                 &reply, &error);
        bson_destroy(&reply);
        bson_destroy(&command);
        if (!ok) throw DatabaseError();
    }
    schema_ready_ = true;
}

std::vector<Sale> MongoReportRepository::stored_sales(int hall_id,
                                                      const std::string& date) {
    bson_t filter = BSON_INITIALIZER;
    BSON_APPEND_INT32(&filter, "hallId", hall_id);
    BSON_APPEND_UTF8(&filter, "date", date.c_str());
    bson_t options = BSON_INITIALIZER, projection;
    bson_append_document_begin(&options, "projection", -1, &projection);
    BSON_APPEND_INT32(&projection, "orderJson", 1);
    bson_append_document_end(&options, &projection);
    mongoc_cursor_t* cursor = mongoc_collection_find_with_opts(
        sales_, &filter, &options, nullptr);
    bson_destroy(&filter);
    bson_destroy(&options);
    if (!cursor) throw DatabaseError();
    std::vector<Sale> result;
    const bson_t* document = nullptr;
    bson_error_t error{};
    while (mongoc_cursor_next(cursor, &document)) {
        bson_iter_t iterator;
        if (!bson_iter_init_find(&iterator, document, "orderJson") ||
            !BSON_ITER_HOLDS_UTF8(&iterator)) {
            mongoc_cursor_destroy(cursor);
            throw DatabaseError();
        }
        std::uint32_t length = 0;
        const char* value = bson_iter_utf8(&iterator, &length);
        try {
            auto order = strict_json(std::string(value, length));
            auto sale = parse_closed_order(order);
            if (!sale) throw std::runtime_error("stored sale is invalid");
            result.push_back(std::move(*sale));
        } catch (const std::exception&) {
            mongoc_cursor_destroy(cursor);
            throw DatabaseError();
        }
    }
    bool failed = mongoc_cursor_error(cursor, &error);
    mongoc_cursor_destroy(cursor);
    if (failed) throw DatabaseError();
    return result;
}

void MongoReportRepository::store_daily(int hall_id, const std::string& date,
                                        const std::vector<Sale>& sales) {
    auto summary = summary_json(hall_id, date, sales);
    Json::Value document(Json::objectValue);
    document["_id"] = daily_key(hall_id, date);
    document["hallId"] = hall_id;
    document["date"] = date;
    document["orders"] = Json::Value(
        static_cast<Json::Int64>(summary["orders"].asInt64()));
    document["total"] = Json::Value(
        static_cast<Json::Int64>(summary["total"].asInt64()));
    document["tip"] = Json::Value(
        static_cast<Json::Int64>(summary["tip"].asInt64()));
    document["payload"] = compact(summary);
    document["updatedAt"] = utc_timestamp(static_cast<Timestamp>(std::time(nullptr)));
    bson_t* replacement = from_json(document);
    bson_t selector = BSON_INITIALIZER;
    BSON_APPEND_UTF8(&selector, "_id", daily_key(hall_id, date).c_str());
    bson_t options = BSON_INITIALIZER;
    BSON_APPEND_BOOL(&options, "upsert", true);
    bson_t reply;
    bson_init(&reply);
    bson_error_t error{};
    bool ok = mongoc_collection_replace_one(daily_, &selector, replacement,
                                            &options, &reply, &error);
    bson_destroy(replacement);
    bson_destroy(&reply);
    bson_destroy(&options);
    bson_destroy(&selector);
    if (!ok) throw DatabaseError();
}

Json::Value MongoReportRepository::summary(int hall_id, const std::string& date) {
    std::lock_guard lock(mutex_);
    ensure_schema();
    bson_t filter = BSON_INITIALIZER;
    BSON_APPEND_INT32(&filter, "hallId", hall_id);
    BSON_APPEND_UTF8(&filter, "date", date.c_str());
    bson_t options = BSON_INITIALIZER, projection;
    bson_append_document_begin(&options, "projection", -1, &projection);
    BSON_APPEND_INT32(&projection, "payload", 1);
    bson_append_document_end(&options, &projection);
    BSON_APPEND_INT64(&options, "limit", 1);
    mongoc_cursor_t* cursor = mongoc_collection_find_with_opts(
        daily_, &filter, &options, nullptr);
    bson_destroy(&filter);
    bson_destroy(&options);
    if (!cursor) throw DatabaseError();
    const bson_t* document = nullptr;
    bson_error_t error{};
    Json::Value result = summary_json(hall_id, date, {});
    if (mongoc_cursor_next(cursor, &document)) {
        bson_iter_t iterator;
        if (!bson_iter_init_find(&iterator, document, "payload") ||
            !BSON_ITER_HOLDS_UTF8(&iterator)) {
            mongoc_cursor_destroy(cursor);
            throw DatabaseError();
        }
        std::uint32_t length = 0;
        const char* value = bson_iter_utf8(&iterator, &length);
        try {
            result = strict_json(std::string(value, length));
            // Old `daily.payload` documents predate tips: default them to zero
            // instead of rewriting stored history.
            if (result.isObject() && !result.isMember("tip"))
                result["tip"] = Json::Value(static_cast<Json::Int64>(0));
        } catch (const std::exception&) {
            mongoc_cursor_destroy(cursor);
            throw DatabaseError();
        }
    }
    bool failed = mongoc_cursor_error(cursor, &error);
    mongoc_cursor_destroy(cursor);
    if (failed) throw DatabaseError();
    return result;
}

Json::Value MongoReportRepository::sales(int hall_id, int limit) {
    std::lock_guard lock(mutex_);
    ensure_schema();
    bson_t filter = BSON_INITIALIZER;
    BSON_APPEND_INT32(&filter, "hallId", hall_id);
    bson_t options = BSON_INITIALIZER, projection, sort;
    bson_append_document_begin(&options, "projection", -1, &projection);
    BSON_APPEND_INT32(&projection, "orderJson", 1);
    bson_append_document_end(&options, &projection);
    bson_append_document_begin(&options, "sort", -1, &sort);
    BSON_APPEND_INT32(&sort, "closedAt", -1);
    BSON_APPEND_INT32(&sort, "_id", -1);
    bson_append_document_end(&options, &sort);
    BSON_APPEND_INT64(&options, "limit", limit);
    mongoc_cursor_t* cursor = mongoc_collection_find_with_opts(
        sales_, &filter, &options, nullptr);
    bson_destroy(&filter);
    bson_destroy(&options);
    if (!cursor) throw DatabaseError();
    std::vector<Sale> result;
    const bson_t* document = nullptr;
    bson_error_t error{};
    while (mongoc_cursor_next(cursor, &document)) {
        bson_iter_t iterator;
        if (!bson_iter_init_find(&iterator, document, "orderJson") ||
            !BSON_ITER_HOLDS_UTF8(&iterator)) {
            mongoc_cursor_destroy(cursor);
            throw DatabaseError();
        }
        std::uint32_t length = 0;
        const char* value = bson_iter_utf8(&iterator, &length);
        try {
            auto sale = parse_closed_order(strict_json(std::string(value, length)));
            if (!sale) throw std::runtime_error("stored sale is invalid");
            result.push_back(std::move(*sale));
        } catch (const std::exception&) {
            mongoc_cursor_destroy(cursor);
            throw DatabaseError();
        }
    }
    bool failed = mongoc_cursor_error(cursor, &error);
    mongoc_cursor_destroy(cursor);
    if (failed) throw DatabaseError();
    return sales_json(hall_id, result);
}

Json::Value MongoReportRepository::overview(const std::string& period, int range,
                                            Timestamp now) {
    std::lock_guard lock(mutex_);
    ensure_schema();
    auto window = overview_window(period, range, now);
    bson_t filter = BSON_INITIALIZER, closed_range;
    bson_append_document_begin(&filter, "closedAt", -1, &closed_range);
    auto start = utc_timestamp(window.start);
    auto end = utc_timestamp(window.end);
    BSON_APPEND_UTF8(&closed_range, "$gte", start.c_str());
    BSON_APPEND_UTF8(&closed_range, "$lt", end.c_str());
    bson_append_document_end(&filter, &closed_range);
    bson_t options = BSON_INITIALIZER, projection, sort;
    bson_append_document_begin(&options, "projection", -1, &projection);
    BSON_APPEND_INT32(&projection, "orderJson", 1);
    BSON_APPEND_INT32(&projection, "closedAt", 1);
    bson_append_document_end(&options, &projection);
    bson_append_document_begin(&options, "sort", -1, &sort);
    BSON_APPEND_INT32(&sort, "closedAt", 1);
    BSON_APPEND_INT32(&sort, "_id", 1);
    bson_append_document_end(&options, &sort);
    mongoc_cursor_t* cursor = mongoc_collection_find_with_opts(
        sales_, &filter, &options, nullptr);
    bson_destroy(&filter);
    bson_destroy(&options);
    if (!cursor) throw DatabaseError();
    std::vector<Sale> result;
    const bson_t* document = nullptr;
    bson_error_t error{};
    while (mongoc_cursor_next(cursor, &document)) {
        bson_iter_t iterator;
        if (!bson_iter_init_find(&iterator, document, "orderJson") ||
            !BSON_ITER_HOLDS_UTF8(&iterator)) {
            mongoc_cursor_destroy(cursor);
            throw DatabaseError();
        }
        std::uint32_t length = 0;
        const char* value = bson_iter_utf8(&iterator, &length);
        try {
            auto sale = parse_closed_order(strict_json(std::string(value, length)));
            if (!sale) throw std::runtime_error("stored sale is invalid");
            result.push_back(std::move(*sale));
        } catch (const std::exception&) {
            mongoc_cursor_destroy(cursor);
            throw DatabaseError();
        }
    }
    bool failed = mongoc_cursor_error(cursor, &error);
    mongoc_cursor_destroy(cursor);
    if (failed) throw DatabaseError();
    return overview_json(period, range, result, now);
}

void MongoReportRepository::record_sale(const Sale& sale) {
    std::lock_guard lock(mutex_);
    ensure_schema();
    Json::Value document(Json::objectValue);
    document["_id"] = sale.id;
    document["hallId"] = sale.hall_id;
    document["closedAt"] = sale.closed_at;
    document["date"] = sale.date;
    document["total"] = Json::Value(static_cast<Json::Int64>(sale.total));
    document["tip"] = Json::Value(static_cast<Json::Int64>(sale.tip));
    document["totalPaid"] = Json::Value(static_cast<Json::Int64>(sale.total_paid));
    document["orderJson"] = compact(sale.order);
    document["updatedAt"] = utc_timestamp(static_cast<Timestamp>(std::time(nullptr)));
    bson_t* replacement = from_json(document);
    bson_t selector = BSON_INITIALIZER;
    BSON_APPEND_INT32(&selector, "_id", sale.id);
    bson_t options = BSON_INITIALIZER;
    BSON_APPEND_BOOL(&options, "upsert", true);
    bson_t reply;
    bson_init(&reply);
    bson_error_t error{};
    bool ok = mongoc_collection_replace_one(sales_, &selector, replacement,
                                            &options, &reply, &error);
    bson_destroy(replacement);
    bson_destroy(&reply);
    bson_destroy(&options);
    bson_destroy(&selector);
    if (!ok) throw DatabaseError();
    auto stored = stored_sales(sale.hall_id, sale.date);
    store_daily(sale.hall_id, sale.date, stored);
}
}  // namespace reports
