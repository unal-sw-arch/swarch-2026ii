import groovy.json.JsonOutput
import groovy.json.JsonSlurper
import java.net.http.HttpClient
import java.net.http.HttpRequest
import java.net.http.HttpResponse
import java.nio.charset.StandardCharsets
import java.nio.file.Files
import java.nio.file.LinkOption
import java.nio.file.Path
import java.nio.file.attribute.PosixFilePermissions
import java.security.KeyPairGenerator
import java.security.KeyStore
import java.security.MessageDigest
import java.security.Signature
import java.security.interfaces.ECPublicKey
import java.security.spec.ECGenParameterSpec
import java.time.Duration
import java.time.Instant
import javax.net.ssl.SSLContext
import javax.net.ssl.SSLParameters
import javax.net.ssl.TrustManagerFactory

/** No mutable statics: keys/tokens are immutable snapshots, signers are request-local. */
class PerfSupport {
    static final String PHASE_HEADER =
        'phase,start_ms,stable_start_ms,end_ms,drain_end_ms,vu,entered_ms,exited_ms\n'

    static class LoginHttpFailure extends RuntimeException {
        final int status
        LoginHttpFailure(int status) { super('LOGIN_HTTP_FAILED'); this.status = status }
    }

    static String failureCode(Throwable error, String stage) {
        if (stage == 'fatal') { return 'GENERATOR_FATAL' }
        Throwable cause = error
        while ((cause instanceof java.util.concurrent.ExecutionException ||
                cause instanceof java.util.concurrent.CompletionException) && cause.cause != null) {
            cause = cause.cause
        }
        if (cause instanceof Error) { return 'GENERATOR_FATAL' }
        if (cause instanceof LoginHttpFailure) { return Integer.toString(cause.status) }
        if (cause instanceof java.util.concurrent.TimeoutException ||
            cause instanceof java.net.http.HttpTimeoutException) { return 'CLIENT_TIMEOUT' }
        if (cause instanceof java.util.concurrent.CancellationException ||
            cause instanceof InterruptedException) { return 'CLIENT_CANCELLED' }
        if (cause instanceof javax.net.ssl.SSLException) { return 'CLIENT_TLS_ERROR' }
        if (cause instanceof IOException || cause instanceof java.nio.channels.UnresolvedAddressException) {
            return 'CLIENT_CONNECTION_ERROR'
        }
        stage == 'transport' ? 'GENERATOR_FATAL' :
            stage == 'contract' ? 'CLIENT_CONTRACT_ERROR' : 'CLIENT_PREPARATION_ERROR'
    }

    static boolean safeArguments(List<String> arguments) {
        boolean heapDump = false
        boolean attachDisabled = false
        for (String argument : arguments) {
            if (['-javaagent:', '-agentlib:', '-agentpath:', '-Xrun', '-Xdebug',
                 '-XX:OnError=', '-XX:OnOutOfMemoryError=', '-XX:StartFlightRecording',
                 '-Xlog'].any { argument.startsWith(it) }) { return false }
            if (argument == '-XX:+HeapDumpOnOutOfMemoryError') { heapDump = true }
            if (argument == '-XX:-HeapDumpOnOutOfMemoryError') { heapDump = false }
            if (argument == '-XX:+DisableAttachMechanism') { attachDisabled = true }
            if (argument == '-XX:-DisableAttachMechanism') { attachDisabled = false }
        }
        !heapDump && attachDisabled
    }

    static void checkRuntime(Properties properties) {
        if (!safeArguments(java.lang.management.ManagementFactory.runtimeMXBean.inputArguments) ||
            ['javax.net.debug', 'java.security.debug', 'jdk.httpclient.HttpClient.log',
             'jdk.internal.httpclient.debug', 'jdk.internal.httpclient.websocket.debug',
             'com.sun.management.jmxremote', 'com.sun.management.jmxremote.port'].any {
                System.getProperty(it) != null
            } || org.apache.logging.log4j.LogManager.rootLogger.level.toString() != 'OFF') {
            throw new IllegalStateException('UNSAFE_RUNTIME')
        }
        ['response_data', 'response_data.on_error', 'samplerData', 'requestHeaders',
         'responseHeaders', 'url', 'response_message', 'assertion_results_failure_message'].each {
            if (properties.getProperty('jmeter.save.saveservice.' + it) != 'false') {
                throw new IllegalStateException('UNSAFE_RESULTS_PROFILE')
            }
        }
        if (properties.containsKey('sample_variables')) {
            throw new IllegalStateException('UNSAFE_RESULTS_PROFILE')
        }
    }

