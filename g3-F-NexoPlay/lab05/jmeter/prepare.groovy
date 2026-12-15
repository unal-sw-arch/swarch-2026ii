SampleResult.setIgnore()
if (props.getProperty('lab05.preflight_ok') != 'true') {
    SampleResult.setStopThread(true)
    return null
}
synchronized (props) {
    if (!props.containsKey('lab05.start_ms')) props.put('lab05.start_ms', Long.toString(System.currentTimeMillis()))
}
if (vars.get('segment_index') == null) {
    vars.put('segment_index', '0')
    vars.put('next_due_ms', Long.toString(System.currentTimeMillis()))
    vars.put('master_url', props.getProperty('lab05.master_url'))
}
vars.put('refresh_playlists', Boolean.toString(vars.getObject('segments') == null ||
    Integer.parseInt(vars.get('segment_index')) % Integer.parseInt(props.getProperty('playlist_refresh_segments', '15')) == 0))
return null
