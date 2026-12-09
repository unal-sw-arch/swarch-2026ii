/**
 * Real loopback TLS handshakes for the production transport in perf_support.
 * Cases: trusted CA + matching IP SAN (accepted); unknown CA (rejected);
 * trusted CA + wrong hostname (rejected). Synthetic fixtures only, no Prometeo
 * server, credentials or performance claim. Fixtures live outside the repo and
 * are removed at the end.
 * Requires PROMETEO_PERF_TRUSTSTORE_PASSWORD with a synthetic value and the
 * JVM safety flags used by the harness (retry connect disabled, attach disabled).
 */
import com.sun.net.httpserver.HttpsConfigurator
import com.sun.net.httpserver.HttpsServer
import java.nio.charset.StandardCharsets
import java.nio.file.Files
import java.nio.file.Path
import java.nio.file.attribute.PosixFilePermissions
import java.security.KeyStore
import java.util.concurrent.atomic.AtomicInteger
import javax.net.ssl.KeyManagerFactory
import javax.net.ssl.SSLContext

def directory = Path.of(args[0]).toRealPath()
def support = new GroovyClassLoader(this.class.classLoader).parseClass(
    directory.resolve('perf_support.groovy').toFile())
assert System.getenv('PROMETEO_PERF_TRUSTSTORE_PASSWORD') : 'MISSING_SYNTHETIC_PASSWORD'
assert System.getProperty('jdk.httpclient.disableRetryConnect') == 'true'
assert System.getProperty('jdk.httpclient.enableAllMethodRetry', 'false') == 'false'
assert System.getProperty('jdk.internal.httpclient.disableHostnameVerification', 'false') == 'false'
assert System.getProperty('javax.net.debug') == null

def mode600 = PosixFilePermissions.fromString('rw-------')
Path fixture = Files.createTempDirectory(Path.of('/tmp/opencode'), 'p2-tls-')
def quiet = { List<String> command ->
    def process = new ProcessBuilder(command.collect { it.toString() })
        .redirectOutput(ProcessBuilder.Redirect.DISCARD)
        .redirectError(ProcessBuilder.Redirect.DISCARD)
        .start()
    assert process.waitFor() == 0 : 'OFFLINE_FIXTURE_COMMAND_FAILED'
}
def openssl = { List<String> arguments -> quiet(['openssl'] + arguments) }

