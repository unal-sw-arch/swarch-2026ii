List segments = (List) vars.getObject('segments')
int index = Integer.parseInt(vars.get('segment_index'))
if (segments == null || index >= segments.size()) {
    // Do not loop a short clip and pass it off as a ten-minute video.
    throw new IllegalStateException('Playback exhausted the selected video; inspect the run before accepting results')
}
def segment = segments[index]
vars.put('segment_url', segment.uri.toString())
vars.put('segment_duration_s', segment.duration.toString())
