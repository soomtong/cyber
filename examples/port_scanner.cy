-- Finds the open TCP ports of a host, like `nmap -sT`: it tries to connect to each port and sorts the ports into
-- open (the connection was made), closed (refused) and filtered (no answer before the time limit, or a router
-- said the host cannot be reached). An open port that greets first, as SSH and SMTP do, shows its first line.
-- The ports are shared out among a few threads (`spawn`), each of which tries its share one by one, and the
-- results come back as lists of records. A thread that waits on the network leaves the CPU to the others, so
-- there can be more threads than CPUs. The host's IPv4 address is scanned, or its IPv6 address with `-6`.
--   cyber examples/port_scanner.cy scanme.nmap.org 22,80,443,8000-8100
--   cyber examples/port_scanner.cy -workers=64 -timeout=300ms 127.0.0.1 1-1024
--   cyber examples/port_scanner.cy
-- Without arguments it scans pretend servers on this computer, so it runs without the network.
-- Scan only hosts that you run or may scan.
use io
use net
use os
use time

const DefaultWorkers = '16'
const MaxWorkers = 256
const DefaultTimeout = '1s'
-- How long an open port has to greet, and how much of its first line is shown.
const GreetTime = time.millis(300)
const GreetLimit = 100
-- Closed and filtered ports are listed when there are this many or fewer.
const ListLimit = 8

type State enum:
    case open
    case closed
    case filtered
    -- The scan could not try the port: too many open files, no permission.
    case failed

type Probe:
    port  int
    state State
    -- The greeting of an open port, the error of a failed one.
    note  str

type Service:
    port int
    name str

const Services = [10]Service{
    {port: 21, name: 'ftp'}, {port: 22, name: 'ssh'}, {port: 23, name: 'telnet'}, {port: 25, name: 'smtp'},
    {port: 53, name: 'dns'}, {port: 80, name: 'http'}, {port: 110, name: 'pop3'}, {port: 143, name: 'imap'},
    {port: 443, name: 'https'}, {port: 3306, name: 'mysql'},
}

-- The ports of `spec`: numbers and ranges joined by commas (`22,80,8000-8100`), in order and each once.
fn parse_ports(spec str) -> ![]int:
    ports := Set[int]{}
    for spec.split(',') |part|:
        if part.index('-') |dash|:
            first, last := port_number(part[0..dash])!, port_number(part[dash + 1..])!
            if first > last:
                return error.InvalidArgument
            for first..last + 1 |p|:
                ports.add(p)
        else:
            ports.add(port_number(part)!)
    res := ports.to_slice()
    res.sort()
    return res

fn port_number(text str) -> !int:
    digits := text.trim()
    -- `int.parse` takes a sign too.
    if digits.len() == 0 or digits[0] < '0' or digits[0] > '9':
        return error.InvalidArgument
    n := int.parse(digits)!
    if n < 1 or n > 65535:
        return error.InvalidArgument
    return n

-- Tries each port of `ports` on `address`, one after another.
fn scan(address str, ports []int, timeout time.Duration) -> []Probe:
    var res []Probe = {}
    for ports |port|:
        res += probe(address, port, timeout)
    return res

fn probe(address str, port int, timeout time.Duration) -> Probe:
    conn := net.connect(address, port, {timeout: timeout}) !else |err|:
        state := switch err:
            case error.ConnectionRefused, error.ConnectionReset => State.closed
            case error.TimedOut, error.Unreachable => State.filtered
            else => State.failed
        return Probe{port: port, state: state, note: if (state == .failed) str(err) else ''}
    return Probe{port: port, state: .open, note: greeting(&conn)}

-- The first line that the server sends by itself, or '' when it waits for the client. What the server sends is
-- shown as text even when it is not UTF-8, and its control characters as escapes (`\e`), so that it cannot move
-- the cursor or change the colors of the terminal.
fn greeting(conn &net.Conn) -> str:
    conn.set_timeout(GreetTime) !else return ''
    lines := io.Scanner(conn, GreetLimit)
    line := lines.next_line(GreetLimit) !else return ''
    return str.from_utf8_lossy(line ?else return '').escape().trim()

fn service(port int) -> str:
    for Services |s|:
        if s.port == port:
            return s.name
    return ''

