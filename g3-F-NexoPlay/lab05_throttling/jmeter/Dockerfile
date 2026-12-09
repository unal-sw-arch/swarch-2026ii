FROM eclipse-temurin:17-jre-jammy
ARG JMETER_VERSION=5.6.3
# Same image as lab05/jmeter/Dockerfile (scenario 1). The mirror is a build
# argument because archive.apache.org can be very slow; the SHA-512 check
# below still verifies the exact release.
ARG JMETER_MIRROR=https://dlcdn.apache.org/jmeter/binaries
RUN apt-get update && apt-get install -y --no-install-recommends curl ca-certificates \
    && rm -rf /var/lib/apt/lists/* \
    && curl --fail --location --retry 3 -o /tmp/jmeter.tgz "${JMETER_MIRROR}/apache-jmeter-${JMETER_VERSION}.tgz" \
    && curl --fail --location --retry 3 -o /tmp/jmeter.sha512 "${JMETER_MIRROR}/apache-jmeter-${JMETER_VERSION}.tgz.sha512" \
    && echo "$(cat /tmp/jmeter.sha512 | tr -d '\r\n' | awk '{print $1}')  /tmp/jmeter.tgz" | sha512sum -c - \
    && tar -xzf /tmp/jmeter.tgz -C /opt \
    && mv "/opt/apache-jmeter-${JMETER_VERSION}" /opt/jmeter \
    && rm /tmp/jmeter.tgz /tmp/jmeter.sha512
ENV PATH="/opt/jmeter/bin:${PATH}" HEAP="-Xms512m -Xmx2g"
WORKDIR /work
ENTRYPOINT ["jmeter"]
