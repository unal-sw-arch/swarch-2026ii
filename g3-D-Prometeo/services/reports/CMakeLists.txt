cmake_minimum_required(VERSION 3.24)
project(prometeo_reports VERSION 0.1.0 LANGUAGES CXX)
set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)
find_package(Drogon CONFIG REQUIRED)
find_package(OpenSSL REQUIRED)
find_package(PkgConfig REQUIRED)
pkg_check_modules(MONGOC REQUIRED IMPORTED_TARGET libmongoc-1.0)
set(JWT_CPP_INCLUDE_DIR "/opt/jwt-cpp/include" CACHE PATH "Pinned jwt-cpp headers")

# rabbitmq-c v0.15.0 release commit, same pin as identity/catalog/operation.
# Static linkage keeps the runtime image independent of a new .so.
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

add_library(reports_core features/auth/crypto.cpp features/auth/security.cpp
  features/reports/domain.cpp)
target_include_directories(reports_core PUBLIC ${CMAKE_CURRENT_SOURCE_DIR}
  ${JWT_CPP_INCLUDE_DIR})
target_link_libraries(reports_core PUBLIC Drogon::Drogon OpenSSL::Crypto)
target_compile_options(reports_core PRIVATE -Wall -Wextra -Wpedantic)

include(CTest)
if(BUILD_TESTING)
  add_executable(reports_domain_tests tests/domain_tests.cpp)
  target_link_libraries(reports_domain_tests PRIVATE reports_core)
  add_test(NAME reports_domain COMMAND reports_domain_tests)
endif()

add_library(reports_runtime config.cpp worker_pool.cpp
  features/reports/mongo_repository.cpp features/reports/http_controller.cpp
  features/reports/consumer.cpp)
target_link_libraries(reports_runtime PUBLIC reports_core PkgConfig::MONGOC
  rabbitmq-static OpenSSL::SSL)
target_compile_options(reports_runtime PRIVATE -Wall -Wextra -Wpedantic)
add_executable(reports main.cpp)
target_link_libraries(reports PRIVATE reports_runtime)
install(TARGETS reports RUNTIME DESTINATION bin)

if(BUILD_TESTING)
  foreach(test config http consumer)
    add_executable(reports_${test}_tests tests/${test}_tests.cpp)
    target_link_libraries(reports_${test}_tests PRIVATE reports_runtime)
    add_test(NAME reports_${test} COMMAND reports_${test}_tests)
  endforeach()
  add_executable(reports_mongo_tests tests/mongo_tests.cpp)
  target_link_libraries(reports_mongo_tests PRIVATE reports_runtime)
  add_test(NAME reports_mongo COMMAND reports_mongo_tests)
  set_tests_properties(reports_mongo PROPERTIES SKIP_RETURN_CODE 77
    LABELS integration)
endif()
