/**
 * Offline TLS configuration guards. Generates a disposable synthetic CA with
 * the existing JDK keytool; never starts a server or performs HTTP/handshakes.
 * Set PROMETEO_PERF_TRUSTSTORE_PASSWORD to a synthetic test-only value.
 */
import java.nio.file.Files
import java.nio.file.Path
import java.nio.file.attribute.PosixFilePermissions

def directory = Path.of(args[0]).toRealPath()
def support = new GroovyClassLoader(this.class.classLoader).parseClass(
    directory.resolve('perf_support.groovy').toFile())
assert System.getenv('PROMETEO_PERF_TRUSTSTORE_PASSWORD')
def mode600 = PosixFilePermissions.fromString('rw-------')
def runKeytool = { List<String> arguments ->
    def command = [Path.of(System.getProperty('java.home'), 'bin', 'keytool').toString()] + arguments
    def process = new ProcessBuilder(command).redirectOutput(ProcessBuilder.Redirect.DISCARD)
        .redirectError(ProcessBuilder.Redirect.DISCARD).start()
    assert process.waitFor() == 0 : 'OFFLINE_FIXTURE_KEYTOOL_FAILED'
}
def rejects = { Closure operation ->
    boolean rejected = false
    try { operation() } catch (Exception ignored) { rejected = true }
    assert rejected
}
def profile = new Properties()
Files.newInputStream(directory.resolve('safe_results.properties')).withCloseable { profile.load(it) }
support.checkRuntime(profile)
profile.setProperty('sample_variables', 'offline-only')
rejects { support.checkRuntime(profile) }
profile.remove('sample_variables')
System.setProperty('javax.net.debug', 'all')
rejects { support.checkRuntime(profile) }
System.clearProperty('javax.net.debug')
Path fixture = Files.createTempDirectory(Path.of('/tmp/opencode'), 'p2-offline-config-')
try {
    String keyStore = fixture.resolve('synthetic-key.p12').toString()
    String certificate = fixture.resolve('synthetic-ca.pem').toString()
    String trustStore = fixture.resolve('synthetic-trust.p12').toString()
    def passwordOption = ['-storepass:env', 'PROMETEO_PERF_TRUSTSTORE_PASSWORD']
    runKeytool(['-genkeypair', '-alias', 'offline-ca', '-keyalg', 'EC',
        '-groupname', 'secp256r1', '-dname', 'CN=OfflineTestCA',
        '-ext', 'bc:c', '-ext', 'ku=keyCertSign,cRLSign', '-validity', '1',
        '-storetype', 'PKCS12', '-keystore', keyStore] + passwordOption)
    runKeytool(['-exportcert', '-rfc', '-alias', 'offline-ca',
        '-keystore', keyStore, '-file', certificate] + passwordOption)
    runKeytool(['-importcert', '-noprompt', '-alias', 'offline-ca',
        '-storetype', 'PKCS12', '-keystore', trustStore, '-file', certificate] + passwordOption)
    Path csv = fixture.resolve('synthetic.csv')
    String header = 'username,password,hall_id,product_1_id,product_2_id,product_3_id\n'
    Files.writeString(csv, header + (0..<20).collect {
        "offline_waiter_${it},offline-password-only,1,2,2,3\n"
    }.join(''))
    Path phases = Files.createFile(fixture.resolve('phases.csv'))
    [Path.of(keyStore), Path.of(trustStore), csv, phases].each {
        Files.setPosixFilePermissions(it, mode600)
    }
    Properties properties = new Properties()
    [origin: 'https://offline.invalid:8443', users: '1', rampup: '0', warmup: '0',
     duration: '60', request_timeout_ms: '15000', truststore: trustStore, credentials_csv: csv.toString(),
     phase_metadata: phases.toString()].each { name, value ->
        properties.setProperty(name, value)
    }
    def config = support.config(properties, directory.parent.parent.parent)
    assert config.client.sslParameters().endpointIdentificationAlgorithm == 'HTTPS'
    assert config.client.followRedirects() == java.net.http.HttpClient.Redirect.NEVER
    assert config.client.version() == java.net.http.HttpClient.Version.HTTP_1_1
    assert support.credentials(config.csv).size() == 20
    System.setProperty('jdk.internal.httpclient.disableHostnameVerification', 'true')
    rejects { support.config(properties, directory.parent.parent.parent) }
    System.setProperty('jdk.internal.httpclient.disableHostnameVerification', 'false')
    System.setProperty('jdk.httpclient.disableRetryConnect', 'false')
    rejects { support.config(properties, directory.parent.parent.parent) }
    System.setProperty('jdk.httpclient.disableRetryConnect', 'true')
    System.setProperty('jdk.httpclient.enableAllMethodRetry', 'true')
    rejects { support.config(properties, directory.parent.parent.parent) }
    System.setProperty('jdk.httpclient.enableAllMethodRetry', 'false')
    properties.setProperty('truststore', keyStore)
    rejects { support.config(properties, directory.parent.parent.parent) }
    properties.setProperty('truststore', trustStore)
    properties.setProperty('phase_metadata', csv.toString())
    rejects { support.config(properties, directory.parent.parent.parent) }
    properties.setProperty('phase_metadata', phases.toString())
    Files.writeString(phases, 'not-a-new-metadata-file')
    rejects { support.config(properties, directory.parent.parent.parent) }
    Files.writeString(phases, '')
    Files.setPosixFilePermissions(csv, PosixFilePermissions.fromString('rw-r--r--'))
    rejects { support.config(properties, directory.parent.parent.parent) }
} finally {
    // Delete ONLY files this test generated, no broad recursive cleanup.
    Files.list(fixture).withCloseable { paths -> paths.forEach { Files.delete(it) } }
    Files.delete(fixture)
}
println 'PASS: real PKCS12/CA parsing, HTTPS endpoint parameters, retry/hostname/private-file guards; NO HTTP or TLS handshake'