    static String b64(byte[] value) {
        Base64.urlEncoder.withoutPadding().encodeToString(value)
    }

    static byte[] fixed32(BigInteger value) {
        if (value.signum() < 0 || value.bitLength() > 256) {
            throw new IllegalArgumentException('INVALID_COORDINATE')
        }
        byte[] source = value.toByteArray()
        byte[] result = new byte[32]
        int count = Math.min(source.length, 32)
        System.arraycopy(source, source.length - count, result, 32 - count, count)
        result
    }

    static Map installation() {
        def generator = KeyPairGenerator.getInstance('EC')
        generator.initialize(new ECGenParameterSpec('secp256r1'))
        def pair = generator.generateKeyPair()
        ECPublicKey pub = (ECPublicKey) pair.public
        // RFC 7638 canonical key ordering. Never include private component d.
        def jwk = Collections.unmodifiableMap([
            crv: 'P-256', kty: 'EC',
            x: b64(fixed32(pub.w.affineX)), y: b64(fixed32(pub.w.affineY))
        ])
        String thumbprint = b64(MessageDigest.getInstance('SHA-256').digest(
            JsonOutput.toJson(jwk).getBytes(StandardCharsets.UTF_8)))
        Collections.unmodifiableMap([key: pair.private, publicKey: pub,
                                    jwk: jwk, thumbprint: thumbprint])
    }

    static String proof(Map session, String method, String target, String token = null) {
        URI uri = URI.create(target)
        if (uri.scheme != 'https' || uri.rawQuery != null || uri.rawFragment != null ||
            uri.rawUserInfo != null || !uri.host) {
            throw new IllegalArgumentException('INVALID_DPOP_TARGET')
        }
        def claims = [jti: UUID.randomUUID().toString(), iat: Instant.now().epochSecond,
                      htm: method, htu: target]
        if (token != null) {
            claims.ath = b64(MessageDigest.getInstance('SHA-256').digest(
                token.getBytes(StandardCharsets.US_ASCII)))
        }
        String header = b64(JsonOutput.toJson(
            [alg: 'ES256', typ: 'dpop+jwt', jwk: session.jwk]).getBytes(StandardCharsets.UTF_8))
        String payload = b64(JsonOutput.toJson(claims).getBytes(StandardCharsets.UTF_8))
        String input = header + '.' + payload
        // java.security.Signature is MUTABLE: one new instance for every proof.
        def signer = Signature.getInstance('SHA256withECDSAinP1363Format')
        signer.initSign(session.key)
        signer.update(input.getBytes(StandardCharsets.US_ASCII))
        byte[] signature = signer.sign()
        if (signature.length != 64) {
            throw new IllegalStateException('INVALID_ES256_WIDTH')
        }
        input + '.' + b64(signature)
    }

    static Path privateFile(String name, Path repository) {
        if (!name) {
            throw new IllegalArgumentException('MISSING_PRIVATE_FILE')
        }
        Path path = Path.of(name)
        if (!path.isAbsolute() || Files.isSymbolicLink(path) ||
            !Files.isRegularFile(path, LinkOption.NOFOLLOW_LINKS)) {
            throw new IllegalArgumentException('INVALID_PRIVATE_FILE')
        }
        Path real = path.toRealPath()
        if (real.startsWith(repository.toRealPath()) ||
            Files.getPosixFilePermissions(real) != PosixFilePermissions.fromString('rw-------') ||
            Files.getOwner(real).name != System.getProperty('user.name')) {
            throw new IllegalArgumentException('PRIVATE_FILE_POLICY')
        }
        real
    }

