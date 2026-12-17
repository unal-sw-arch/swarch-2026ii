long start = Long.parseLong(props.getProperty('lab05.start_ms', Long.toString(prev.getStartTime())))
long rampEnd = start + Long.parseLong(props.getProperty('ramp_seconds', '60')) * 1000
long steadyEnd = rampEnd + Long.parseLong(props.getProperty('steady_seconds', '300')) * 1000
vars.put('phase', prev.getStartTime() < rampEnd ? 'ramp' : prev.getStartTime() < steadyEnd ? 'steady' : 'after')
vars.put('test_start_ms', Long.toString(start))
vars.put('measurement', props.getProperty('lab05.measurement', 'unknown'))
vars.put('video_id', props.getProperty('video_id', ''))
vars.put('run_id', props.getProperty('run_id', 'unspecified'))
vars.put('body_bytes', Integer.toString(prev.getResponseData().length))
String backend = (prev.getResponseHeaders() =~ /(?im)^X-NexoPlay-Streaming-Backend:\s*([^\r\n]+)/).with {
    it.find() ? it.group(1).trim() : 'direct'
}
vars.put('backend', backend)
