#include "domain.h"
#include <algorithm>
#include <charconv>
#include <cmath>
#include <cstdlib>
#include <set>
#include <unicode/unistr.h>
#include <unicode/uchar.h>
namespace catalog {
namespace {
std::pair<std::string, int> trimmed(const std::string& value) {
    auto text = icu::UnicodeString::fromUTF8(value);
    int begin = 0, end = text.length();
    // ECMAScript trim whitespace (Unicode White_Space except U+0085, plus BOM).
    auto space = [](UChar32 c) { return c == 0xfeff || (c != 0x85 && u_isUWhiteSpace(c)); };
    while (begin < end && space(text.char32At(begin))) begin += U16_LENGTH(text.char32At(begin));
    while (end > begin && space(text.char32At(text.moveIndex32(end, -1)))) end = text.moveIndex32(end, -1);
    auto result = text.tempSubStringBetween(begin, end);
    std::string utf8; result.toUTF8String(utf8);
    return {utf8, result.length()};
}
double numeric_text(const std::string& raw) {
    auto [text, length] = trimmed(raw);
    if (!length) return 0;
    if (text.find('\0') != std::string::npos) return NAN;
    if (text.size() > 2 && text[0] == '0' && (text[1] == 'b' || text[1] == 'B' || text[1] == 'o' || text[1] == 'O')) {
        std::uint64_t integer = 0;
        auto [end,error] = std::from_chars(text.data()+2,text.data()+text.size(),integer,
            text[1] == 'b' || text[1] == 'B' ? 2 : 8);
        return error == std::errc{} && end == text.data()+text.size() ? static_cast<double>(integer) : NAN;
    }
    char* end = nullptr;
    double value = std::strtod(text.c_str(), &end);
    return end == text.c_str()+text.size() ? value : NAN;
}
double numeric(const Json::Value& value) {
    if (value.isNumeric()) return value.asDouble();
    if (value.isString()) return numeric_text(value.asString());
    if (value.isBool()) return value.asBool() ? 1 : 0;
    if (value.isNull()) return 0;
    // ECMAScript Number(array) first converts an array to its joined string.
    if (value.isArray()) {
        if (value.empty()) return 0;
        if (value.size() != 1 || value[0].isObject() || value[0].isBool()) return NAN;
        return numeric(value[0]);
    }
    return NAN;
}
}
int positive_id(const Json::Value& value) {
    double number = numeric(value);
    return std::isfinite(number) && number >= 1 && number <= 2147483647 &&
        std::floor(number) == number ? static_cast<int>(number) : 0;
}
int path_id(const std::string& value) { return positive_id(Json::Value(value)); }
std::string required_text(const Json::Value& value, int minimum, int maximum, const char* error) {
    if (!value.isString() || value.asString().find('\0') != std::string::npos) throw AuthError(422, error);
    auto [text, size] = trimmed(value.asString());
    if (size < minimum || size > maximum) throw AuthError(422, error);
    return text;
}
Json::Value optional_text(const Json::Value& value, int maximum, const char* error) {
    if (value.isNull()) return Json::nullValue;
    if (!value.isString() || value.asString().find('\0') != std::string::npos) throw AuthError(422, error);
    auto [text, size] = trimmed(value.asString());
    if (size > maximum) throw AuthError(422, error);
    return text.empty() ? Json::Value(Json::nullValue) : Json::Value(text);
}
Ids id_list(const Json::Value& value, const char* error) {
    if (!value.isArray()) throw AuthError(422, error);
    Ids result; std::set<int> seen;
    for (const auto& item : value) {
        auto id = positive_id(item);
        if (!id || !seen.insert(id).second) throw AuthError(422, error);
        result.push_back(id);
    }
    return result;
}
bool same_ids(Ids left, Ids right) {
    std::sort(left.begin(), left.end()); std::sort(right.begin(), right.end());
    return left == right;
}
Json::Value ids_json(const Ids& values) {
    Json::Value result(Json::arrayValue);
    for (int id : values) result.append(id);
    return result;
}
ProductInput parse_product(const Json::Value& body, int fixed_category) {
    auto name = required_text(body["name"], 2, 100, "INVALID_PRODUCT");
    auto description = optional_text(body["description"], 1000, "INVALID_PRODUCT");
    // D1 converts the value with Number before checking safe integer.
    double value = 0;
    const auto& raw = body["value"];
    if (raw.type() == Json::intValue || raw.type() == Json::uintValue) {
        if (!raw.isInt64() || raw.asInt64() < 0 || raw.asInt64() > 9007199254740991LL)
            throw AuthError(422, "INVALID_PRODUCT");
        int category = fixed_category ? fixed_category : positive_id(body["categoryId"]);
        if (!category) throw AuthError(422, "INVALID_PRODUCT");
        return {name,description,raw.asInt64(),category,id_list(body["ingredientIds"],"INVALID_PRODUCT"),
            id_list(body["hallIds"],"INVALID_PRODUCT")};
    }
    if (!body.isMember("value")) throw AuthError(422, "INVALID_PRODUCT");
    value = numeric(raw);
    int category = fixed_category ? fixed_category : positive_id(body["categoryId"]);
    if (!std::isfinite(value) || value < 0 || value > 9007199254740991.0 ||
        std::floor(value) != value || !category) throw AuthError(422, "INVALID_PRODUCT");
    return {name, description, static_cast<std::int64_t>(value), category,
        id_list(body["ingredientIds"], "INVALID_PRODUCT"), id_list(body["hallIds"], "INVALID_PRODUCT")};
}
}
