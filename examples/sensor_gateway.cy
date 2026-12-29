-- Collects the values of CoAP sensors and serves them over HTTP, so that a browser or a dashboard can read devices that
-- speak only CoAP. It observes each sensor (`coap.observe`): the sensor sends its state as CBOR when it changes, and the
-- gateway answers HTTP requests with the last state as JSON, without asking the sensor again.
-- Everything runs on the fibers of one thread, so the watchers and the HTTP handler share the `Board` without a lock.
-- A sensor that went away without a word is `online` for about a minute and a half more: its last state counts for 60
-- seconds, and then it has 20 seconds to answer.
--   cyber examples/sensor_gateway.cy kitchen=coap://192.168.1.20/climate attic=coap://192.168.1.21/climate
--   cyber examples/sensor_gateway.cy -listen=0.0.0.0:8080 kitchen=coap://192.168.1.20/climate
--   curl http://127.0.0.1:8080/sensors/kitchen
--   cyber examples/sensor_gateway.cy
-- Without arguments it runs with two pretend sensors on this computer and shows what a visitor gets.
use coap
use http
use http_server
use net
use os
use time
use url

-- What a sensor sends, as a CBOR map with these keys.
type Climate:
    temp float
    humidity int

type Sensor:
    -- The last state, which stays when the sensor is gone.
    climate ?Climate = none
    online bool = false

-- The state of the gateway: the watchers write it and the HTTP handler reads it.
type Board:
    sensors Map[str, Sensor] = {}

-- Follows a sensor for ever. After an error it is offline, and is tried again after `pause`. A sensor that cannot be
-- observed answers once, so it is asked each time.
fn watch(board ^Board, name str, uri str, pause time.Duration) -> void:
    while:
        follow(board, name, uri) !else |err|:
            eprint('%{name}: %{err}')
            board.sensors[name].online = false
        time.sleep(pause)

fn follow(board ^Board, name str, uri str) -> !void:
    obs := coap.observe(uri, {accept: coap.Cbor, timeout: time.seconds(20)})!
    while obs.next()! |res|:
        if !res.ok():
            eprint('%{name}: the sensor answered with %{res.status}')
            board.sensors[name].online = false
            return
        board.sensors[name] = {climate: res.cbor(Climate)!, online: true}

fn handler(board ^Board) -> http_server.Handler:
    return fn(req &http_server.Request) -> !http_server.Response:
        if req.method != 'GET':
            return http_server.text('Only GET is allowed.\n', 405)
        if req.path == '/sensors':
            return http_server.json(&board.sensors)
        if req.path.strip_prefix('/sensors/') |part|:
            name := url.decode_component(part) !else part
            if board.sensors.get(name) |sensor|:
                return http_server.json(sensor)
        return http_server.text('Not found.\n', 404)

fn serve(l net.Listener, board ^Board, opts http_server.Options) -> !void:
    http_server.serve(move l, handler(board), opts)!
    -- An error of a fiber cancels the others of its scope: the watchers, which never end on their own.
    return error.Stopped

-- Runs the gateway until `opts` stops the HTTP server.
fn run(l net.Listener, sensors Map[str, str], pause time.Duration, opts http_server.Options) -> !void:
    board := ^Board{}
    try:
        scope |s|:
            for sensors |e|:
                board.sensors[e.key] = {}
                s.start(watch, {board, e.key, e.value, pause})
            s.start(serve, {move l, board, opts})
    else |err|:
        if err != error.Stopped:
            return err

-- A pretend sensor, whose temperature a `PUT` changes.
fn sensor(sock net.UdpSocket, first Climate, stop Future[void]) -> !void:
    news := coap.Notifier.new({'/climate'})
    coap.serve(move sock, measure(^first, news), {notifier: news, stop: stop})!

fn measure(climate ^Climate, news coap.Notifier) -> coap.Handler:
    return fn(req &coap.Request) -> !coap.Response:
        switch '%{req.method} %{req.path}':
            case 'GET /climate': return coap.cbor(climate.*)!
            case 'PUT /climate':
                climate.temp = float.parse(req.text()!)!
                news.changed('/climate')
                return coap.Response{status: 204}
            else: return coap.Response{status: 404}

-- Reads the gateway before and after the kitchen gets warmer, and stops everything.
fn visit(gateway str, kitchen str, stop FutureResolver[void]) -> !void:
    -- Both sensors have answered when no state is `null`.
    print(wait_for(gateway + '/sensors', |text| !text.contains('null'))!)
    _ = coap.request('PUT', kitchen, {payload: '23.5'.to_bytes()})!
    print(wait_for(gateway + '/sensors/kitchen', |text| text.contains('23.5'))!)
    print(http.get(gateway + '/sensors/cellar')!.status)
    stop.complete()

fn wait_for(uri str, done Func[fn(str) -> bool]) -> !str:
    for 0..200:
        text := http.get(uri)!.text()!
        if done(text):
            return text
        time.sleep(time.millis(20))
    return error.TimedOut

fn demo() -> !void:
    l := net.listen('127.0.0.1', 0)!
    kitchen, attic := net.udp_bind('127.0.0.1', 0)!, net.udp_bind('127.0.0.1', 0)!
    gateway := 'http://127.0.0.1:%{l.port()}'
    urls := Map[str, str]{
        'kitchen': 'coap://127.0.0.1:%{kitchen.port()}/climate',
        'attic': 'coap://127.0.0.1:%{attic.port()}/climate',
    }
    stop := FutureResolver.new(void)
    scope |s|:
        s.start(visit, {gateway, urls['kitchen'], stop})
        s.start(sensor, {move kitchen, {temp: 21.5, humidity: 40}, stop.future()})
        s.start(sensor, {move attic, {temp: 17.0, humidity: 55}, stop.future()})
        s.start(run, {move l, urls, time.seconds(5), {stop: stop.future()}})

fn main() -> !void:
    args := os.parse_args({'listen'})
    if args.rest.len() == 1 and args.get('listen') == none:
        demo()!
        return
    var sensors Map[str, str] = {}
    for args.rest[1..] |arg|:
        pair := arg.split_once('=') ?else:
            eprint('Expected a sensor like `kitchen=coap://192.168.1.20/climate`, found `%{arg}`.')
            os.exit(2)
        if !pair.after.starts_with('coap://'):
            eprint('Expected a URL like `coap://192.168.1.20/climate`, found `%{pair.after}`.')
            os.exit(2)
        sensors[pair.before] = pair.after
    if sensors.size() == 0:
        eprint('No sensors to follow.')
        os.exit(2)
    at := net.split_host_port(args.get('listen') ?else '127.0.0.1:8080') !else:
        eprint('Expected a `-listen` like `127.0.0.1:8080`.')
        os.exit(2)
    l := net.listen(at.host, at.port) !else |err|:
        eprint('Could not listen on `%{at.host}:%{at.port}`: %{err}')
        os.exit(1)
    print('http://%{net.join_host_port(at.host, l.port())}/sensors')
    run(move l, sensors, time.seconds(5), {signals: {.interrupt, .terminate}})!
