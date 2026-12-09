/** Real offline tests of the SAME Groovy implementation; no HTTP or JTL. */
import groovy.json.JsonSlurper
import groovy.json.JsonOutput
import java.nio.file.Files
import java.nio.file.Path
import java.security.MessageDigest
import java.security.Signature
import java.util.concurrent.Callable
import java.util.concurrent.Executors

def directory = Path.of(args[0]).toRealPath()
def support = new GroovyClassLoader(this.class.classLoader).parseClass(
    directory.resolve('perf_support.groovy').toFile())
def rejects = { Closure operation ->
    boolean rejected = false
    try { operation() } catch (Exception ignored) { rejected = true }
    assert rejected
}
assert support.fixed32(BigInteger.ZERO) == new byte[32]
assert support.fixed32(BigInteger.ONE)[31] == 1
assert support.fixed32(new BigInteger('ff' * 32, 16)).every { (it & 255) == 255 }
rejects { support.fixed32(BigInteger.valueOf(-1)) }
rejects { support.fixed32(BigInteger.ONE.shiftLeft(256)) }
assert support.csvLine('a,"b,c","d""e",f') == ['a', 'b,c', 'd"e', 'f']
['"a', 'a"b', '"a"x', "a\u0000b"].each { invalid ->
    rejects { support.csvLine(invalid) }
}
assert support.orderId('{"order":{"id":42}}') == '42'
['{"order":{"id":0}}', '{"order":{"id":-1}}', '{"order":{"id":1.5}}',
 '{"order":{"id":"1"}}', '{"order":{"id":9223372036854775808}}', '{}'].each { invalid ->
    rejects { support.orderId(invalid) }
}

def session = support.installation()
assert session.jwk.keySet() == ['crv', 'kty', 'x', 'y'].toSet()
assert Base64.urlDecoder.decode(session.jwk.x).length == 32
assert Base64.urlDecoder.decode(session.jwk.y).length == 32
def point = new java.security.spec.ECPoint(
    new BigInteger(1, Base64.urlDecoder.decode(session.jwk.x)),
    new BigInteger(1, Base64.urlDecoder.decode(session.jwk.y)))
def jwkPublic = java.security.KeyFactory.getInstance('EC').generatePublic(
    new java.security.spec.ECPublicKeySpec(point, session.publicKey.params))
assert jwkPublic.encoded == session.publicKey.encoded
String target = 'https://offline.invalid:8443/api/v1/operation/orders/42/close'
String token = 'offline.token.fixture'
def verify = { String compact, boolean authenticated ->
    def segments = compact.split('\\.')
    def header = new JsonSlurper().parse(Base64.urlDecoder.decode(segments[0]))
    def claims = new JsonSlurper().parse(Base64.urlDecoder.decode(segments[1]))
    assert header.alg == 'ES256' && header.typ == 'dpop+jwt'
    assert header.jwk == session.jwk
    assert claims.htm == 'POST' && claims.htu == target
    assert Math.abs(java.time.Instant.now().epochSecond - claims.iat) < 10
    assert UUID.fromString(claims.jti)
    if (authenticated) {
        assert claims.ath == support.b64(MessageDigest.getInstance('SHA-256').digest(
            token.getBytes('US-ASCII')))
    } else {
        assert !claims.containsKey('ath')
    }
    byte[] raw = Base64.urlDecoder.decode(segments[2])
    assert raw.length == 64
    def verifier = Signature.getInstance('SHA256withECDSAinP1363Format')
    verifier.initVerify(jwkPublic)
    verifier.update((segments[0] + '.' + segments[1]).getBytes('US-ASCII'))
    assert verifier.verify(raw)
    claims.jti
}
verify(support.proof(session, 'POST', target), false)
verify(support.proof(session, 'POST', target, token), true)
rejects { support.proof(session, 'POST', target + '?secret=not-real', token) }
rejects { support.proof(session, 'POST', target + '#fragment', token) }
def pool = Executors.newFixedThreadPool(12)
try {
    def futures = (0..<240).collect {
        pool.submit({ -> verify(support.proof(session, 'POST', target, token), true) } as Callable)
    }
    assert futures.collect { it.get() }.toSet().size() == 240
} finally {
    pool.shutdownNow()
}

