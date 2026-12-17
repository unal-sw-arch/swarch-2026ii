// Run from the feature worktree root using JMeter's bundled Groovy runtime.
Class hls = new GroovyClassLoader(getClass().classLoader).parseClass(new File('lab05/jmeter/Hls.groovy'))
URI master = new URI('http://localhost:8082/videos/v/hls/master.m3u8')
def rendition = hls.rendition('#EXTM3U\n#EXT-X-STREAM-INF:RESOLUTION=1280x720,BANDWIDTH=123\n720p/index.m3u8\n', master, 720)
assert rendition.uri.toString() == 'http://localhost:8082/videos/v/hls/720p/index.m3u8'
assert rendition.bandwidth == 123
def segments = hls.segments('#EXTM3U\n#EXTINF:3.92,\nreal.ts?token=a%2Fb\n#EXT-X-ENDLIST\n', rendition.uri)
assert segments[0].uri.toString().endsWith('/720p/real.ts?token=a%2Fb')
assert segments[0].duration == 3.92d
for (String ref : ['http://replica:8082/a.ts', '//another/a.ts', 'https://localhost:8082/a.ts']) {
    boolean failed = false
    try { hls.sameOrigin(master, ref) } catch (IllegalArgumentException expected) { failed = true }
    assert failed : ref
}
boolean failed = false
try { hls.segments('#EXTM3U\n#EXTINF:NaN,\na.ts\n#EXT-X-ENDLIST', rendition.uri) }
catch (IllegalArgumentException expected) { failed = true }
assert failed
def loader = new GroovyClassLoader(getClass().classLoader)
new File('lab05/jmeter').listFiles().findAll { it.name.endsWith('.groovy') }.each { loader.parseClass(it) }
println 'HLS parser: relative URLs, query strings, 720p and invalid manifests verified'
println 'All external Groovy scripts compiled successfully'
