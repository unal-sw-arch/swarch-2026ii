try {
    if (prev.getResponseCode() != '200') throw new IllegalStateException('Master HTTP ' + prev.getResponseCode())
    if (!(prev.getContentType() ?: '').toLowerCase().contains('mpegurl')) throw new IllegalArgumentException('Wrong master content type')
    def hls = props.get('lab05.hls')
    def rendition = hls.rendition(prev.getResponseDataAsString(), new URI(vars.get('master_url')), 720)
    vars.put('rendition_url', rendition.uri.toString())
} catch (Exception error) {
    prev.setSuccessful(false)
    prev.setResponseMessage(error.toString())
    prev.setStopThread(true)
}
