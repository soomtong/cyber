-- The first `next` after a pause of more than 30 seconds asks the server again. Before (2026-12-29), it returned the old
-- state, and the changes after it did not come until its Max-Age passed. Takes 32 seconds.
-- expected: `21` or later first, and then `22`. Before: `20`, and then a wait.
use coap
use net
use time

type State:
    temp str = '20'

fn handler(s ^State) -> coap.Handler:
    return fn(req &coap.Request) -> !coap.Response:
        return coap.text(s.temp)

fn serve_all(sock net.UdpSocket, s ^State, news coap.Notifier, stop Future[void]) -> !void:
    coap.serve(move sock, handler(s), {notifier: news, stop: stop, ack_timeout: time.millis(300)})!

fn client(port int, s ^State, news coap.Notifier, stop FutureResolver[void]) -> !void:
    obs := coap.observe('coap://127.0.0.1:%{port}/temp')!
    s.temp = '21'
    news.changed('/temp')
    time.sleep(time.seconds(32))
    print(obs.next()!.?.text()!)
    s.temp = '22'
    news.changed('/temp')
    start := time.monotonic()
    while obs.next()!.?.text()! != '22':
        pass
    print('22 after %{(time.monotonic() - start).secs()} s')
    obs.close()
    stop.complete()

sock := net.udp_bind('127.0.0.1', 0)!
port := sock.port()
s := ^State{}
news := coap.Notifier.new({'/temp'})
stop := FutureResolver.new(void)
scope |g|:
    g.start(serve_all, {move sock, s, news, stop.future()})
    g.start(client, {port, s, news, stop})
