-- Finds the open TCP ports of a host, like `nmap -sT`. The domain version of `examples/port_scanner.cy`: a `Port` is a
-- number that was checked, a `State` holds what goes with it (a greeting, an error), and `judge` says what a failed
-- connection means.
-- An open port that greets first, as SSH and SMTP do, shows its first line. The ports are dealt out among a few fibers
-- of a `scope`, each of which tries its share one by one. The host's IPv4 address is scanned, or its IPv6 address with
-- `-6`.
--   cyber examples/network/port_scanner.cy scanme.nmap.org 22,80,443,8000-8100
--   cyber examples/network/port_scanner.cy -workers=64 -timeout=300ms 127.0.0.1 1-1024
--   cyber examples/network/port_scanner.cy
-- Without arguments it scans pretend servers on this computer, so it runs without the network.
-- Scan only hosts that you run or may scan.
use io
use net
use os
use time

-- Domain

-- A TCP port, from 1 to 65535. Private: `Port.of` turns away the other numbers. The table of
-- services and a range between two checked ports are known to be right and do without it.
type Port(-int):
    with Ops[`<`]

fn Port::of(n int) -> ?Port:
    return if (n >= 1 and n <= 65535) Port{n} else none

fn (Port) number() -> int:
    return self.0

type State enum:
    -- The connection was made. The text is the greeting, '' when the server waits for the client.
    case open str
    case closed
    -- No answer before the time limit, or a router said the host cannot be reached.
    case filtered
    -- The scan could not try the port: too many open files, no permission.
    case failed error

type Probe:
    port Port
    state State

-- What a connection that was not made says about the port.
fn judge(err error) -> State:
    return switch err:
        case error.ConnectionRefused, error.ConnectionReset => .closed
        case error.TimedOut, error.Unreachable => .filtered
        else => State.failed(err)

-- Deals `ports` out into at most `hands` shares of nearly the same size.
fn deal(ports []Port, hands int) -> [][]Port:
    shares := [][]Port(min(ports.len(), hands), {})
    for ports |i, port|:
        shares[i % shares.len()] += port
    return shares

type Service:
    port Port
    name str

const Services = [10]Service{
    {port: Port{21}, name: 'ftp'}, {port: Port{22}, name: 'ssh'}, {port: Port{23}, name: 'telnet'},
    {port: Port{25}, name: 'smtp'}, {port: Port{53}, name: 'dns'}, {port: Port{80}, name: 'http'},
    {port: Port{110}, name: 'pop3'}, {port: Port{143}, name: 'imap'}, {port: Port{443}, name: 'https'},
    {port: Port{3306}, name: 'mysql'},
}

fn (Port) service() -> ?str:
    for Services |s|:
        if s.port == self:
            return s.name
    return none

-- Reading

type PortError error:
    case NotAPort
    case BackwardRange

-- A port in digits. `int.parse` takes a sign too, so the first character is checked.
fn Port::parse(text str) -> PortError!Port:
    digits := text.trim()
    if digits.len() == 0 or digits[0] < '0' or digits[0] > '9':
        return .NotAPort
    n := int.parse(digits) !else return .NotAPort
    return Port.of(n) ?else return .NotAPort

-- The ports of `spec`: numbers and ranges joined by commas (`22,80,8000-8100`), in order and each once.
fn parse_ports(spec str) -> PortError![]Port:
    ports := Set[Port]{}
    for spec.split(',') |part|:
        dash := part.index('-') ?else:
            ports.add(Port.parse(part)!)
            continue
        first, last := Port.parse(part[..dash])!, Port.parse(part[dash + 1..])!
        if last < first:
            return .BackwardRange
        for first.0..=last.0 |n|:
            ports.add(Port{n})
    res := ports.to_slice()
    res.sort()
    return res

-- Words

-- Closed and filtered ports are listed when there are this many or fewer.
const ListLimit = 8

-- The line of a port, or none for one that is only counted.
fn (&Probe) text() -> ?str:
    port := '%{self.port.number()}/tcp'.pad_left(9)
    return switch self.state:
        case .open |greeting| => '%{port}  open    %{(self.port.service() ?else '').pad_right(6)}  %{greeting}'.trim_right()
        case .failed |err| => '%{port}  failed  %{err}'
        else => none