    /** Single-line RFC4180 fields; quoted commas/escaped quotes work, multiline is forbidden. */
    static List<String> csvLine(String line) {
        if (line.indexOf('\u0000') >= 0 || line.contains('\r') || line.contains('\n')) {
            throw new IllegalArgumentException('INVALID_CSV_CONTROL')
        }
        def fields = []
        def field = new StringBuilder()
        boolean quoted = false
        boolean closed = false
        for (int i = 0; i < line.length(); i++) {
            char c = line.charAt(i)
            if (quoted) {
                if (c == '"') {
                    if (i + 1 < line.length() && line.charAt(i + 1) == '"') {
                        field.append('"')
                        i++
                    } else {
                        quoted = false
                        closed = true
                    }
                } else {
                    field.append(c)
                }
            } else if (c == ',') {
                fields.add(field.toString())
                field.setLength(0)
                closed = false
            } else if (c == '"' && field.length() == 0 && !closed) {
                quoted = true
            } else if (closed || c == '"') {
                throw new IllegalArgumentException('INVALID_CSV_QUOTES')
            } else {
                field.append(c)
            }
        }
        if (quoted) {
            throw new IllegalArgumentException('INVALID_CSV_QUOTES')
        }
        fields.add(field.toString())
        fields
    }

    static long positiveId(String text) {
        if (!(text ==~ /[1-9][0-9]{0,18}/)) {
            throw new IllegalArgumentException('INVALID_POSITIVE_ID')
        }
        long value = Long.parseLong(text)
        if (value < 1) {
            throw new IllegalArgumentException('INVALID_POSITIVE_ID')
        }
        value
    }

    static List<Map> credentials(Path file) {
        if (Files.size(file) > 200000) {
            throw new IllegalArgumentException('CSV_TOO_LARGE')
        }
        List<String> lines = Files.readAllLines(file, StandardCharsets.UTF_8)
        // Dos encabezados aceptados: el canónico de P2 y el que genera P3.
        def layouts = [
            (['username', 'password', 'hall_id', 'product_1_id',
              'product_2_id', 'product_3_id']): [2, [3, 4, 5]],
            (['username', 'password', 'user_id', 'hall_id', 'product_id_1',
              'product_id_2', 'product_id_3', 'product_id_4', 'product_id_5']):
                [3, [4, 5, 6]],
        ]
        def header = lines ? csvLine(lines[0]) : []
        def layout = layouts[header]
        if (lines.size() != 21 || layout == null) {
            throw new IllegalArgumentException('CSV_EXPECTS_HEADER_AND_20_ROWS')
        }
        int hallIndex = layout[0]
        def productIndexes = layout[1]
        def rows = lines.drop(1).collect { line ->
            def cells = csvLine(line)
            if (cells.size() != header.size() || cells[0].size() < 3 || cells[0].size() > 80 ||
                cells[0] != cells[0].trim().toLowerCase(Locale.ROOT) ||
                cells[1].size() < 12 || cells[1].size() > 4096 ||
                cells.any { value -> value.any { ch -> Character.isISOControl((char) ch) } }) {
                throw new IllegalArgumentException('INVALID_CSV_ROW')
            }
            def products = productIndexes.collect { positiveId(cells[it]) }
            [username: cells[0], password: cells[1],
             hall: positiveId(cells[hallIndex]), products: Collections.unmodifiableList(products)]
        }
        if (rows.collect { it.username }.toSet().size() != 20) {
            throw new IllegalArgumentException('CSV_EXPECTS_20_DISTINCT_WAITERS')
        }
        rows
    }

    static int integer(Properties props, String name, int minimum, int maximum) {
        String text = props.getProperty(name)
        if (!text || !(text ==~ /[0-9]+/)) {
            throw new IllegalArgumentException('INVALID_TIMING_OR_USERS')
        }
        int value = Integer.parseInt(text)
        if (value < minimum || value > maximum) {
            throw new IllegalArgumentException('INVALID_TIMING_OR_USERS')
        }
        value
    }

