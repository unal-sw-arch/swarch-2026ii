FROM debian:bookworm-slim AS dependencies
RUN apt-get update && apt-get install -y --no-install-recommends \
    ca-certificates build-essential cmake git libssl-dev libjsoncpp-dev \
    libpq-dev zlib1g-dev uuid-dev \
    && rm -rf /var/lib/apt/lists/*
# Same pinned profile and commits as identity.
RUN git clone --no-checkout https://github.com/drogonframework/drogon.git /tmp/drogon \
    && git -C /tmp/drogon checkout 3aae769cc405cf5abb9d477675c6430924f02c7c \
    && git -C /tmp/drogon submodule update --init --recursive \
    && cmake -S /tmp/drogon -B /tmp/drogon-build \
       -DCMAKE_BUILD_TYPE=Release -DBUILD_TESTING=OFF -DBUILD_EXAMPLES=OFF \
       -DBUILD_CTL=OFF -DBUILD_ORM=ON -DBUILD_POSTGRESQL=ON -DBUILD_MYSQL=OFF \
       -DBUILD_SQLITE3=OFF -DBUILD_REDIS=OFF \
    && cmake --build /tmp/drogon-build --parallel 2 \
    && cmake --install /tmp/drogon-build
RUN git clone --no-checkout https://github.com/Thalhammer/jwt-cpp.git /opt/jwt-cpp \
    && git -C /opt/jwt-cpp checkout e71e0c2d584baff06925bbb3aad683f677e4d498
COPY cmake/harden_drogon_headers.cmake /tmp/harden_drogon_headers.cmake
RUN cmake -DDROGON_SOURCE=/tmp/drogon -P /tmp/harden_drogon_headers.cmake \
    && cmake --build /tmp/drogon-build --parallel 2 \
    && cmake --install /tmp/drogon-build
RUN apt-get update && apt-get install -y --no-install-recommends libicu-dev \
    && rm -rf /var/lib/apt/lists/*
FROM dependencies AS build
WORKDIR /src
COPY . .
RUN cmake -S . -B /build -DCMAKE_BUILD_TYPE=Release -DBUILD_TESTING=ON -DDROGON_SOURCE_DIR=/tmp/drogon \
    && cmake --build /build --parallel 2
FROM build AS test
RUN ctest --test-dir /build --output-on-failure
FROM debian:bookworm-slim AS runtime
RUN apt-get update && apt-get install -y --no-install-recommends \
    ca-certificates libssl3 libjsoncpp25 libpq5 zlib1g libuuid1 libicu72 \
    && rm -rf /var/lib/apt/lists/* \
    && useradd --uid 10001 --create-home catalog
COPY --from=test /build/catalog /usr/local/bin/catalog
USER 10001:10001
EXPOSE 8080
ENTRYPOINT ["/usr/local/bin/catalog"]