// Real login parser + signer, fake HttpClient only: never a network operation.
String invalidClaim = ''
def fakeClient = [sendAsync: { outgoing, handler ->
    assert outgoing.uri().path == '/api/v1/auth/login'
    def loginProof = outgoing.headers().firstValue('DPoP').get().split('\\.')
    def protectedHeader = new JsonSlurper().parse(Base64.urlDecoder.decode(loginProof[0]))
    def loginClaims = new JsonSlurper().parse(Base64.urlDecoder.decode(loginProof[1]))
    assert !loginClaims.containsKey('ath')
    def jwk = protectedHeader.jwk
    String fingerprint = support.b64(MessageDigest.getInstance('SHA-256').digest(
        JsonOutput.toJson([crv: jwk.crv, kty: jwk.kty, x: jwk.x, y: jwk.y]).getBytes('UTF-8')))
    def access = [aud: 'operational', role: 'waiter', sub: '1', username: 'offline_waiter',
                  cnf: [jkt: fingerprint],
                  exp: java.time.Instant.now().epochSecond + 43200]
    if (invalidClaim == 'binding') { access.cnf.jkt = 'invalid' }
    if (invalidClaim == 'aud') { access.aud = 'admin' }
    if (invalidClaim == 'expiry') { access.exp = 0 }
    def body = [token_type: invalidClaim == 'type' ? 'Bearer' : 'DPoP',
                user: [id: 1, username: 'offline_waiter', role: 'waiter'],
                token: 'e30.' + support.b64(JsonOutput.toJson(access).getBytes('UTF-8')) + '.AA']
    java.util.concurrent.CompletableFuture.completedFuture(
        [statusCode: { 200 }, body: { JsonOutput.toJson(body) }])
}]
def fakeConfig = [origin: 'https://offline.invalid', duration: 60, client: fakeClient]
def fakeRow = [username: 'offline_waiter', password: 'offline-password-only',
               hall: 1L, products: [2L, 2L, 3L]]
def bound = support.login(fakeConfig, fakeRow)
assert bound.token && bound.thumbprint
assert bound.jwk.keySet() == ['crv', 'kty', 'x', 'y'].toSet()
['binding', 'aud', 'expiry', 'type'].each { invalid ->
    invalidClaim = invalid
    rejects { support.login(fakeConfig, fakeRow) }
}

// Generated, ephemeral fake fixtures; these are NOT production users or a load result.
Path fixture = Files.createTempFile(directory, 'offline_csv_', '.tmp')
try {
    String header = 'username,password,hall_id,product_1_id,product_2_id,product_3_id\n'
    def rows = (0..<20).collect { "offline_waiter_${it},offline-password-only,1,2,2,3" }
    Files.writeString(fixture, header + rows.join('\n') + '\n')
    def credentials = support.credentials(fixture)
    assert credentials.size() == 20
    assert credentials[0].products == [2L, 2L, 3L] // Repeated products ARE permitted.
    Files.writeString(fixture, header + rows.take(19).join('\n') + '\n')
    rejects { support.credentials(fixture) }
    rows[19] = rows[0]
    Files.writeString(fixture, header + rows.join('\n') + '\n')
    rejects { support.credentials(fixture) }
} finally {
    Files.delete(fixture)
}

// El CSV que genera P3 (environment/seed_load_data.py) se acepta tal cual.
Path p3Fixture = Files.createTempFile(directory, 'offline_p3_csv_', '.tmp')
try {
    String p3Header = 'username,password,user_id,hall_id,' +
        'product_id_1,product_id_2,product_id_3,product_id_4,product_id_5\n'
    def p3Rows = (0..<20).collect {
        "lab5_mesero${String.format('%02d', it + 1)},offline-password-only,10,1,2,3,4,5,6"
    }
    Files.writeString(p3Fixture, p3Header + p3Rows.join('\n') + '\n')
    def p3Credentials = support.credentials(p3Fixture)
    assert p3Credentials.size() == 20
    assert p3Credentials[0].hall == 1L
    assert p3Credentials[0].products == [2L, 3L, 4L]
    Files.writeString(p3Fixture, p3Header + p3Rows.take(19).join('\n') + '\n')
    rejects { support.credentials(p3Fixture) }
} finally {
    Files.delete(p3Fixture)
}

Path phaseFixture = Files.createTempFile(directory, 'offline_phase_', '.tmp')
try {
    def state = [config: [warmup: 30, rampup: 30, duration: 180, phases: phaseFixture],
                 clocks: new java.util.concurrent.ConcurrentHashMap()]
    def warmup = support.phase(state, 'warmup')
    def load = support.phase(state, 'load')
    assert support.phase(state, 'load').is(load)
    assert warmup.endMs - warmup.startMs == 30000
    assert load.stableMs - load.startMs == 30000
    assert load.endMs - load.stableMs == 120000
    assert load.endMs - load.startMs == 150000
    load.lastEnd.set(load.endMs + 10)
    support.finishPhases(state)
    def lines = Files.readAllLines(phaseFixture)
    assert lines[0] == support.PHASE_HEADER.trim()
    assert lines.size() == 5 && lines[3].contains(',' + (load.endMs + 10) + ',')
} finally {
    Files.delete(phaseFixture)
}
println 'PASS: fixed32, CSV, positive order.id, ES256/claims/ath, 240 concurrent proofs, login binding negatives and phase math; no HTTP'
