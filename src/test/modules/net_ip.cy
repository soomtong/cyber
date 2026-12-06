use t 'test'
use net

-- Text in, text out, as Python's `ipaddress` writes it.
fn ip(text str) -> str:
    return net.parse_ip(text).unwrap().text()

t.eq('192.0.2.1', ip('192.0.2.1'))
t.eq('0.0.0.0', ip('0.0.0.0'))
t.eq('2001:db8::1', ip('2001:DB8:0:0:0:0:0:1'))
t.eq('::', ip('::'))
t.eq('::1', ip('::1'))
t.eq('1::', ip('1::'))
t.eq('1:0:0:1::1', ip('1:0:0:1:0:0:0:1'))
t.eq('2001:db8::1:0:0:1', ip('2001:db8:0:0:1:0:0:1'))
t.eq('1:2:3:4:5:6:7:0', ip('1:2:3:4:5:6:7::'))
t.eq('::ffff:1.2.3.4', ip('::ffff:1.2.3.4'))
t.eq('::102:304', ip('::1.2.3.4'))
t.eq('1:2:3:4:5:6:102:304', ip('1:2:3:4:5:6:1.2.3.4'))
t.eq('fe80::abcd', ip('FE80::ABCD'))
t.eq('192.0.2.1', str(net.parse_ip('192.0.2.1')!))

for {'', ':', ':::', '1:', ':1::', '1::2:', '1:::2', '1::2::3', '1:2:3:4:5:6:7:8:9', '1:2:3:4:5:6:7::8',
        '1:2:3:4:5:6:7:1.2.3.4', '1::1.2.3.4:5', '12345::', 'g::1', '[::1]', 'fe80::1%eth0', '256.1.1.1', '1.2.3',
        '1.2.3.4.5', '1..2.3', '01.2.3.4', '0.0.0.00', '1.2.3.4:', ' 1.2.3.4', '-1.2.3.4'} |bad|:
    t.eq(error.InvalidArgument, net.parse_ip(bad).unwrap_error())

-- IPv4 before IPv6, then by value; `==` compares the version too.
a := net.parse_ip('10.0.0.1')!
b := net.parse_ip('10.0.0.2')!
v6 := net.parse_ip('::a00:1')!
t.eq(true, a < b and b > a and a <= a and a >= a)
t.eq(true, b < v6)
t.eq(false, a == v6)
t.eq(true, a == net.parse_ip('10.0.0.1')!)
t.eq(true, a.is_ipv4() and !v6.is_ipv4())
t.eq(net.Family.ipv6, v6.family())
t.eq(true, net.parse_ip('::ffff:ffff:ffff:ffff')! < net.parse_ip('0:0:0:1::')!)
t.eq(true, net.parse_ip('8000::')! > net.parse_ip('7fff::')!)
var list []net.IpAddr = {v6, b, a}
list.sort()
t.eq('10.0.0.1 10.0.0.2 ::a00:1', '%{list[0]} %{list[1]} %{list[2]}')

-- `add` steps on and back, and gives `none` past the ends.
t.eq('10.0.1.0', str(net.parse_ip('10.0.0.255')!.add(1).?))
t.eq('9.255.255.255', str(a.add(-2).?))
t.eq(true, net.parse_ip('255.255.255.255')!.add(1) == none)
t.eq(true, net.parse_ip('0.0.0.0')!.add(-1) == none)
t.eq(true, a.add(0x100000000) == none)
t.eq(true, a.add(9223372036854775807) == none)
t.eq(true, a.add(-9223372036854775807 - 1) == none)
t.eq('0:0:0:1::', str(net.parse_ip('::ffff:ffff:ffff:ffff')!.add(1).?))
t.eq('0:ffff:ffff:ffff:ffff:ffff:ffff:ffff', str(net.parse_ip('1::')!.add(-1).?))
t.eq(true, net.parse_ip('ffff:ffff:ffff:ffff:ffff:ffff:ffff:ffff')!.add(1) == none)
t.eq(true, net.parse_ip('::')!.add(-1) == none)
t.eq('::', str(net.parse_ip('::8000:0:0:0')!.add(-9223372036854775807 - 1).?))

-- Networks.
p := net.parse_prefix('2001:db8:1234::5/32')!
t.eq('2001:db8::/32', str(p))
t.eq(32, p.bits())
t.eq('2001:db8::', str(p.first()))
t.eq('2001:db8:ffff:ffff:ffff:ffff:ffff:ffff', str(p.last()))
t.eq(true, p.contains(net.parse_ip('2001:db8:ffff::1')!))
t.eq(false, p.contains(net.parse_ip('2001:db9::')!))
t.eq(false, p.contains(a))
q := net.parse_prefix('10.1.2.3/8')!
t.eq('10.0.0.0/8 10.255.255.255', '%{q} %{q.last()}')
t.eq(true, q.contains(a))
t.eq(false, q.contains(net.parse_ip('::a00:1')!))
t.eq('192.0.2.0/24', str(net.parse_ip('192.0.2.77')!.prefix(24)!))
t.eq('0.0.0.0 255.255.255.255', '%{net.parse_prefix('1.2.3.4/0')!.first()} %{net.parse_prefix('1.2.3.4/0')!.last()}')
t.eq('1.2.3.4 1.2.3.4', '%{net.parse_prefix('1.2.3.4/32')!.first()} %{net.parse_prefix('1.2.3.4/32')!.last()}')
t.eq('2001:db8:0:0:8000::/65', str(net.parse_prefix('2001:db8::ffff:1:2:3/65')!))
t.eq('2001:db8::ffff:ffff:ffff:ffff', str(net.parse_prefix('2001:db8::/64')!.last()))
t.eq('::/0', str(net.parse_prefix('::/0')!))
t.eq('ffff:ffff:ffff:ffff:ffff:ffff:ffff:ffff', str(net.parse_prefix('::/0')!.last()))
for {'10.0.0.0', '10.0.0.0/33', '10.0.0.0/', '10.0.0.0/-1', '10.0.0.0/08', '::/129', 'x/8', '10.0.0.0/8/8'} |bad|:
    t.eq(error.InvalidArgument, net.parse_prefix(bad).unwrap_error())
t.eq(error.InvalidArgument, a.prefix(33).unwrap_error())

--cytest: pass
