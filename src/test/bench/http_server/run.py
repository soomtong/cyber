#!/usr/bin/env python3
"""Compares the concurrency models of an HTTP server. README.md tells what the numbers mean.

  python3 src/test/bench/http_server/run.py [-runs=5] [-only=fiber,thread] [-cyber=path] [-tsv=path]

Run it from the repository root on a quiet machine, with a ReleaseSafe build and `ab` (ApacheBench) in the path.
"""
import os
import re
import resource
import select
import socket
import statistics
import subprocess
import sys
import tempfile
import time

HERE = os.path.dirname(os.path.abspath(__file__))
MODELS = ['fiber', 'fiber_spawn', 'thread', 'serve', 'serve_parallel']
# Name, path, requests, connections. The counts keep each sample between about 0.2 and 3 seconds.
LOADS = [
    ('fast', '/', 20000, 32),
    ('cpu', '/cpu', 2000, 32),
    ('wait', '/wait', 2000, 64),
]
IDLE = 400
IDLE_LIMIT = 1.0
# Above this share of one core, `ab` itself may be what limits the rate.
AB_BUSY = 0.85
# `/cpu` takes about 1.5 ms in a ReleaseSafe build and 9 ms in a Debug build (Apple M4).
DEBUG_LIMIT = 0.005


def die(msg):
    sys.exit('run.py: ' + msg)


class Server:
    """One server process on a port of its own. `stop` returns the CPU seconds that it used. Leaving the `with` block
    ends the process on every way out."""

    def __init__(self, cyber, model):
        self.proc = subprocess.Popen([cyber, os.path.join(HERE, model + '.cy')], stdout=subprocess.PIPE)
        ready, _, _ = select.select([self.proc.stdout], [], [], 10)
        line = self.proc.stdout.readline() if ready else b''
        if not line.strip().isdigit():
            self.proc.kill()
            die('%s did not start: %r' % (model, line))
        self.port = int(line)

    def __enter__(self):
        return self

    def __exit__(self, *_):
        if self.proc.returncode is None:
            self.proc.kill()
            self.proc.wait()

    def stop(self):
        if self.proc.poll() is not None:
            die('a server ended by itself with status %d' % self.proc.returncode)
        self.proc.kill()
        _, status, usage = os.wait4(self.proc.pid, 0)
        self.proc.returncode = status
        self.proc.stdout.close()
        return usage.ru_utime + usage.ru_stime


def ab(port, path, requests, conns):
    """Runs `ab` and returns the requests per second, the p50 and p99 in ms, and the share of a core it used."""
    with tempfile.NamedTemporaryFile(suffix='.csv') as csv:
        before = resource.getrusage(resource.RUSAGE_CHILDREN)
        out = subprocess.run(['ab', '-q', '-l', '-k', '-s', '10', '-n', str(requests), '-c', str(conns), '-e', csv.name,
                              'http://127.0.0.1:%d%s' % (port, path)], capture_output=True, text=True, timeout=30)
        after = resource.getrusage(resource.RUSAGE_CHILDREN)
        percentiles = dict(line.strip().split(',') for line in open(csv.name).readlines()[1:])
    if out.returncode != 0:
        die('ab failed: ' + out.stderr)

    def field(pattern):
        found = re.search(pattern, out.stdout)
        return float(found.group(1)) if found else 0.0

    if field(r'Complete requests:\s+(\d+)') != requests or field(r'Failed requests:\s+(\d+)') or \
            field(r'Non-2xx responses:\s+(\d+)') or field(r'Keep-Alive requests:\s+(\d+)') != requests:
        die('not every request got its answer:\n' + out.stdout)
    cpu = after.ru_utime + after.ru_stime - before.ru_utime - before.ru_stime
    return {'rate': field(r'Requests per second:\s+([\d.]+)'), 'p50': float(percentiles['50']),
            'p99': float(percentiles['99']), 'ab': cpu / field(r'Time taken for tests:\s+([\d.]+)')}


def get(port, path, timeout):
    """Sends one request on a new connection and returns its body."""
    with socket.create_connection(('127.0.0.1', port), timeout) as s:
        s.settimeout(timeout)
        s.sendall(b'GET %s HTTP/1.1\r\nHost: bench\r\nConnection: close\r\n\r\n' % path.encode())
        data = b''
        while chunk := s.recv(4096):
            data += chunk
    return data.partition(b'\r\n\r\n')[2]


def timed_get(port, path='/'):
    """The time of one request in ms, or infinity past `IDLE_LIMIT`."""
    start = time.perf_counter()
    try:
        get(port, path, IDLE_LIMIT)
    except TimeoutError:
        return float('inf')
    return (time.perf_counter() - start) * 1000


