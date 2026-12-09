// No response bodies, URL, request data, headers or raw exception messages in results.
// JMeter 5.6.3 preserves an explicitly ended result. End immediately after
// send (last response byte), before JSON parsing and result bookkeeping.
def state = props.get('prometeo.performance.state')
String stage = 'fatal'
try {
    if (vars.get('perf_phase_done') != null) {
        SampleResult.setIgnore()
        SampleResult.setStopThread(true)
        return
    }
    if (vars.get('perf_prepare_failed') != null) {
        SampleResult.setSuccessful(false)
        SampleResult.setResponseCode(vars.get('perf_prepare_failed'))
        SampleResult.setResponseMessage('FAILED_NO_DETAILS')
        if (vars.get('perf_prepare_failed') == 'GENERATOR_FATAL') {
            SampleResult.setStopTestNow(true)
        }
        return
    }
    if (state == null) { throw new IllegalStateException('MISSING_STATE') }
    def request = vars.getObject('perf_request')
    long transportStart = SampleResult.currentTimeInMillis()
    SampleResult.setIdleTime(transportStart - SampleResult.getStartTime())
    def response
    stage = 'transport'
    try {
        response = state.support.send(state.config, request)
    } finally {
        SampleResult.sampleEnd()
        SampleResult.setTimeStamp(transportStart)
        try {
            def phase = state.clocks.get(Parameters.split(' ')[0])
            if (phase == null) { throw new IllegalStateException('MISSING_PHASE') }
            phase.lastEnd.accumulateAndGet(SampleResult.getEndTime(),
                { long left, long right -> Math.max(left, right) } as java.util.function.LongBinaryOperator)
        } catch (Throwable error) {
            stage = 'fatal'
            throw error
        }
    }
    stage = 'contract'
    String step = Parameters.split(' ')[1]
    int expected = step == 'create' ? 201 : 200
    int status = response.statusCode()
    SampleResult.setResponseCode(Integer.toString(status))
    SampleResult.setResponseMessage(status == expected ? 'HTTP_OK' : 'UNEXPECTED_HTTP_STATUS')
    SampleResult.setSuccessful(status == expected)
    // Body is examined locally and discarded, also on failure.
    if (status == expected && step == 'create') {
        vars.put('order_id', state.support.orderId(response.body()))
    }
} catch (Throwable error) {
    SampleResult.setSuccessful(false)
    SampleResult.setResponseCode(state == null ? 'GENERATOR_FATAL' :
        state.support.failureCode(error, stage))
    SampleResult.setResponseMessage('FAILED_NO_DETAILS')
    if (SampleResult.getResponseCode() == 'GENERATOR_FATAL') { SampleResult.setStopTestNow(true) }
} finally {
    if (SampleResult.isStopTestNow()) {
        def abandoned = props.remove('prometeo.performance.state')
        if (abandoned != null) {
            try { abandoned.loader.close() } catch (Throwable ignoredClose) {}
        }
    }
    vars.remove('perf_request')
    vars.remove('perf_prepare_failed')
    vars.remove('perf_phase_done')
    SampleResult.setResponseData(new byte[0])
    SampleResult.setSamplerData('')
    SampleResult.setRequestHeaders('')
    SampleResult.setResponseHeaders('')
    if (!SampleResult.isSuccessful() || Parameters.endsWith(' close')) {
        vars.remove('order_id')
    }
}
return null
