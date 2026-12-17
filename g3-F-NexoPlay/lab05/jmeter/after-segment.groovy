byte[] data = prev.getResponseData()
if (prev.getResponseCode() != '200' || !(prev.getContentType() ?: '').toLowerCase().contains('video/mp2t') ||
        data.length < 188 || (data[0] & 0xff) != 0x47 || (data.length >= 376 && (data[188] & 0xff) != 0x47)) {
    prev.setSuccessful(false)
    prev.setResponseMessage('Unexpected HTTP/content type or invalid MPEG-TS sync bytes; ' + prev.getResponseMessage())
}
// Start-to-start pacing includes transfer time. A slow download reduces achieved
// load instead of adding an unconditional four-second sleep after completion.
long interval = Math.round(Double.parseDouble(vars.get('segment_duration_s')) * 1000)
vars.put('next_due_ms', Long.toString(Math.max(prev.getStartTime() + interval, prev.getEndTime())))
vars.put('segment_index', Integer.toString(Integer.parseInt(vars.get('segment_index')) + 1))
List segments = (List) vars.getObject('segments')
if (Integer.parseInt(vars.get('segment_index')) >= segments.size()) prev.setStopThread(true)
