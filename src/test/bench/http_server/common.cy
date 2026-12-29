-- The part that the three servers of this bench share: reading a request, the handlers and writing the response. The
-- servers differ only in where a connection and its handler run, so a difference in their numbers comes from that.
--
-- This is not a server to use. It reads requests without a body, and has no limits on time or on connections.
use net
use time

type Request:
    method str
    path str
    headers Map[str, str]

-- A handler is a plain function, which can run in a fiber and on another thread.
type Handler = fn(Request) -> str

const MaxHead = 16 * 1024

-- The work of a request, by its path:
-- - `/` answers at once, which leaves the cost of the server itself.
-- - `/cpu` computes for about a millisecond.
-- - `/wait` waits for 10 ms without the CPU, as for the answer of a database.
fn handle(req Request) -> str:
    switch req.path:
        case '/cpu':
            x := 0
            for 0..200000 |i|:
                x = (x + i) % 1000003
            return str(x)
        case '/wait':
            time.sleep(time.millis(10))
            return 'waited'
        else:
            return 'ok'

-- Answers the requests of a connection until it closes. An error of the socket ends the connection only.
fn serve(conn &net.Conn, handler Handler):
    answer_all(conn, handler) !else |err|:
        return

-fn answer_all(conn &net.Conn, handler Handler) -> !void:
    pending := ''
    buf := []byte(4096, 0)
    while:
        end := pending.index('\r\n\r\n') ?else:
            n := conn.read(buf.span())!
            if n == 0 or pending.len() > MaxHead:
                return
            pending += str(buf[0..n])
            continue
        lines := pending[0..end].split('\r\n')
        pending = pending[end + 4..]
        words := lines[0].split(' ')
        if words.len() != 3:
            conn.write('HTTP/1.1 400 Bad Request\r\nContent-Length: 0\r\nConnection: close\r\n\r\n')!
            return
        headers := Map[str, str]{}
        for lines[1..] |line|:
            colon := line.index(':') ?else continue
            headers[line[0..colon].lower()] = line[colon + 1..].trim(' ')
        keep := keeps_alive(words[2], headers.get('connection') ?else '')
        body := handler(Request{method: words[0], path: words[1], headers: move headers})
        state := if (keep) 'keep-alive' else 'close'
        conn.write('HTTP/1.1 200 OK\r\nContent-Length: %{body.len()}\r\nConnection: %{state}\r\n\r\n%{body}')!
        if !keep:
            return

-- HTTP/1.1 keeps a connection unless told to close it, and HTTP/1.0 (`ab`) closes it unless told to keep it.
-fn keeps_alive(version str, connection str) -> bool:
    if version == 'HTTP/1.1':
        return connection.lower() != 'close'
    return connection.lower() == 'keep-alive'

-- Listens on a free port and prints it for `run.py`.
fn listen() -> !net.Listener:
    l := net.listen('127.0.0.1', 0)!
    print(l.port())
    return l

-- Gives each connection a fiber of this thread.
fn serve_fibers(handler Handler) -> !void:
    l := ^listen()!
    s := ^Scope.new()
    s.start(accept_fibers, {l, s, handler})
    s.join()!

-fn accept_fibers(l ^net.Listener, s ^Scope, handler Handler) -> !void:
    while:
        conn := l.accept()!
        -- `Scope.start` cannot move a `NoCopy` value into the fiber, so the connection goes behind a reference.
        shared := ^(move conn)
        s.start(serve_shared, {shared, handler})

-fn serve_shared(conn ^net.Conn, handler Handler) -> void:
    serve(conn, handler)