def idle_ms(port):
    """The median time of a request alone, and then beside `IDLE` open connections."""
    get(port, '/', 5)  # The first request of a process is slower.
    alone = statistics.median(timed_get(port) for _ in range(5))
    conns = []
    try:
        for i in range(IDLE):
            conns.append(socket.create_connection(('127.0.0.1', port), 5))
            if i % 50 == 49:
                time.sleep(0.01)  # The backlog of `net.listen` is 128.
        time.sleep(0.2)
        beside = timed_get(port)
        if beside != float('inf'):
            beside = statistics.median([beside] + [timed_get(port) for _ in range(4)])
        return {'alone': alone, 'beside': beside}
    finally:
        for c in conns:
            c.close()


def main():
    opts = {'runs': '5', 'only': ','.join(MODELS), 'cyber': 'zig-out/bin/cyber', 'tsv': ''}
    for arg in sys.argv[1:]:
        key, eq, value = arg.lstrip('-').partition('=')
        if not eq or key not in opts:
            die('unknown argument %r\n%s' % (arg, __doc__))
        opts[key] = value
    runs, models = int(opts['runs']), opts['only'].split(',')
    if runs < 1 or not set(models) <= set(MODELS):
        die('expected -runs of 1 or more and -only of ' + ','.join(MODELS))
    soft, hard = resource.getrlimit(resource.RLIMIT_NOFILE)
    want = 4096 if hard == resource.RLIM_INFINITY else min(4096, hard)
    if soft != resource.RLIM_INFINITY and soft < want:
        resource.setrlimit(resource.RLIMIT_NOFILE, (want, hard))

    load = os.getloadavg()[0]
    # The models must give the same answers.
    answers = {}
    for m in models:
        with Server(opts['cyber'], m) as server:
            if min(timed_get(server.port, '/cpu') for _ in range(5)) > DEBUG_LIMIT * 1000:
                die('%s looks like a Debug build, which `task verify` leaves behind. Run `task build:release`.' %
                    opts['cyber'])
            answers[m] = [get(server.port, path, 5) for _, path, _, _ in LOADS]
    if any(a != answers[models[0]] or b'' in a for a in answers.values()):
        die('the models answer differently: %r' % answers)

    # A fresh process for each sample, one at a time. Each round starts with another model, so that a machine that
    # slows down or warms up does not always hit the same one.
    samples = {}
    for r in range(runs):
        print('round %d of %d' % (r + 1, runs), file=sys.stderr)
        for m in models[r % len(models):] + models[:r % len(models)]:
            # The CPU of a server that starts and answers nothing.
            with Server(opts['cyber'], m) as server:
                startup = server.stop()
            for name, path, requests, conns in LOADS:
                with Server(opts['cyber'], m) as server:
                    res = ab(server.port, path, requests, conns)
                    res['cpu'] = max(server.stop() - startup, 0) / requests * 1e6
                samples.setdefault((name, m), []).append(res)
            with Server(opts['cyber'], m) as server:
                samples.setdefault(('idle', m), []).append(idle_ms(server.port))

    print('Load average %.1f at the start, %d CPUs, %d runs. Median (fastest to slowest run).\n' %
          (load, os.cpu_count(), runs))
    print('| Load | Model | Requests/s | p50 ms | p99 ms | Server CPU us/request |')
    print('| --- | --- | --- | --- | --- | --- |')
    for name, _, _, _ in LOADS:
        for m in models:
            rows = samples[name, m]
            mid = {k: statistics.median(r[k] for r in rows) for k in rows[0]}
            rates = [r['rate'] for r in rows]
            cpus = [r['cpu'] for r in rows]
            print('| %s | `%s` | %s%s (%s to %s) | %.2f | %.2f | %.1f (%.1f to %.1f) |' % (
                name, m, format(round(mid['rate']), ','), '*' if mid['ab'] > AB_BUSY else '',
                format(round(max(rates)), ','), format(round(min(rates)), ','), mid['p50'], mid['p99'], mid['cpu'],
                min(cpus), max(cpus)))
    print('\n`*`: `ab` used over %d%% of a core, so the rate may be its limit. Compare the CPU.\n' % (AB_BUSY * 100))
    print('| Model | A request alone, ms | Beside %d idle connections, ms |\n| --- | --- | --- |' % IDLE)
    for m in models:
        rows = samples['idle', m]
        beside = [r['beside'] for r in rows]
        late = beside.count(float('inf'))
        mid = statistics.median(beside)
        shown = 'none within %d' % (IDLE_LIMIT * 1000) if mid == float('inf') else '%.2f' % mid
        print('| `%s` | %.2f | %s%s |' % (m, statistics.median(r['alone'] for r in rows), shown,
                                          ' (%d of %d runs)' % (late, runs) if late else ''))
    if opts['tsv']:
        with open(opts['tsv'], 'w') as f:
            f.write('load\tmodel\trun\tmetric\tvalue\n')
            for (name, m), rows in samples.items():
                for i, row in enumerate(rows):
                    f.writelines('%s\t%s\t%d\t%s\t%g\n' % (name, m, i + 1, k, v) for k, v in row.items())


main()
