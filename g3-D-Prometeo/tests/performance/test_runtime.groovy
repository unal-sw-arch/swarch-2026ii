/**
 * Real JMeter engine and real plan/scripts, FAKE in-memory transport.
 * No sockets, credentials, JTL or performance claims. Original setup is tested
 * separately fail-closed; this harness injects fake sessions, not login success.
 */
import java.time.Duration
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.atomic.AtomicLong
import org.apache.jmeter.engine.StandardJMeterEngine
import org.apache.jmeter.protocol.java.sampler.JSR223Sampler
import org.apache.jmeter.samplers.SampleEvent
import org.apache.jmeter.samplers.SampleListener
import org.apache.jmeter.testelement.AbstractTestElement
import org.apache.jmeter.util.JMeterUtils
import org.apache.jmeter.save.SaveService
import org.apache.jorphan.collections.SearchByClass

class OfflineSupport {
    final def real
    final AtomicLong next = new AtomicLong()
    final def sent = new CopyOnWriteArrayList()
    final def assignments = new ConcurrentHashMap()
    final def phaseStarts = new ConcurrentHashMap()
    OfflineSupport(def real) { this.real = real }
    def phase(Map state, String name, int vu) {
        phaseStarts.putIfAbsent(name, System.nanoTime())
        real.phase(state, name, vu)
    }
    void finishPhases(Map state) { real.finishPhases(state) }
    String failureCode(Throwable error, String stage) { real.failureCode(error, stage) }
    def positiveId(String id) { real.positiveId(id) }
    def orderId(String body) { real.orderId(body) }
    def request(Map config, Map session, String path, Map body) {
        assignments.put(Thread.currentThread().name, session.slot)
        [path: path, body: body, slot: session.slot]
    }
    def send(Map config, Map request) {
        Thread.sleep(5)
        sent.add(request)
        String path = request.path
        if (path.endsWith('/orders')) {
            long id = next.incrementAndGet()
            // Second create is a protocol failure, NOT an HTTP failure.
            return [statusCode: { 201 }, body: { '{"order":{"id":' + (id == 2 ? 0 : id) + '}}' }]
        }
        if (path.endsWith('/1/items/batch')) {
            return [statusCode: { 503 }, body: { 'OFFLINE_SENSITIVE_RESPONSE' }]
        }
        [statusCode: { 200 }, body: { 'OFFLINE_SENSITIVE_RESPONSE' }]
    }
}

class OfflineListener extends AbstractTestElement implements SampleListener {
    static final def results = new CopyOnWriteArrayList()
    void sampleOccurred(SampleEvent event) {
        def result = event.result
        results.add([label: result.sampleLabel, code: result.responseCode,
                     success: result.successful, time: result.time,
                     clean: result.responseData.length == 0 && !result.samplerData &&
                         !result.requestHeaders && !result.responseHeaders &&
                         result.getURL() == null &&
                         !result.responseMessage.contains('OFFLINE_SENSITIVE')])
    }
    void sampleStarted(SampleEvent ignored) {}
    void sampleStopped(SampleEvent ignored) {}
}

File directory = new File(args[0]).canonicalFile
JMeterUtils.setJMeterHome(new File(args[1]).canonicalPath)
JMeterUtils.loadJMeterProperties(new File(directory, 'safe_results.properties').path)
JMeterUtils.initLocale()
SaveService.loadProperties()
def loader = new GroovyClassLoader(this.class.classLoader)
def real = loader.parseClass(new File(directory, 'perf_support.groovy'))

[[users: 1, warmup: 0, rampup: 0, duration: 1],
 [users: 25, warmup: 1, rampup: 1, duration: 3],
 [users: 1, warmup: 0, rampup: 0, duration: 60, fatal: true]].each { timing ->
    def metadata = java.nio.file.Files.createTempFile(
        java.nio.file.Path.of('/tmp/opencode'), 'p2-offline-readiness-', '.csv')
    try {
    OfflineListener.results.clear()
    def support = new OfflineSupport(real)
    def properties = JMeterUtils.getJMeterProperties()
    timing.each { key, value -> properties.setProperty(key, value.toString()) }
    properties.setProperty('plan_dir', directory.path)
    def state = [support: support, config: timing + [
                     phases: timing.fatal ? metadata.resolve('impossible-child') : metadata],
                 sessions: (0..<20).collect { [slot: it, hall: 1, products: [2, 2, 3]] },
                 clocks: new ConcurrentHashMap(), loader: [close: {}]]
    properties.put('prometeo.offline.fixture', state)
    def tree = SaveService.loadTree(new File(directory, 'order_flow.jmx'))
    def search = new SearchByClass(JSR223Sampler)
    tree.traverse(search)
    def setup = search.searchResults.find { it.name == 'setup.login20' }
    setup.setProperty('filename', '')
    setup.setProperty('cacheKey', '')
    setup.setProperty('script', "props.put('prometeo.performance.state', props.remove('prometeo.offline.fixture')); SampleResult.setSamplerData(''); null")
    tree.add(tree.getArray()[0], new OfflineListener())
    def engine = new StandardJMeterEngine()
    engine.configure(tree)
    long runStart = System.nanoTime()
    engine.runTest()
    engine.awaitTermination(Duration.ofSeconds(30))
    assert properties.get('prometeo.performance.state') == null
    def results = OfflineListener.results
    assert results.every { it.clean }
    if (timing.fatal) {
        assert results.count { it.code == 'GENERATOR_FATAL' && !it.success } == 1
        assert support.sent.empty
        assert System.nanoTime() - runStart < 5000000000L
        return
    }
    def loadClock = state.clocks.get('load')
    assert loadClock.entered.size() == timing.users
    assert loadClock.entered.values().every { it <= loadClock.stableMs }
    assert loadClock.exited.size() == timing.users
    assert loadClock.exited.values().every { it >= loadClock.endMs }
    assert results.count { it.label == 'teardown.memory' && it.success } == 1
    assert results.any { it.code == '503' && !it.success }
    assert results.any { it.code == 'CLIENT_CONTRACT_ERROR' && !it.success }
    assert results.any { it.label == 'load.close' && it.success }
    assert !support.sent.any { it.path.endsWith('/1/close') }
    assert !support.sent.any { it.path.contains('/2/items/') || it.path.endsWith('/2/close') }
    assert support.sent.findAll { it.path.endsWith('/items/batch') }.every {
        it.body.items.size() == 3 && it.body.items.every { line -> line.quantity == 1 }
    }
    assert support.sent.findAll { it.path.endsWith('/close') }.every {
        it.body == [paymentMethod: 'cash']
    }
    support.assignments.each { name, slot ->
        // JMeter thread names are '<group name> <group index>-<1-based VU>'.
        int oneBased = name.substring(name.lastIndexOf('-') + 1).toInteger()
        assert slot == (oneBased - 1) % 20
    }
    if (timing.warmup == 0) {
        assert !results.any { it.label.startsWith('warmup.') }
        assert !support.phaseStarts.containsKey('warmup')
    } else {
        assert support.phaseStarts.load >= support.phaseStarts.warmup + 1000000000L
    }
    // A successful create that passed validation must reach close before phase exit.
    def successfulIds = support.sent.findAll { it.path.endsWith('/orders') }.size()
    (3..successfulIds).each { id ->
        assert support.sent.any { it.path.endsWith("/${id}/close") }
    }
    } finally {
        java.nio.file.Files.delete(metadata)
    }
}
println 'PASS: real JMeter engine, 25 VUs/mod20, full stable readiness, fatal metadata stops without requests, cleanup; FAKE transport, NO HTTP/JTL'
