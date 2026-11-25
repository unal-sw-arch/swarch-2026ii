#pragma once
#include <cstdint>
#include <functional>
#include <stdexcept>
#include <string>
namespace operation {
using Timestamp = std::int64_t;
using Clock = std::function<Timestamp()>;
enum class Role { Admin, Waiter };
struct AuthError : std::runtime_error {
    int status;
    AuthError(int status, const std::string& code) : std::runtime_error(code), status(status) {}
};
// Local JWT claims paired with the DPoP proof consumed by operation.
struct ValidatedProof {
    Role role;
    int user_id;
    std::string jkt, jti;
    Timestamp expires_at;
};
}  // namespace operation
