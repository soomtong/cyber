-- Puts a cache and a rate limit in front of a slow JSON API, as a small gateway behind nginx does. A `GET` of
-- `/api/<path>` is answered from Redis when the same path was fetched in the last `-ttl` seconds (`X-Cache: hit`), and
-- is fetched from the upstream and kept otherwise (`X-Cache: miss`). Each client may make `-limit` requests in 60
-- seconds from its first one, and then gets 429 with `Retry-After`. The cache and the counts live in Redis, so several
-- processes of the gateway share them. While Redis is down, the gateway goes on without the cache and the limit, and
-- while it does not answer, each request waits up to 300 ms for each of its three steps.
-- The handlers run on fibers of one thread and take a Redis connection from a `redis.Pool` for each step: none is
-- held while the upstream answers.
--   cyber examples/api_cache.cy -upstream=https://api.example.com
--   cyber examples/api_cache.cy -upstream=https://api.example.com -redis=redis://127.0.0.1:6379/1 -ttl=60 -limit=100
--   curl -i http://127.0.0.1:8080/api/users/1
--   cyber examples/api_cache.cy
-- Without `-upstream` it runs against a pretend upstream on this computer and shows what a client gets. Both need a
-- Redis server, such as one that `redis-server` starts.
use http
use http_server
use net
use os
use redis
use time

type Config:
    upstream str
    -- How long an answer of the upstream is kept.
    ttl time.Duration
    -- The requests that a client may make in a minute.
    limit int
    -- Before each key, so that the gateway can share a Redis server.
    prefix str

type Problem:
    error str

fn problem(text str, status int) -> http_server.Response:
    return http_server.json(Problem{error: text}, status)

fn handler(pool redis.Pool, cfg Config) -> http_server.Handler:
    return fn(req &http_server.Request) -> !http_server.Response:
        if req.method != 'GET':
            return problem('Only GET is allowed.', 405)
        path := req.path.strip_prefix('/api') ?else return problem('Not found.', 404)
        -- `/api@host/...` would put a user and a host into the URL of the upstream.
        if !path.starts_with('/'):
            return problem('Not found.', 404)
        if wait_of(pool, &cfg, client_of(req)) |wait|:
            res := problem('Too many requests.', 429)
            res.headers['Retry-After'] = '%{wait}'
            return res
        target := if (req.query != '') '%{path}?%{req.query}' else path
        key := cfg.prefix + 'cache:' + target
        if cached(pool, key) |body|:
            return answer(body, 'hit')
        got := http.get(cfg.upstream + target, {timeout: time.seconds(10)}) !else |err|:
            eprint('upstream: %{err}')
            return problem('The upstream did not answer.', 502)
        kind := got.header('Content-Type') ?else ''
        if got.status != 200 or !kind.starts_with('application/json'):
            -- Not kept: a missing item may come, an error may pass, and the cache keeps only JSON.
            res := http_server.Response{status: got.status, body: got.body}
            if kind != '':
                res.headers['Content-Type'] = kind
            return res
        keep(pool, key, got.body, cfg.ttl)
        return answer(got.body, 'miss')

fn answer(body []byte, cache str) -> http_server.Response:
    return http_server.Response{headers: {'Content-Type': 'application/json', 'X-Cache': cache}, body: body}

-- The address of the client. nginx on this computer tells it in `X-Real-IP`. From anywhere else that header could be
-- made up.
fn client_of(req &http_server.Request) -> str:
    if req.remote.host == '127.0.0.1' or req.remote.host == '::1':
        if req.header('X-Real-IP') |ip|:
            return ip
    return req.remote.host

-- Redis

-- The seconds that the client must wait, or `none` when it may go on. The first request of a client starts a count that
-- lasts 60 seconds. The three commands run as one, so two processes cannot count the same request twice.
fn wait_of(pool redis.Pool, cfg &Config, client str) -> ?int:
    return count(pool, cfg, client) !else |err|:
        eprint('redis: %{err}, so no limit')
        return none

fn count(pool redis.Pool, cfg &Config, client str) -> !?int:
    r := pool.get()!
    key := cfg.prefix + 'rate:' + client
    replies := r.transaction({{'SET', key, '0', 'EX', '60', 'NX'}, {'INCR', key}, {'TTL', key}})!
    if replies.len() != 3:
        return error.BadReply
    -- An error in place of a number, as for a key that something else set to text.
    n := replies[1].as_int() ?else return error.BadReply
    left := replies[2].as_int() ?else return error.BadReply
    if left < 0:
        -- The key lost its time, and would block the client for ever.
        _ = r.expire(key, time.seconds(60))!
    if n <= cfg.limit:
        return none
    return max(1, left)

