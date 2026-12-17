#pragma once
#include <cstdint>
#include <functional>
#include <optional>
#include <stdexcept>
#include <string>
#include <json/json.h>
namespace reports {
using Timestamp = std::int64_t;
using Clock = std::function<Timestamp()>;
struct AuthError : std::runtime_error {
    int status;
    AuthError(int status, const std::string& code) : std::runtime_error(code), status(status) {}
};
struct ValidatedProof { std::string jkt, jti; Timestamp expires_at; };
}
