#pragma once
namespace realtime {
// Application-level WSS close codes owned by the realtime contract. The
// registry and the controller share these values; no Drogon type is needed.
inline constexpr int kCloseUnauthorized = 4401;
inline constexpr int kCloseForbidden = 4403;
inline constexpr int kCloseTimeout = 4408;
inline constexpr int kCloseRestart = 1012;
}
