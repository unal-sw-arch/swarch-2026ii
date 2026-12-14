cmake_minimum_required(VERSION 3.24)
project(prometeo_identity VERSION 0.1.0 LANGUAGES CXX)
set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)
find_package(Drogon CONFIG REQUIRED)
find_package(OpenSSL REQUIRED)
find_package(PostgreSQL REQUIRED)
find_package(ICU 72 REQUIRED COMPONENTS uc)
set(JWT_CPP_INCLUDE_DIR "/opt/jwt-cpp/include" CACHE PATH "Pinned jwt-cpp headers")

# rabbitmq-c v0.15.0 release commit, verified with git ls-remote.
# Static linkage keeps the existing runtime image independent of a new .so.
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

add_library(identity_core
  features/auth/domain.cpp
  features/auth/username.cpp
  features/auth/crypto.cpp
  features/auth/password.cpp
  features/auth/dpop.cpp
  features/auth/access_tokens.cpp
  features/auth/auth_service.cpp
  features/employees/domain.cpp
  features/employees/employee_service.cpp
  features/sessions/session_service.cpp
  features/sessions/revocation_event.cpp)
target_include_directories(identity_core PUBLIC ${CMAKE_CURRENT_SOURCE_DIR} ${JWT_CPP_INCLUDE_DIR})
target_link_libraries(identity_core PUBLIC Drogon::Drogon OpenSSL::Crypto ICU::uc)
target_compile_options(identity_core PRIVATE -Wall -Wextra -Wpedantic)

include(CTest)
if(BUILD_TESTING)
  add_executable(identity_tests tests/security_tests.cpp tests/test_keys.cpp)
  target_link_libraries(identity_tests PRIVATE identity_core)
  add_test(NAME identity_security COMMAND identity_tests)
endif()

add_library(identity_runtime config.cpp features/auth/postgres_repository.cpp
  features/auth/http_controller.cpp features/employees/postgres_employee_repository.cpp
  features/employees/http_controller.cpp
  features/sessions/postgres_session_repository.cpp
  features/sessions/amqp_transport.cpp features/sessions/amqp_revocation_publisher.cpp
  worker_pool.cpp)
target_link_libraries(identity_runtime PUBLIC identity_core PostgreSQL::PostgreSQL rabbitmq-static OpenSSL::SSL)
target_compile_options(identity_runtime PRIVATE -Wall -Wextra -Wpedantic)
add_executable(identity main.cpp)
target_link_libraries(identity PRIVATE identity_runtime)
install(TARGETS identity RUNTIME DESTINATION bin)
if(BUILD_TESTING)
  add_executable(identity_session_amqp_tests tests/session_amqp_tests.cpp)
  target_link_libraries(identity_session_amqp_tests PRIVATE identity_runtime)
  add_test(NAME identity_session_amqp COMMAND identity_session_amqp_tests)
  add_executable(identity_config_tests tests/config_tests.cpp)
  target_link_libraries(identity_config_tests PRIVATE identity_runtime)
  add_test(NAME identity_config COMMAND identity_config_tests)
  add_executable(identity_http_tests tests/http_tests.cpp tests/test_keys.cpp)
  target_link_libraries(identity_http_tests PRIVATE identity_runtime)
  set(DROGON_SOURCE_DIR "" CACHE PATH "Pinned hardened Drogon source for parser integration tests")
  if(DROGON_SOURCE_DIR)
    target_include_directories(identity_http_tests PRIVATE "${DROGON_SOURCE_DIR}/lib/src")
    target_compile_definitions(identity_http_tests PRIVATE IDENTITY_DROGON_SOURCE=1)
  endif()
  add_test(NAME identity_http COMMAND identity_http_tests)
  add_executable(identity_session_tests tests/session_tests.cpp)
  target_link_libraries(identity_session_tests PRIVATE identity_core)
  add_test(NAME identity_session COMMAND identity_session_tests)
  add_executable(identity_revocation_event_tests tests/revocation_event_tests.cpp)
  target_link_libraries(identity_revocation_event_tests PRIVATE identity_core)
  add_test(NAME identity_revocation_event COMMAND identity_revocation_event_tests)
  add_executable(identity_session_interleaving_tests
    tests/session_interleaving_tests.cpp tests/test_keys.cpp)
  target_link_libraries(identity_session_interleaving_tests PRIVATE identity_core)
  add_test(NAME identity_session_interleaving COMMAND identity_session_interleaving_tests)
  add_executable(identity_employees_tests tests/employees_tests.cpp tests/test_keys.cpp)
  target_link_libraries(identity_employees_tests PRIVATE identity_runtime)
  add_test(NAME identity_employees COMMAND identity_employees_tests)
  add_executable(identity_postgres_tests tests/postgres_tests.cpp)
  target_link_libraries(identity_postgres_tests PRIVATE identity_runtime)
  add_test(NAME identity_postgres COMMAND identity_postgres_tests)
  set_tests_properties(identity_postgres PROPERTIES SKIP_RETURN_CODE 77 LABELS integration)
endif()
