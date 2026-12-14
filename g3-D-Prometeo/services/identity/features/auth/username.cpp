#include "domain.h"
#include <limits>
#include <unicode/locid.h>
#include <unicode/uchar.h>
#include <unicode/unistr.h>
#include <unicode/ustring.h>
namespace identity {
namespace {
bool trim_space(UChar32 character) {
    // ECMAScript String.trim() from the source implementation, not a locale.
    return u_charType(character) == U_SPACE_SEPARATOR ||
        (character >= 0x09 && character <= 0x0d) ||
        character == 0x2028 || character == 0x2029 || character == 0xfeff;
}
void require_utf8(const std::string& value) {
    if (value.size() > static_cast<size_t>(std::numeric_limits<int32_t>::max()))
        throw AuthError(422, "VALIDATION_ERROR");
    UErrorCode error = U_ZERO_ERROR;
    int32_t length = 0;
    u_strFromUTF8(nullptr, 0, &length, value.data(), value.size(), &error);
    if (U_FAILURE(error) && error != U_BUFFER_OVERFLOW_ERROR)
        throw AuthError(422, "VALIDATION_ERROR");
}
}
std::string normalize_username(std::string value) {
    require_utf8(value);
    auto unicode = icu::UnicodeString::fromUTF8(value);
    int32_t begin = 0, end = unicode.length();
    while (begin < end && trim_space(unicode.char32At(begin))) begin = unicode.moveIndex32(begin, 1);
    while (end > begin && trim_space(unicode.char32At(unicode.moveIndex32(end, -1))))
        end = unicode.moveIndex32(end, -1);
    icu::UnicodeString normalized(unicode, begin, end - begin);
    normalized.toLower(icu::Locale::getRoot());
    std::string result;
    normalized.toUTF8String(result);
    return result;
}
}
