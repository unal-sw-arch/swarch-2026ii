// Does not logout/retry requests or modify server-side state.
def state = props.remove('prometeo.performance.state')
try {
    if (state != null) {
        try { state.support.finishPhases(state) } finally { state.loader.close() }
    }
    SampleResult.setSuccessful(true)
    SampleResult.setResponseCode('200')
    SampleResult.setResponseMessage('MEMORY_REFERENCES_RELEASED')
} catch (Throwable ignored) {
    SampleResult.setSuccessful(false)
    SampleResult.setResponseCode('GENERATOR_FATAL')
    SampleResult.setResponseMessage('CLEANUP_FAILED_NO_DETAILS')
} finally {
    vars.remove('order_id')
    vars.remove('perf_request')
    vars.remove('perf_prepare_failed')
    vars.remove('perf_phase_done')
    SampleResult.setResponseData(new byte[0])
    SampleResult.setSamplerData('')
    SampleResult.setRequestHeaders('')
    SampleResult.setResponseHeaders('')
}
return null
