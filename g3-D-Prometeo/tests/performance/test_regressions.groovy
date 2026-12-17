/** Regression: real transport helper, never-completing future; no sockets/server. */
import java.util.concurrent.CompletableFuture
import java.util.concurrent.TimeoutException

def directory = new File(args[0]).canonicalFile
def support = new GroovyClassLoader(this.class.classLoader).parseClass(
    new File(directory, 'perf_support.groovy'))
def future = new CompletableFuture()
def client = [sendAsync: { request, handler -> future }]
long started = System.nanoTime()
boolean timedOut = false
try {
    support.send([client: client, deadlineMs: 40L], [http: null])
} catch (TimeoutException ignored) {
    timedOut = true
}
assert timedOut
assert future.cancelled
assert System.nanoTime() - started < 2000000000L
assert support.failureCode(new TimeoutException(), 'transport') == 'CLIENT_TIMEOUT'
assert support.failureCode(new javax.net.ssl.SSLHandshakeException('not logged'), 'transport') == 'CLIENT_TLS_ERROR'
assert support.failureCode(new java.net.ConnectException('not logged'), 'transport') == 'CLIENT_CONNECTION_ERROR'
assert support.safeArguments(['-XX:+DisableAttachMechanism',
    '-XX:+HeapDumpOnOutOfMemoryError', '-XX:-HeapDumpOnOutOfMemoryError'])
assert !support.safeArguments(['-XX:+DisableAttachMechanism', '-javaagent:offline-only'])
assert !support.safeArguments(['-XX:+DisableAttachMechanism', '-XX:+HeapDumpOnOutOfMemoryError'])
assert !support.safeArguments(['-XX:+DisableAttachMechanism', '-Xlog:all'])
println 'PASS: body future deadline cancels, fixed-safe classifications; NO HTTP'
