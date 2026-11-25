# Same reviewed patch as identity: pinned Drogon otherwise discards duplicate
# security headers. A comma makes the value invalid at the JOSE boundary.
set(path "${DROGON_SOURCE}/lib/src/HttpRequestImpl.cc")
file(READ "${path}" source)
set(old "        headers_.emplace(std::move(field), std::move(value));")
set(new [=[        if (field == "dpop" || field == "authorization" ||
            field == "x-prometeo-client")
        {
            auto [it, inserted] = headers_.emplace(field, value);
            if (!inserted)
                it->second.append(",").append(value);
        }
        else
        {
            headers_.emplace(std::move(field), std::move(value));
        }]=])
string(FIND "${source}" "${old}" offset)
if(offset LESS 0)
  message(FATAL_ERROR "Pinned Drogon header insertion changed: review hardening")
endif()
string(REPLACE "${old}" "${new}" source "${source}")
file(WRITE "${path}" "${source}")
