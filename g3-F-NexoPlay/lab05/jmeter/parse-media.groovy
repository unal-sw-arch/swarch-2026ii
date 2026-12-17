try {
    if (prev.getResponseCode() != '200') throw new IllegalStateException('Media playlist HTTP ' + prev.getResponseCode())
    if (!(prev.getContentType() ?: '').toLowerCase().contains('mpegurl')) throw new IllegalArgumentException('Wrong media content type')
    List segments = props.get('lab05.hls').segments(prev.getResponseDataAsString(), new URI(vars.get('rendition_url')))
    vars.putObject('segments', segments)
} catch (Exception error) {
    prev.setSuccessful(false)
    prev.setResponseMessage(error.toString())
    prev.setStopThread(true)
}
