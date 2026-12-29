-- An upload that runs out of message IDs because the server wants smaller blocks starts over from a new port.
-- expected: `204 20000` at the end. Before (2026-12-29): `408 3184`. Takes about 5 seconds in a ReleaseSafe build.
use coap
use net
use time
-- Takes blocks of 16 bytes. Uses up most IDs of the client first, then uploads.
fn server(sock net.UdpSocket, out ^Array[str]) -> !void:
    buf := [2048]byte(0)[..].to_slice()
    var got int = 0
    port := 0
    while:
        d := sock.recv_from(buf[..])!
        m := coap.decode(buf[..d.size].clone())!
        b := m.option(coap.Block1) ?else:
            sock.send_to((coap.Message{kind: .acknowledgement, code: 205, id: m.id, token: m.token}).encode()!, d.host, d.port)!
            continue
        block := coap.uint_value(b).?
        size := 16 << (block && 7)
        if block >> 4 == 0:
            out.*.append('start port_changed=%{port != d.port} size=%{size}')
            port = d.port
            got = 0
        code := 408
        if d.port == port and (block >> 4) * size == got:
            got += if (block >> 4 == 0) 16 else m.payload.len()
            if block >> 4 == 0 and size > 16: got = 1024
            code = if (block && 8 != 0) 231 else 204
        sock.send_to((coap.Message{kind: .acknowledgement, code: code, id: m.id, token: m.token,
            options: {coap.uint_option(coap.Block1, (block && ~7) || 0)}, payload: '%{got}'.to_bytes()}).encode()!, d.host, d.port)!
        if code != 231:
            return
fn client(port int, out ^Array[str]) -> !void:
    cl := coap.connect('coap://127.0.0.1:%{port}')!
    for 0..65400:
        _ = cl.get('/x')!
    res := cl.request('PUT', '/u', {payload: []byte(20000, 1)})!
    out.*.append('%{res.status} %{res.text()!}')
sock := net.udp_bind('127.0.0.1', 0)!
port := sock.port()
out := ^Array[str]{}
scope |g|:
    g.start(server, {move sock, out})
    g.start(client, {port, out})
print(out.*.join('\n'))
