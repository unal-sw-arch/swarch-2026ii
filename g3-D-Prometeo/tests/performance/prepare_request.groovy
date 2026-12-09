// Compiled JSR223 PreProcessor: parameters are create, batch or close.
vars.remove('perf_request')
vars.remove('perf_prepare_failed')
vars.remove('perf_phase_done')
String stage = 'fatal'
try {
    def state = props.get('prometeo.performance.state')
    if (state == null) {
        throw new IllegalStateException('SETUP_NOT_READY')
    }
    def session = state.sessions[ctx.threadNum % 20]
    def arguments = Parameters.split(' ')
    String phase = arguments[0]
    String step = arguments[1]
    if (!(phase in ['warmup', 'load']) || !(step in ['create', 'batch', 'close'])) {
        throw new IllegalStateException('INVALID_STEP_CONFIGURATION')
    }
    String path
    Map body
    if (step == 'create') {
        vars.remove('order_id') // Never reuse a previous iteration's order.
        def clock = state.support.phase(state, phase, ctx.threadNum)
        clock.entered.putIfAbsent(ctx.threadNum, System.currentTimeMillis())
        if (System.nanoTime() >= clock.deadline) {
            clock.exited.putIfAbsent(ctx.threadNum, System.currentTimeMillis())
            vars.put('perf_phase_done', 'true')
            return
        }
        path = '/api/v1/operation/halls/' + session.hall + '/orders'
        body = [external: true]
    } else {
        stage = 'contract'
        String id = vars.get('order_id')
        state.support.positiveId(id ?: '')
        path = '/api/v1/operation/orders/' + id
        if (step == 'batch') {
            path += '/items/batch'
            body = [items: session.products.collect { [productId: it, quantity: 1] }]
        } else if (step == 'close') {
            path += '/close'
            body = [paymentMethod: 'cash']
        } else {
            throw new IllegalArgumentException('UNKNOWN_STEP')
        }
    }
    stage = 'prepare'
    vars.putObject('perf_request', state.support.request(state.config, session, path, body))
} catch (Throwable ignored) {
    vars.put('perf_prepare_failed', stage == 'fatal' || ignored instanceof Error ? 'GENERATOR_FATAL' :
        stage == 'contract' ? 'CLIENT_CONTRACT_ERROR' : 'CLIENT_PREPARATION_ERROR')
}
