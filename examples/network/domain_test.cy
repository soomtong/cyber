-- Tests of the domain rules of this directory. No connection is made.
use net
use port_scanner './port_scanner.cy'
use site_checker './site_checker.cy'
use test
use time
use whois './whois.cy'

-- The result `res` must be the error `exp`.
fn eq_err(exp error, res %E!%T):
    _ = res !else |err|:
        var got error = err
        test.eq(exp, got)
        return
    test.fail('expected %{exp}, found a value')

-- A site is up with 2xx, slow past a second, and down with anything else or no answer.
fn replied(status int, took time.Duration) -> site_checker.Check:
    return {url: 'u', took: took, answer: site_checker.Answer.reply({status: status, reason: 'why', redirects: {}})}

test.eq(true, replied(204, time.seconds(1)).health() == .up)
test.eq(true, replied(200, time.millis(1001)).health() == .slow)
test.eq(true, replied(404, time.millis(1)).health() == .down)
silent := site_checker.Check{url: 'u', took: time.millis(1), answer: site_checker.Answer.silence(error.ConnectionRefused)}
test.eq(true, silent.is_down())
test.eq('refused', silent.answer.reason())
test.eq('https://a.b,http://c', site_checker.parse_sites('# list\n a.b \n\nhttp://c').join(','))

-- Ports come in order and each once, and a bad one is refused.
ports := port_scanner.parse_ports('80,22-24,23')!
test.eq(4, ports.len())
test.eq(22, ports[0].number())
test.eq(80, ports[3].number())
eq_err(error.BackwardRange, port_scanner.parse_ports('3-1'))
eq_err(error.NotAPort, port_scanner.parse_ports('65536'))
test.eq(true, port_scanner.judge(error.ConnectionRefused) == .closed)
test.eq(true, port_scanner.judge(error.TimedOut) == .filtered)
shares := port_scanner.deal(ports, 3)
test.eq(3, shares.len())
test.eq(2, shares[0].len())

-- The next server of an answer, and a trail that does not go round in a circle.
test.eq('whois.arin.net:43', whois.referral('% note\nrefer:  whois.arin.net\n').?.text())
test.eq('a.b:4321', whois.referral('ReferralServer: rwhois://a.b:4321/').?.text())
test.eq(true, whois.referral('whois: https://a.b/look up') == none)
trail := whois.Trail{}
for 0..whois.MaxHops |i|:
    test.eq(true, trail.go_on(&net.HostPort{host: 'S%{i}', port: 43}) == .ask)
test.eq(true, trail.go_on(&net.HostPort{host: 's0', port: 43}) == .circle)
test.eq(true, trail.go_on(&net.HostPort{host: 'new', port: 43}) == .too_far)