-- Shares `ports` out among `workers` threads and returns what they found, by port.
fn scan_all(address str, ports []int, workers int, timeout time.Duration) -> []Probe:
    n := if (ports.len() < workers) ports.len() else workers
    shares := [][]int(n, {})
    for 0..ports.len() |i|:
        shares[i % n] += ports[i]
    var tasks []Future[[]Probe] = {}
    for shares |share|:
        tasks += spawn scan(address, share, timeout)
    var res []Probe = {}
    for tasks |task|:
        res += task.await()
    res.sort_by_key(|p| p.port)
    return res

fn report(host str, address str, probes &[]Probe, took time.Duration):
    noun := if (probes.len() == 1) 'port' else 'ports'
    print('Scanned %{probes.len()} %{noun} of %{host} (%{address}) in %{took.round(time.millis(1))}.')
    var closed []int = {}
    var filtered []int = {}
    for probes |&p|:
        port := '%{p.port}/tcp'.pad_left(9)
        switch p.state:
            case .open:
                print('%{port}  open    %{service(p.port).pad_right(6)}  %{p.note}'.trim_right())
            case .failed:
                print('%{port}  failed  %{p.note}')
            case .closed:
                closed += p.port
            case .filtered:
                filtered += p.port
    print('%{closed.len()} closed%{listed(closed)}, %{filtered.len()} filtered%{listed(filtered)}.')

-- ` (22, 80)` for a few ports, nothing for many.
fn listed(ports []int) -> str:
    if ports.len() == 0 or ports.len() > ListLimit:
        return ''
    return ' (%{ports.join(', ')})'

-- A pretend server that greets the first client with `text`, as an SSH server does.
fn greeter(l net.Listener, text str) -> !void:
    l.set_timeout(time.seconds(10))!
    conn := l.accept()!
    conn.write(text)!

-- Two pretend servers, one of which greets, and a port that nothing listens on.
fn demo() -> !void:
    quiet, ssh := net.listen('127.0.0.1', 0)!, net.listen('127.0.0.1', 0)!
    gone := net.listen('127.0.0.1', 0)!
    ports := []int{quiet.port(), ssh.port(), gone.port()}
    gone.close()
    greets := spawn greeter(move ssh, 'SSH-2.0-Pretend_1.0\r\n')
    start := time.monotonic()
    probes := scan_all('127.0.0.1', ports, 2, time.seconds(1))
    report('this computer', '127.0.0.1', &probes, time.monotonic() - start)
    greets.await()!

fn main() -> !void:
    args := os.parse_args({'workers', 'timeout', '6'})
    rest := args.rest[1..]
    if rest.len() == 0:
        demo()!
        return
    if rest.len() != 2:
        eprint('Usage: cyber port_scanner.cy [-workers=16] [-timeout=1s] [-6] <host> <ports, like 22,80,8000-8100>')
        os.exit(2)
    host := rest[0]
    ports := parse_ports(rest[1]) !else:
        eprint('Expected ports like `22,80,8000-8100`, from 1 to 65535: `%{rest[1]}`')
        os.exit(2)
    workers := int.parse(args.get('workers') ?else DefaultWorkers) !else 0
    if workers < 1 or workers > MaxWorkers:
        eprint('Expected `-workers` from 1 to %{MaxWorkers}.')
        os.exit(2)
    timeout := time.parse_duration(args.get('timeout') ?else DefaultTimeout) !else time.seconds(0)
    if timeout <= time.seconds(0):
        eprint('Expected a `-timeout` like `500ms`.')
        os.exit(2)
    -- An IPv6 address is scanned as itself; a name gives its IPv4 address unless `-6` asks for IPv6.
    ipv6 := args.get('6') != none or host.contains(':')
    family := if (ipv6) net.Family.ipv6 else net.Family.ipv4
    -- One address for all the ports, so the name is looked up once.
    addresses := net.resolve(host, {family: family}) !else |err|:
        eprint('Could not find an %{if (ipv6) 'IPv6' else 'IPv4'} address of `%{host}`: %{err}')
        os.exit(1)
    start := time.monotonic()
    probes := scan_all(addresses[0], ports, workers, timeout)
    report(host, addresses[0], &probes, time.monotonic() - start)