fn cached(pool redis.Pool, key str) -> ?[]byte:
    return lookup(pool, key) !else |err|:
        eprint('redis: %{err}, so no cache')
        return none

fn lookup(pool redis.Pool, key str) -> !?[]byte:
    r := pool.get()!
    return r.get_bytes(key)

fn keep(pool redis.Pool, key str, body []byte, ttl time.Duration):
    store(pool, key, body, ttl) !else |err|:
        eprint('redis: %{err}, so not kept')

fn store(pool redis.Pool, key str, body []byte, ttl time.Duration) -> !void:
    r := pool.get()!
    _ = r.set(key, body, {ttl: ttl})!

-- Demo

-- A slow upstream that counts the requests it answers.
fn upstream(calls ^int) -> http_server.Handler:
    return fn(req &http_server.Request) -> !http_server.Response:
        calls.* += 1
        time.sleep(time.millis(100))
        switch req.path:
            case '/users/1': return http_server.json(User{id: 1, name: 'Ada'})
            case '/users/2': return http_server.json(User{id: 2, name: 'Grace'})
            else: return problem('No such user.', 404)

type User:
    id int
    name str

fn visit(gateway str, calls ^int, stop FutureResolver[void]) -> !void:
    for {'/api/users/1', '/api/users/1', '/api/users/9', '/api/users/2', '/api/users/2'} |path|:
        show(gateway + path)!
    print('The upstream answered %{calls.*} of 5 requests.')
    show(gateway + '/api/users/1')!
    stop.complete()

fn show(uri str) -> !void:
    res := http.get(uri)!
    wait := ''
    if res.header('Retry-After') |s|:
        wait = ', retry after %{s} s'
    print('%{res.status} %{res.header('X-Cache') ?else '-'}: %{res.text()!}%{wait}')

fn demo(redis_url str) -> !void:
    gateway, pretend := net.listen('127.0.0.1', 0)!, net.listen('127.0.0.1', 0)!
    base := 'http://127.0.0.1:%{gateway.port()}'
    cfg := Config{upstream: 'http://127.0.0.1:%{pretend.port()}', ttl: time.seconds(30), limit: 5,
        prefix: 'api_cache_demo:%{gateway.port()}:'}
    pool := open(redis_url)
    calls := ^int(0)
    stop := FutureResolver.new(void)
    scope |s|:
        s.start(visit, {base, calls, stop})
        s.start(http_server.serve, {move pretend, upstream(calls), {stop: stop.future()}})
        s.start(http_server.serve, {move gateway, handler(pool, cfg), {stop: stop.future()}})
    r := pool.get()!
    _ = r.del(r.keys(cfg.prefix + '*')!)!

-- Program

fn open(redis_url str) -> redis.Pool:
    -- A short timeout: a request waits this long for each step while Redis does not answer.
    return redis.pool(redis_url, {size: 20, client: {timeout: time.millis(300)}}) !else |err|:
        eprint('Could not reach Redis at `%{redis_url}`: %{err}')
        eprint('Start one with `redis-server`, or give its URL with `-redis=redis://host:port`.')
        os.exit(1)

fn number(args &os.ArgsResult, name str, default int) -> int:
    text := args.get(name) ?else return default
    n := int.parse(text) !else 0
    if n <= 0:
        eprint('Expected a positive number of `-%{name}`, found `%{text}`.')
        os.exit(2)
    return n

fn main() -> !void:
    args := os.parse_args({'upstream', 'redis', 'listen', 'ttl', 'limit'})
    redis_url := args.get('redis') ?else 'redis://127.0.0.1:6379'
    upstream_url := args.get('upstream') ?else:
        demo(redis_url)!
        return
    if !upstream_url.starts_with('http://') and !upstream_url.starts_with('https://'):
        eprint('Expected an `-upstream` like `https://api.example.com`, found `%{upstream_url}`.')
        os.exit(2)
    cfg := Config{upstream: upstream_url.trim_right('/'), ttl: time.seconds(number(&args, 'ttl', 60)),
        limit: number(&args, 'limit', 100), prefix: 'api_cache:'}
    at := net.split_host_port(args.get('listen') ?else '127.0.0.1:8080') !else:
        eprint('Expected a `-listen` like `127.0.0.1:8080`.')
        os.exit(2)
    l := net.listen(at.host, at.port) !else |err|:
        eprint('Could not listen on `%{at.host}:%{at.port}`: %{err}')
        os.exit(1)
    pool := open(redis_url)
    print('http://%{net.join_host_port(at.host, l.port())}/api/')
    http_server.serve(move l, handler(pool, cfg), {signals: {.interrupt, .terminate}})!