    static Map config(Properties props, Path repository) {
        if (Runtime.version().feature() < 17 ||
            System.getProperty('jdk.internal.httpclient.disableHostnameVerification', 'false') != 'false' ||
            System.getProperty('jdk.httpclient.enableAllMethodRetry', 'false') != 'false' ||
            System.getProperty('jdk.httpclient.disableRetryConnect') != 'true') {
            throw new IllegalArgumentException('UNSAFE_OR_UNSUPPORTED_JVM')
        }
        URI origin = URI.create(props.getProperty('origin', ''))
        if (origin.scheme != 'https' || !origin.host || origin.rawPath ||
            origin.rawUserInfo != null || origin.rawQuery != null || origin.rawFragment != null ||
            origin.port == 0 || origin.port > 65535) {
            throw new IllegalArgumentException('EXPECTS_EXACT_HTTPS_ORIGIN_NO_TRAILING_SLASH')
        }
        int users = integer(props, 'users', 1, 10000)
        int ramp = integer(props, 'rampup', 0, 86400)
        int duration = integer(props, 'duration', 1, 86400)
        int warmup = integer(props, 'warmup', 0, 86400)
        if (warmup + ramp >= duration) {
            throw new IllegalArgumentException('NO_STABLE_WINDOW')
        }
        def storeFile = privateFile(props.getProperty('truststore'), repository)
        String password = System.getenv('PROMETEO_PERF_TRUSTSTORE_PASSWORD')
        if (!password) {
            throw new IllegalArgumentException('MISSING_TRUSTSTORE_PASSWORD_ENV')
        }
        def store = KeyStore.getInstance('PKCS12')
        char[] passwordChars = password.toCharArray()
        try {
            Files.newInputStream(storeFile).withCloseable { store.load(it, passwordChars) }
        } finally {
            Arrays.fill(passwordChars, (char) 0)
        }
        def aliases = Collections.list(store.aliases())
        if (!aliases || aliases.any {
            !store.isCertificateEntry(it) ||
                !(store.getCertificate(it) instanceof java.security.cert.X509Certificate) ||
                store.getCertificate(it).basicConstraints < 0
        }) {
            throw new IllegalArgumentException('TRUSTSTORE_EXPECTS_CA_CERTIFICATES_ONLY')
        }
        aliases.each { store.getCertificate(it).checkValidity() }
        def managers = TrustManagerFactory.getInstance(TrustManagerFactory.defaultAlgorithm)
        managers.init(store)
        def ssl = SSLContext.getInstance('TLS')
        ssl.init(null, managers.trustManagers, null)
        def parameters = new SSLParameters()
        parameters.endpointIdentificationAlgorithm = 'HTTPS'
        def client = HttpClient.newBuilder().sslContext(ssl).sslParameters(parameters)
            .connectTimeout(Duration.ofSeconds(10)).followRedirects(HttpClient.Redirect.NEVER)
            .version(HttpClient.Version.HTTP_1_1).build()
        def csv = privateFile(props.getProperty('credentials_csv'), repository)
        def phases = privateFile(props.getProperty('phase_metadata'), repository)
        String phaseHeader = PHASE_HEADER
        if (phases == csv || phases == storeFile || Files.size(phases) > phaseHeader.length() ||
            (Files.size(phases) > 0 && Files.readString(phases) != phaseHeader)) {
            throw new IllegalArgumentException('PHASE_FILE_MUST_BE_NEW_AND_SEPARATE')
        }
        Collections.unmodifiableMap([origin: origin.toString(), users: users, rampup: ramp,
            duration: duration, warmup: warmup, client: client,
            csv: csv, phases: phases,
            deadlineMs: integer(props, 'request_timeout_ms', 1, 60000)])
    }

    static Map phase(Map state, String name, int vu = 0) {
        // A metadata/state error is fatal to the generator, never another iteration.
        synchronized (state.clocks) {
            def existing = state.clocks.get(name)
            if (existing != null) { return existing }
            long start = System.currentTimeMillis()
            long nanoStart = System.nanoTime()
            int seconds = name == 'warmup' ? state.config.warmup :
                state.config.duration - state.config.warmup
            long stable = start + (name == 'load' ? state.config.rampup * 1000L : 0L)
            long end = start + seconds * 1000L
            Files.writeString(state.config.phases, "${name},${start},${stable},${end},,,,\n",
                StandardCharsets.UTF_8, java.nio.file.StandardOpenOption.APPEND)
            def entered = new java.util.concurrent.ConcurrentHashMap()
            entered.put(vu, start)
            def result = Collections.unmodifiableMap([startMs: start, stableMs: stable, endMs: end,
                deadline: nanoStart + seconds * 1000000000L,
                lastEnd: new java.util.concurrent.atomic.AtomicLong(),
                entered: entered, exited: new java.util.concurrent.ConcurrentHashMap()])
            state.clocks.put(name, result)
            result
        }
    }

