// All configuration/CSV rows are validated BEFORE any network request.
// Never log caught exceptions: HTTP/JSON exceptions may contain secrets.
def stateKey = 'prometeo.performance.state'
props.remove(stateKey)
def loader = null
def support = null
String stage = 'fatal'
try {
    if (org.apache.jmeter.util.JMeterUtils.getJMeterVersion() != '5.6.3') {
        throw new IllegalStateException('UNSUPPORTED_JMETER')
    }
    def directory = java.nio.file.Path.of(props.getProperty('plan_dir')).toRealPath()
    loader = new GroovyClassLoader(this.class.classLoader)
    support = loader.parseClass(directory.resolve('perf_support.groovy').toFile())
    support.checkRuntime(props) // Before opening CSV or reading credentials.
    def config = support.config(props, directory.parent.parent.parent)
    def rows = support.credentials(config.csv)
    def sessions = []
    try {
        // One setup thread, exactly 20 logins, sequential, no retry and no partial publication.
        stage = 'contract'
        rows.each { row -> sessions.add(support.login(config, row)) }
    } finally {
        rows.each { it.clear() }
        rows.clear()
    }
    props.put(stateKey, Collections.unmodifiableMap([
        support: support, config: config, sessions: Collections.unmodifiableList(sessions),
        loader: loader, clocks: new java.util.concurrent.ConcurrentHashMap()
    ]))
    SampleResult.setSuccessful(true)
    SampleResult.setResponseCode('200')
    SampleResult.setResponseMessage('SETUP_OK')
} catch (Throwable error) {
    props.remove(stateKey)
    if (loader != null) {
        try { loader.close() } catch (Throwable ignoredClose) {}
    }
    SampleResult.setSuccessful(false)
    SampleResult.setResponseCode(support == null ? 'GENERATOR_FATAL' : support.failureCode(error, stage))
    SampleResult.setResponseMessage('SETUP_FAILED_NO_DETAILS')
    // Emit the fixed-code failure before JMeter stops/flushes its collectors.
    SampleResult.setStopTestNow(true)
} finally {
    SampleResult.setResponseData(new byte[0])
    SampleResult.setSamplerData('')
    SampleResult.setRequestHeaders('')
    SampleResult.setResponseHeaders('')
}
return null
