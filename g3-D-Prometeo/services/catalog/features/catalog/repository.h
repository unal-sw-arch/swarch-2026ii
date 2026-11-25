#pragma once
#include "../auth/domain.h"
namespace catalog {
struct Reply { int status; Json::Value body; };
class Repository {
public:
    virtual ~Repository() = default;
    virtual bool healthy() = 0;
    virtual bool consume(const ValidatedProof& proof, Timestamp now) = 0;
    virtual Json::Value snapshot(int menu_id = 0) = 0;
    virtual Reply mutate(const std::string& method, const std::string& path, const Json::Value& body) = 0;
};
class PostgresRepository final : public Repository {
public:
    explicit PostgresRepository(std::string conninfo);
    bool healthy() override;
    bool consume(const ValidatedProof&, Timestamp) override;
    Json::Value snapshot(int menu_id = 0) override;
    Reply mutate(const std::string&, const std::string&, const Json::Value&) override;
private:
    std::string conninfo_;
};
void require_verified_database(const std::string& conninfo);
}