    static void finishPhases(Map state) {
        String text = PHASE_HEADER
        ['warmup', 'load'].each { name ->
            def phase = state.clocks.get(name)
            if (phase != null) {
                long drainEnd = Math.max(phase.lastEnd.get(),
                    phase.exited.values().collect { it as long }.max() ?: 0L)
                text += "${name},${phase.startMs},${phase.stableMs},${phase.endMs},${drainEnd},,,\n"
                phase.entered.keySet().sort().each { vu ->
                    text += "${name}.vu,,,,,${vu},${phase.entered.get(vu)},${phase.exited.get(vu) ?: ''}\n"
                }
            }
        }
        Files.writeString(state.config.phases, text, StandardCharsets.UTF_8)
    }

    static Map request(Map config, Map session, String path, Map body, boolean login = false) {
        String target = config.origin + path
        String token = login ? null : session.token
        def builder = HttpRequest.newBuilder(URI.create(target))
            .timeout(Duration.ofMillis(config.deadlineMs ?: 15000L)).header('Content-Type', 'application/json')
            .header('DPoP', proof(session, 'POST', target, token))
        if (!login) {
            builder.header('Authorization', 'DPoP ' + token)
                .header('X-Prometeo-Client', 'operational')
        }
        // Request/token/body live only in memory and are never attached to SampleResult.
        [http: builder.POST(HttpRequest.BodyPublishers.ofString(
             JsonOutput.toJson(body), StandardCharsets.UTF_8)).build()]
    }

    static def send(Map config, Map request) {
        long budget = (config.deadlineMs ?: 15000L) * 1000000L
        long start = System.nanoTime()
        def future = config.client.sendAsync(request.http,
            HttpResponse.BodyHandlers.ofString(StandardCharsets.UTF_8))
        try {
            return future.get(Math.max(0L, budget - (System.nanoTime() - start)),
                java.util.concurrent.TimeUnit.NANOSECONDS)
        } catch (java.util.concurrent.TimeoutException | InterruptedException error) {
            future.cancel(true) // Abandon this POST; never resubmit it.
            if (error instanceof InterruptedException) { Thread.currentThread().interrupt() }
            throw error
        } catch (java.util.concurrent.ExecutionException error) {
            throw error.cause
        }
    }

    static Map login(Map config, Map row) {
        Map key = installation()
        def response = send(config, request(config, key, '/api/v1/auth/login',
            [username: row.username, password: row.password, client: 'operational'], true))
        if (response.statusCode() != 200) {
            throw new LoginHttpFailure(response.statusCode())
        }
        def body = new JsonSlurper().parseText(response.body())
        if (body.token_type != 'DPoP' || body.user?.role != 'waiter' ||
            body.user?.username != row.username ||
            !(body.token instanceof String) || !(body.token ==~ /[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+/)) {
            throw new IllegalStateException('LOGIN_CONTRACT_FAILED')
        }
        positiveId(body.user?.id?.toString() ?: '')
        def claims = new JsonSlurper().parseText(new String(
            Base64.urlDecoder.decode(body.token.split('\\.')[1]), StandardCharsets.UTF_8))
        if (claims.cnf?.jkt != key.thumbprint || claims.aud != 'operational' ||
            claims.role != 'waiter' || claims.username != row.username ||
            claims.sub != body.user.id.toString() || !(claims.exp instanceof Number) ||
            claims.exp.longValue() <= Instant.now().epochSecond + config.duration + 60) {
            throw new IllegalStateException('LOGIN_KEY_BINDING_OR_LIFETIME_FAILED')
        }
        // This is a TLS-protected binding/shape check, NOT RS256 issuer verification.
        Collections.unmodifiableMap([key: key.key, publicKey: key.publicKey, jwk: key.jwk,
            thumbprint: key.thumbprint, token: body.token, hall: row.hall, products: row.products])
    }

    static String orderId(String responseBody) {
        def body = new JsonSlurper().parseText(responseBody)
        def id = body.order?.id
        if (!(id instanceof Integer || id instanceof Long || id instanceof BigInteger)) {
            throw new IllegalArgumentException('INVALID_ORDER_ID')
        }
        positiveId(id.toString()).toString()
    }
}
