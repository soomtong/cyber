-- Each connection has a thread of the pool, and its handlers run on that thread. See README.md.
use common './common.cy'
use net

fn serve_conn(conn net.Conn):
    common.serve(&conn, common.handle)

fn main_loop() -> !void:
    l := common.listen()!
    while:
        conn := l.accept()!
        _ = spawn serve_conn(move conn)

main_loop()!