try {
    // Two CAs: only ca1 enters the client truststore.
    (1..2).each { number ->
        openssl(['ecparam', '-name', 'prime256v1', '-genkey', '-noout',
                 '-out', fixture.resolve("ca${number}.key").toString()])
        openssl(['req', '-x509', '-new', '-sha256', '-days', '2',
                 '-key', fixture.resolve("ca${number}.key").toString(),
                 '-subj', "/CN=P2 synthetic CA ${number}",
                 '-addext', 'basicConstraints=critical,CA:TRUE',
                 '-addext', 'keyUsage=critical,keyCertSign,cRLSign',
                 '-out', fixture.resolve("ca${number}.crt").toString()])
    }
    // server(name, signing CA, SAN extension): the only variable across cases.
    def server = { String name, int ca, String san ->
        openssl(['ecparam', '-name', 'prime256v1', '-genkey', '-noout',
                 '-out', fixture.resolve("${name}.key").toString()])
        openssl(['req', '-new', '-sha256', '-key', fixture.resolve("${name}.key").toString(),
                 '-subj', "/CN=${name}", '-out', fixture.resolve("${name}.csr").toString()])
        def extensions = fixture.resolve("${name}.ext")
        Files.writeString(extensions,
            "subjectAltName=${san}\nbasicConstraints=critical,CA:FALSE\n" +
            "keyUsage=critical,digitalSignature\nextendedKeyUsage=serverAuth\n")
        openssl(['x509', '-req', '-sha256', '-days', '2',
                 '-in', fixture.resolve("${name}.csr").toString(),
                 '-CA', fixture.resolve("ca${ca}.crt").toString(),
                 '-CAkey', fixture.resolve("ca${ca}.key").toString(),
                 '-CAcreateserial', '-extfile', extensions.toString(),
                 '-out', fixture.resolve("${name}.crt").toString()])
        def store = fixture.resolve("${name}.p12")
        openssl(['pkcs12', '-export', '-name', 'server',
                 '-inkey', fixture.resolve("${name}.key").toString(),
                 '-in', fixture.resolve("${name}.crt").toString(),
                 '-out', store.toString(),
                 '-passout', 'env:PROMETEO_PERF_TRUSTSTORE_PASSWORD'])
        Files.setPosixFilePermissions(store, mode600)
        store
    }
    def trusted = server('server-ip', 1, 'IP:127.0.0.1')
    def unknownCa = server('server-unknown-ca', 2, 'IP:127.0.0.1')
    def wrongName = server('server-wrong-name', 1, 'DNS:wrong.invalid')

    def truststore = fixture.resolve('trust.p12')
    quiet([Path.of(System.getProperty('java.home'), 'bin', 'keytool').toString(),
        '-importcert', '-noprompt', '-alias', 'ca1', '-storetype', 'PKCS12',
        '-keystore', truststore.toString(),
        '-file', fixture.resolve('ca1.crt').toString(),
        '-storepass:env', 'PROMETEO_PERF_TRUSTSTORE_PASSWORD'])
    Files.setPosixFilePermissions(truststore, mode600)

    def csv = fixture.resolve('synthetic.csv')
    Files.writeString(csv, 'username,password,hall_id,product_1_id,product_2_id,product_3_id\n' +
        (0..<20).collect { "tls_waiter_${it},synthetic-password-only,1,2,2,3\n" }.join(''))
    Files.setPosixFilePermissions(csv, mode600)

    def pass = System.getenv('PROMETEO_PERF_TRUSTSTORE_PASSWORD').toCharArray()
    def expect = { Path keystore, String caseName, boolean accepted ->
        def hits = new AtomicInteger()
        def store = KeyStore.getInstance('PKCS12')
        Files.newInputStream(keystore).withCloseable { store.load(it, pass) }
        def managers = KeyManagerFactory.getInstance(KeyManagerFactory.defaultAlgorithm)
        managers.init(store, pass)
        def context = SSLContext.getInstance('TLS')
        context.init(managers.keyManagers, null, null)
        def http = HttpsServer.create(new java.net.InetSocketAddress(
            java.net.InetAddress.getByName('127.0.0.1'), 0), 0)
        http.httpsConfigurator = new HttpsConfigurator(context)
        http.createContext('/api/v1/auth/login') { exchange ->
            hits.incrementAndGet()
            byte[] body = '{"synthetic":true}'.getBytes(StandardCharsets.UTF_8)
            exchange.sendResponseHeaders(200, body.length)
            exchange.responseBody.withCloseable { it.write(body) }
        }
        http.start()
        try {
            def phases = fixture.resolve("phases-${caseName}.csv")
            Files.writeString(phases, support.PHASE_HEADER)
            Files.setPosixFilePermissions(phases, mode600)
            def properties = new Properties()
            ['users': '1', 'rampup': '0', 'duration': '60', 'warmup': '0',
             'request_timeout_ms': '5000',
             'origin': "https://127.0.0.1:${http.address.port}",
             'truststore': truststore.toString(),
             'credentials_csv': csv.toString(),
             'phase_metadata': phases.toString()].each { key, value ->
                properties.setProperty(key, value)
            }
            def config = support.config(properties, directory.parent.parent.parent)
            def session = support.installation()
            def request = support.request(config, session, '/api/v1/auth/login',
                [username: 'synthetic', password: 'synthetic', client: 'operational'], true)
            if (accepted) {
                def response = support.send(config, request)
                assert response.statusCode() == 200
                assert hits.get() == 1
            } else {
                boolean rejected = false
                String code = null
                try {
                    support.send(config, request)
                } catch (Throwable error) {
                    rejected = true
                    code = support.failureCode(error, 'transport')
                }
                assert rejected : "CASE_NOT_REJECTED: ${caseName}"
                assert code == 'CLIENT_TLS_ERROR' : "WRONG_CLASSIFICATION: ${caseName}:${code}"
                assert hits.get() == 0 : "REJECTED_REQUEST_REACHED_HANDLER: ${caseName}"
            }
        } finally {
            http.stop(0)
        }
    }

    expect(trusted, 'trusted-ip-san', true)
    expect(unknownCa, 'unknown-ca', false)
    expect(wrongName, 'wrong-hostname', false)
    println 'PASS: real loopback TLS with production transport — trusted IP SAN accepted; unknown CA and wrong hostname rejected as CLIENT_TLS_ERROR; no request reached the handler on rejection'
} finally {
    // Delete only files this test created, never recursive broad cleanup.
    Files.list(fixture).withCloseable { paths ->
        paths.forEach { path -> Files.deleteIfExists(path) }
    }
    Files.deleteIfExists(fixture)
}
