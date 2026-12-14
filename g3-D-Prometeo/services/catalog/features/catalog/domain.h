#pragma once
#include "../auth/domain.h"
#include <vector>
namespace catalog {
using Ids = std::vector<int>;
int positive_id(const Json::Value& value);
int path_id(const std::string& value);
std::string required_text(const Json::Value& value, int minimum, int maximum, const char* error);
Json::Value optional_text(const Json::Value& value, int maximum, const char* error);
Ids id_list(const Json::Value& value, const char* error);
bool same_ids(Ids left, Ids right);
Json::Value ids_json(const Ids& values);
struct ProductInput {
    std::string name;
    Json::Value description;
    std::int64_t value;
    int category_id;
    Ids ingredients, halls;
};
ProductInput parse_product(const Json::Value& body, int fixed_category = 0);
}
