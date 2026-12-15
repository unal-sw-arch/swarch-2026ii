import java.net.URI

/** Parse the actual VOD manifests; never invent segment filenames. */
class Hls {
    static URI sameOrigin(URI base, String reference) {
        URI resolved = base.resolve(reference.trim())
        int basePort = base.port == -1 ? (base.scheme == 'https' ? 443 : 80) : base.port
        int port = resolved.port == -1 ? (resolved.scheme == 'https' ? 443 : 80) : resolved.port
        if (resolved.scheme != base.scheme || resolved.host != base.host || port != basePort ||
                resolved.userInfo != null || resolved.fragment != null) {
            throw new IllegalArgumentException('HLS URI must stay on the selected public origin: ' + resolved)
        }
        return resolved
    }

    static Map rendition(String text, URI master, int height) {
        List<String> lines = text.readLines().collect { it.trim() }.findAll { it }
        if (!lines || lines[0] != '#EXTM3U') throw new IllegalArgumentException('Invalid master playlist')
        for (int i = 0; i < lines.size(); i++) {
            if (!lines[i].startsWith('#EXT-X-STREAM-INF:')) continue
            // Strip the tag before parsing attributes (RESOLUTION can be first).
            def resolution = lines[i].substring(lines[i].indexOf(':') + 1) =~ /(?:^|,)RESOLUTION=(\d+)x(\d+)/
            if (!resolution.find() || Integer.parseInt(resolution.group(2)) != height) continue
            def bandwidth = lines[i] =~ /(?:[:,])BANDWIDTH=(\d+)/
            for (int j = i + 1; j < lines.size(); j++) {
                if (lines[j].startsWith('#EXT-X-STREAM-INF:')) break
                if (!lines[j].startsWith('#')) return [uri: sameOrigin(master, lines[j]),
                    bandwidth: bandwidth.find() ? Long.parseLong(bandwidth.group(1)) : null]
            }
        }
        throw new IllegalArgumentException('Master has no ' + height + 'p rendition')
    }

    static List<Map> segments(String text, URI playlist) {
        List<String> lines = text.readLines().collect { it.trim() }.findAll { it }
        if (!lines || lines[0] != '#EXTM3U' || !lines.contains('#EXT-X-ENDLIST')) {
            throw new IllegalArgumentException('Expected a complete VOD media playlist')
        }
        List<Map> result = []
        Double duration = null
        for (String line : lines) {
            if (line.startsWith('#EXT-X-KEY:') || line.startsWith('#EXT-X-MAP:') || line.startsWith('#EXT-X-BYTERANGE:')) {
                throw new IllegalArgumentException('This plan expects the unencrypted MPEG-TS output of the NexoPlay encoder')
            }
            if (line.startsWith('#EXTINF:')) {
                duration = Double.parseDouble(line.substring(8).split(',')[0])
                if (!Double.isFinite(duration) || duration <= 0) throw new IllegalArgumentException('Invalid EXTINF duration')
            } else if (!line.startsWith('#')) {
                if (duration == null) throw new IllegalArgumentException('Segment missing EXTINF')
                result.add([uri: sameOrigin(playlist, line), duration: duration])
                duration = null
            }
        }
        if (!result || duration != null) throw new IllegalArgumentException('Empty or incomplete media playlist')
        return result
    }
}
