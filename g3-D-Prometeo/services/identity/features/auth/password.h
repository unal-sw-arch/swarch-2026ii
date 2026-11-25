#pragma once
#include <string>
namespace identity {
bool verify_password(const std::string& password, const std::string& encoded);
}
