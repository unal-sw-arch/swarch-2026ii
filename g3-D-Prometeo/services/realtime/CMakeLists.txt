cmake_minimum_required(VERSION 3.24)
project(prometeo_realtime VERSION 0.1.0 LANGUAGES CXX)
set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)
find_package(Drogon CONFIG REQUIRED)
find_package(OpenSSL REQUIRED)
set(JWT_CPP_INCLUDE_DIR "/opt/jwt-cpp/include" CACHE PATH "Pinned jwt-cpp headers")

# rabbitmq-c v0.15.0 release commit, same pin as identity. For offline builds
# pass -DFETCHCONTENT_SOURCE_DIR_RABBITMQ_C=<existing source directory>.
include(FetchContent)
set(BUILD_SHARED_LIBS OFF CACHE BOOL "" FORCE)
set(BUILD_STATIC_LIBS ON CACHE BOOL "" FORCE)
set(BUILD_EXAMPLES OFF CACHE BOOL "" FORCE)
set(BUILD_TOOLS OFF CACHE BOOL "" FORCE)
set(BUILD_API_DOCS OFF CACHE BOOL "" FORCE)
set(ENABLE_SSL_SUPPORT ON CACHE BOOL "" FORCE)
FetchContent_Declare(rabbitmq_c
  GIT_REPOSITORY https://github.com/alanxz/rabbitmq-c.git
  GIT_TAG 84b81cd97a1b5515d3d4b304796680da24c666d8)
FetchContent_MakeAvailable(rabbitmq_c)

add_library(realtime_core
  features/amqp/backoff.cpp
  features/auth/domain.cpp
  features/auth/crypto.cpp
  features/auth/tokens.cpp
  features/auth/dpop.cpp
  features/auth/replay_guard.cpp
  features/auth/authenticator.cpp
  features/identity/session_contract.cpp
  features/identity/session_status.cpp
  features/identity/revocation_contract.cpp
  features/operation/events.cpp
  features/subscriptions/audit.cpp
  features/subscriptions/maintenance.cpp
  features/subscriptions/permissions.cpp
  features/subscriptions/contract.cpp
  features/subscriptions/hub.cpp
  features/ws/messages.cpp)
target_include_directories(realtime_core PUBLIC ${CMAKE_CURRENT_SOURCE_DIR} ${JWT_CPP_INCLUDE_DIR})
target_link_libraries(realtime_core PUBLIC Drogon::Drogon OpenSSL::Crypto)
target_compile_options(realtime_core PRIVATE -Wall -Wextra -Wpedantic)

include(CTest)
if(BUILD_TESTING)
  add_executable(realtime_security_tests tests/security_tests.cpp)
  target_link_libraries(realtime_security_tests PRIVATE realtime_core)
  add_test(NAME realtime_security COMMAND realtime_security_tests)

  add_executable(realtime_replay_tests tests/replay_tests.cpp)
  target_link_libraries(realtime_replay_tests PRIVATE realtime_core)
  add_test(NAME realtime_replay COMMAND realtime_replay_tests)

  add_executable(realtime_identity_contract_tests tests/identity_contract_tests.cpp)
  target_link_libraries(realtime_identity_contract_tests PRIVATE realtime_core)
  add_test(NAME realtime_identity_contract COMMAND realtime_identity_contract_tests)

  add_executable(realtime_subscription_tests tests/subscription_tests.cpp)
  target_link_libraries(realtime_subscription_tests PRIVATE realtime_core)
  add_test(NAME realtime_subscriptions COMMAND realtime_subscription_tests)
endif()

add_library(realtime_runtime config.cpp
  features/amqp/transport.cpp
  features/amqp/consumer_link.cpp
  features/identity/amqp_client.cpp
  features/identity/revocation_consumer.cpp
  features/operation/event_consumer.cpp
  features/subscriptions/permissions_amqp.cpp
  features/ws/ws_controller.cpp)
target_link_libraries(realtime_runtime PUBLIC realtime_core rabbitmq-static OpenSSL::SSL)
target_compile_options(realtime_runtime PRIVATE -Wall -Wextra -Wpedantic)
add_executable(realtime main.cpp)
target_link_libraries(realtime PRIVATE realtime_runtime)
install(TARGETS realtime RUNTIME DESTINATION bin)

if(BUILD_TESTING)
  add_executable(realtime_config_tests tests/config_tests.cpp)
  target_link_libraries(realtime_config_tests PRIVATE realtime_runtime)
  add_test(NAME realtime_config COMMAND realtime_config_tests)

  add_executable(realtime_network_tests tests/network_tests.cpp)
  target_link_libraries(realtime_network_tests PRIVATE realtime_runtime)
  add_test(NAME realtime_network COMMAND realtime_network_tests)

  add_executable(realtime_resilience_tests tests/resilience_tests.cpp)
  target_link_libraries(realtime_resilience_tests PRIVATE realtime_runtime)
  add_test(NAME realtime_resilience COMMAND realtime_resilience_tests)
endif()