-- `3 closed (22, 80, 81)` for a few ports, `900 closed` for many.
fn tally(ports []int, what str) -> str:
    if ports.len() == 0 or ports.len() > ListLimit:
        return '%{ports.len()} %{what}'
    return '%{ports.len()} %{what} (%{ports.join(', ')})'

fn report(host str, address str, probes &[]Probe, took time.Duration) -> str:
    noun := if (probes.len() == 1) 'port' else 'ports'
    lines := []str{'Scanned %{probes.len()} %{noun} of %{host} (%{address}) in %{took.round(time.millis(1))}.'}
    closed, filtered := []int{}, []int{}
    for probes |&p|:
        if p.text() |line|:
            lines += line
        switch p.state:
            case .closed: closed += p.port.number()
            case .filtered: filtered += p.port.number()
            else: pass
    lines += '%{tally(closed, 'closed')}, %{tally(filtered, 'filtered')}.'
    return lines.join('\n')

-- Network

-- How long an open port has to greet, and how much of its first line is shown.
const GreetTime = time.millis(300)
const GreetLimit = 100

fn probe(address str, port Port, timeout time.Duration) -> Probe:
    conn := net.connect(address, port.number(), {timeout: timeout}) !else |err|:
        return Probe{port: port, state: judge(err)}
    return Probe{port: port, state: State.open(greeting(&conn))}

-- The first line that the server sends by itself, or '' when it waits for the client. What the server sends is
-- shown as text even when it is not UTF-8, and its control characters as escapes (`\e`), so that it cannot move
-- the cursor or change the colors of the terminal.
fn greeting(conn &net.Conn) -> str:
    conn.set_timeout(GreetTime) !else return ''
    lines := io.Scanner(conn, GreetLimit)
    line := lines.next_line(GreetLimit) !else return ''
    return str.from_utf8_lossy(line ?else return '').escape().trim()

-- Tries each port of `ports`, one after another, and adds what it finds to `probes`.
fn scan_share(probes ^[]Probe, address str, ports []Port, timeout time.Duration):
    for ports |port|:
        found := probe(address, port, timeout)
        probes.*.append(found)

-- What `workers` fibers find out about `ports`, by port. A fiber waits for the network without holding up the others,
-- and all of them run on this thread, so they can add to one list.
fn scan(address str, ports []Port, workers int, timeout time.Duration) -> ![]Probe:
    probes := ^[]Probe{}
    scope |s|:
        for deal(ports, workers) |share|:
            s.start(scan_share, {probes, address, share, timeout})
    probes.*.sort(|a, b| a.port < b.port)
    return probes.*

-- Program

const MaxWorkers = 256

fn scan_and_report(host str, address str, ports []Port, workers int, timeout time.Duration) -> !void:
    start := time.monotonic()
    probes := scan(address, ports, workers, timeout)!
    print(report(host, address, &probes, time.monotonic() - start))

-- A pretend server that greets the first client with `text`, as an SSH server does.
fn greeter(l net.Listener, text str) -> !void:
    l.set_timeout(time.seconds(10))!
    conn := l.accept()!
    conn.write(text)!

-- Two pretend servers, one of which greets, and a port that nothing listens on.
fn demo() -> !void:
    quiet, ssh := net.listen('127.0.0.1', 0)!, net.listen('127.0.0.1', 0)!
    gone := net.listen('127.0.0.1', 0)!
    ports := []Port{Port.of(quiet.port()).?, Port.of(ssh.port()).?, Port.of(gone.port()).?}
    gone.close()
    greets := spawn greeter(move ssh, 'SSH-2.0-Pretend_1.0\r\n')
    scan_and_report('this computer', '127.0.0.1', ports, 2, time.seconds(1))!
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
    workers := int.parse(args.get('workers') ?else '16') !else 0
    if workers < 1 or workers > MaxWorkers:
        eprint('Expected `-workers` from 1 to %{MaxWorkers}.')
        os.exit(2)
    timeout := time.parse_duration(args.get('timeout') ?else '1s') !else time.seconds(0)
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
    scan_and_report(host, addresses[0], ports, workers, timeout)!
