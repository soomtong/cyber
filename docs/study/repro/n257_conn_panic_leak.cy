-- N-257 (fixed 2026-12-29): the socket of a `net.Conn` stayed open when the thread that held it panicked. The client got
-- `error.TimedOut`. Now it reads the end of the stream (0).
use net
use time
fn conn(c net.Conn) -> int:
    panic('boom')
    return 1
l := net.listen('127.0.0.1', 0)!
a := net.connect('127.0.0.1', l.port())!
s := l.accept()!
_ = spawn conn(move s)
a.set_timeout(time.seconds(1))!
buf := []byte(10, 0)
try:
    print('client read: %{a.read(buf.span())!}')
else |err|:
    print('client read: %{err}')
