use t 'test'
use meta
use net
use time

-- Multicast over the loopback interface, which every platform has. It is number 1 on Windows.
const Lo = switch meta.system():
    case .macos => 'lo0'
    case .linux => 'lo'
    else => '1'

fn bind(host str, port int, reuse bool) -> !net.UdpSocket:
    sock := net.udp_bind(host, port, {reuse_port: reuse})!
    sock.set_timeout(time.seconds(5))!
    return sock

fn check(any str, group str) -> !void:
    buf := []byte(100, 0)
    -- Two sockets share the port, and both get a datagram to the group.
    a := bind(any, 0, true)!
    b := bind(any, a.port(), true)!
    a.join_group(group, Lo)!
    b.join_group(group, Lo)!
    s := bind(any, 0, false)!
    s.set_multicast({iface: Lo, hops: 0})!
    s.send_to('hello', group, a.port())!
    d := a.recv_from(buf.span())!
    t.eq('hello', str(buf[0..d.size]))
    t.eq(true, d.multicast)
    t.eq(false, d.truncated)
    t.eq(5, b.recv_from(buf.span())!.size)

    -- The answer goes to the sender alone. A longer datagram than the buffer is cut.
    a.send_to('answer', d.host, s.port())!
    d = s.recv_from(buf[0..3].span())!
    t.eq(3, d.size)
    t.eq(true, d.truncated)
    t.eq(false, d.multicast)

    -- A socket that left gets no more.
    a.leave_group(group, Lo)!
    s.send_to('bye', group, a.port())!
    t.eq(3, b.recv_from(buf.span())!.size)
    a.set_timeout(time.millis(30))!
    t.eq(error.TimedOut, a.recv_from(buf.span()).unwrap_error())

    -- Without `loopback` this computer gets nothing. Windows asks the socket that receives. The loopback interface of
    -- Linux returns all that is sent, so there is nothing to see there.
    if meta.system() == .linux:
        return
    if meta.system() == .windows:
        b.set_multicast({iface: Lo, loopback: false})!
    else:
        s.set_multicast({iface: Lo, loopback: false})!
    s.send_to('far', group, a.port())!
    b.set_timeout(time.millis(30))!
    t.eq(error.TimedOut, b.recv_from(buf.span()).unwrap_error())

-- Whether the loopback interface carries IPv6 groups. That of the macOS computers of GitHub does not.
fn has_groups6() -> !bool:
    s := bind('::', 0, false)!
    s.set_multicast({iface: Lo, hops: 0})!
    try:
        s.join_group('ff02::7779', Lo)!
        s.send_to('probe', 'ff02::7779', s.port())!
    else |err|:
        t.eq(error.Unreachable, err)
        return false
    return true

check('0.0.0.0', '239.7.7.7')!
z := bind('::', 0, false)!
-- The loopback interface of Linux has no route to an IPv6 group, but it can join one.
if meta.system() == .linux:
    z.join_group('ff02::7778%' + Lo)!
    z.leave_group('ff02::7778', Lo)!
else has_groups6()!:
    check('::', 'ff02::7777')!
    -- A group with a zone names its interface.
    buf := []byte(100, 0)
    z.join_group('ff02::7778%' + Lo)!
    z.send_to('zone', 'ff02::7778%' + Lo, z.port())!
    t.eq(true, z.recv_from(buf.span())!.multicast)

s4 := bind('127.0.0.1', 0, false)!
t.eq(error.InvalidArgument, s4.join_group('ff02::fd', Lo).unwrap_error())
t.eq(error.InvalidArgument, s4.join_group('192.0.2.1', Lo).unwrap_error())
t.eq(error.InvalidArgument, s4.join_group('all-nodes.example', Lo).unwrap_error())
t.eq(error.InvalidArgument, z.join_group('224.0.1.187', Lo).unwrap_error())
t.eq(error.InvalidArgument, s4.set_multicast({hops: 256}).unwrap_error())
-- Without an interface the system picks one. A computer without a network has none to pick.
fn join_any(sock &net.UdpSocket) -> !void:
    sock.join_group('224.0.0.1') !else |err|:
        t.eq(error.Unreachable, err)
        return
    t.eq(error.AddressInUse, sock.join_group('224.0.0.1').unwrap_error())
    sock.leave_group('224.0.0.1')!
    t.eq(error.Unreachable, sock.leave_group('224.0.0.1').unwrap_error())
any4 := bind('0.0.0.0', 0, false)!
join_any(&any4)!
t.eq(error.NotFound, any4.join_group('224.0.0.1', '99999').unwrap_error())
t.eq(error.NotFound, any4.set_multicast({iface: '99999'}).unwrap_error())
if meta.system() != .windows:
    t.eq(error.NotFound, z.join_group('ff02::1%no-such-if0').unwrap_error())
t.eq(error.InvalidArgument, z.join_group('ff02::1%' + Lo, Lo).unwrap_error())
t.eq(error.InvalidArgument, z.join_group('ff02::1%').unwrap_error())
missing := if (meta.system() == .windows) error.InvalidArgument else error.NotFound
t.eq(missing, s4.join_group('224.0.1.187', 'no-such-if0').unwrap_error())
-- Without `reuse_port` a port has one socket.
t.eq(error.AddressInUse, net.udp_bind('127.0.0.1', s4.port()).unwrap_error())
s4.close()
t.eq(error.InvalidArgument, s4.join_group('224.0.1.187').unwrap_error())
t.eq(error.InvalidArgument, s4.set_multicast({}).unwrap_error())

for {'224.0.0.1', '239.255.255.255', 'ff02::fd', '::ffff:224.0.1.187'} |ip|:
    t.eq(true, net.parse_ip(ip)!.is_multicast())
for {'223.255.255.255', '240.0.0.1', '255.255.255.255', 'fe80::1', '::1', '::e000:1'} |ip|:
    t.eq(false, net.parse_ip(ip)!.is_multicast())

--cytest: pass
