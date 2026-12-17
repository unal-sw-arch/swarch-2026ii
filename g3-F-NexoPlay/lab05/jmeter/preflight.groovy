import groovy.json.JsonSlurper
import java.net.HttpURLConnection
import java.net.URI

props.put('lab05.preflight_ok', 'false')
props.remove('lab05.start_ms')
try {
    String id = props.getProperty('video_id', '')
    UUID.fromString(id)
    URI base = new URI(props.getProperty('base_url', 'http://127.0.0.1:8082') + '/')
    if (!(base.scheme in ['http', 'https']) || !base.host || base.path != '/' || base.query || base.fragment || base.userInfo) {
        throw new IllegalArgumentException('base_url must be an HTTP(S) origin, without a path or trailing slash')
    }
    int users = Integer.parseInt(props.getProperty('users', '200'))
    int ramp = Integer.parseInt(props.getProperty('ramp_seconds', '60'))
    int steady = Integer.parseInt(props.getProperty('steady_seconds', '300'))
    int refresh = Integer.parseInt(props.getProperty('playlist_refresh_segments', '15'))
    if (users < 1 || ramp < 0 || steady < 1 || refresh < 1) throw new IllegalArgumentException('Invalid load settings')
    boolean functional = props.getProperty('functional_only', 'false') == 'true'
    if (functional && (users != 1 || ramp + steady > 30)) {
        throw new IllegalArgumentException('functional_only is limited to one user and at most 30 seconds')
    }
    if (!functional && users > 500) throw new IllegalArgumentException('Above 500 users requires an explicit plan review')
    Class hls = new GroovyClassLoader(getClass().classLoader).parseClass(
        new File(props.getProperty('scripts_dir', 'lab05/jmeter'), 'Hls.groovy'))
    props.put('lab05.hls', hls)
    def get = { URI uri ->
        HttpURLConnection connection = (HttpURLConnection) uri.toURL().openConnection()
        connection.connectTimeout = Integer.parseInt(props.getProperty('connect_timeout_ms', '5000'))
        connection.readTimeout = Integer.parseInt(props.getProperty('response_timeout_ms', '10000'))
        connection.instanceFollowRedirects = false
        connection.setRequestProperty('Accept-Encoding', 'identity')
        try {
            if (connection.responseCode != 200) throw new IllegalStateException('Preflight HTTP ' + connection.responseCode + ' at ' + uri)
            return connection.inputStream.withCloseable { it.getText('UTF-8') }
        } finally { connection.disconnect() }
    }
    def detail = new JsonSlurper().parseText(get(base.resolve('videos/' + id)))
    double duration = (detail.durationSeconds ?: 0) as double
    // The detail endpoint only returns COMPLETED videos. Require the exact ID.
    if (detail.id != id) throw new IllegalArgumentException('Unexpected video detail')
    URI master = base.resolve('videos/' + id + '/hls/master.m3u8')
    def rendition = hls.rendition(get(master), master, 720)
    List segments = hls.segments(get(rendition.uri), rendition.uri)
    double mediaDuration = segments.sum { it.duration } as double
    double required = Math.max(600d, ramp + steady + 4d)
    if (!functional && (duration < required || mediaDuration < required)) {
        throw new IllegalArgumentException('Performance run requires a real COMPLETED 720p video of at least ' + required +
            ' seconds; metadata=' + duration + ', playlist=' + mediaDuration + '. No load started.')
    }
    props.put('lab05.master_url', master.toString())
    props.put('lab05.media_duration_s', Double.toString(mediaDuration))
    props.put('lab05.mean_segment_s', Double.toString(mediaDuration / segments.size()))
    props.put('lab05.measurement', functional ? 'functional' : 'performance')
    props.put('lab05.preflight_ok', 'true')
    SampleResult.setSuccessful(true)
    SampleResult.setResponseCode('200')
    SampleResult.setResponseMessage('Preflight OK; measurement=' + props.get('lab05.measurement') +
        '; video_seconds=' + duration + '; media_seconds=' + mediaDuration + '; segments=' + segments.size())
    SampleResult.setResponseData(SampleResult.getResponseMessage(), 'UTF-8')
} catch (Exception error) {
    SampleResult.setSuccessful(false)
    SampleResult.setResponseCode('PREFLIGHT_FAILED')
    SampleResult.setResponseMessage(error.toString())
    SampleResult.setResponseData(error.toString(), 'UTF-8')
    SampleResult.setStopTest(true)
    log.error('Lab05 preflight rejected; no performance run started', error)
}
return null
