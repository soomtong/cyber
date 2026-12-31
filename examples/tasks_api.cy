-- A JSON API over PostgreSQL, as a small service behind nginx is. It keeps tasks in the table `tasks`, which it makes
-- when it is missing, and answers:
--   GET    /tasks?done=false&limit=20   the newest tasks first, at most `limit` (50 by default, up to 200)
--   POST   /tasks       {"title": "..."}   a new task, 201 with its `Location`
--   GET    /tasks/<id>
--   PATCH  /tasks/<id>  {"title": "...", "done": true}   either member or both
--   DELETE /tasks/<id>  204
--   GET    /health      200 while the database answers, 503 otherwise
-- Every error is JSON, `{"error": "..."}`, with the status that says what went wrong: 400 for a body that is not JSON
-- of the right shape, 404, 405, 422 for a title that is empty or too long, 503 while the database does not answer.
-- The handlers run on fibers of one thread and borrow a connection from a `pg.Pool` for each request. Run one process
-- for each CPU on its own port, behind an nginx `upstream` (the manual's "HTTP server" has the configuration).
--   DATABASE_URL=postgres://app:secret@127.0.0.1/tasks cyber examples/tasks_api.cy -listen=127.0.0.1:8080
--   curl -i -d '{"title": "Write the report"}' http://127.0.0.1:8080/tasks
--   cyber examples/tasks_api.cy -db=postgres://app:secret@127.0.0.1/tasks
-- Without `-listen` it serves on a free port, makes the requests that a client would, shows the answers and deletes
-- the tasks that it made when they all went well. `-db` takes the place of `DATABASE_URL`.
use http
use http_server
use json
use net
use os
use pg 'postgres'
use time
use url

type Task:
    id int
    title str
    done bool
    created_at str

-- The body of a `POST`.
type NewTask:
    title str

-- The body of a `PATCH`: a member that is missing stays as it is.
type Change:
    title ?str
    done ?bool

type Problem:
    error str

type Health:
    status str

const max_title = 200

-- `created_at` in ISO 8601, as JSON clients read it, instead of the text of PostgreSQL.
const columns = "id, title, done, to_json(created_at) #>> '{}' AS created_at"

const schema = '''
CREATE TABLE IF NOT EXISTS tasks (
    id         bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    title      text NOT NULL,
    done       boolean NOT NULL DEFAULT false,
    created_at timestamptz NOT NULL DEFAULT now()
)'''

fn problem(text str, status int) -> http_server.Response:
    return http_server.json(Problem{error: text}, status)

-- Why a title, without the spaces around it, is refused, or `none` when it is fine.
fn title_problem(title str) -> ?str:
    if title.len() == 0:
        return 'The title is empty.'
    -- PostgreSQL keeps no 0 byte in `text`.
    if title.index('\0') != none:
        return 'The title holds a 0 byte.'
    if title.count() > max_title:
        return 'The title is longer than %{max_title} characters.'
    return none

-- Routes

fn handler(pool pg.Pool) -> http_server.Handler:
    return fn(req &http_server.Request) -> !http_server.Response:
        return route(pool, req) !else |err|:
            -- The client learns no more than this; the log has the reason. Read before anything waits.
            why := pool.last_error()
            eprint('%{req.method} %{req.path}: %{err}')
            if why |e|:
                eprint('  %{e.code} %{e.message}')
                -- Classes 22 and 23: a value that the database refuses, such as a number out of range.
                if err == error.Server and (e.code.starts_with('22') or e.code.starts_with('23')):
                    return problem('The database refused a value of the request.', 400)
            return problem('The database is not available.', 503)

fn route(pool pg.Pool, req &http_server.Request) -> !http_server.Response:
    if req.path == '/health':
        if req.method != 'GET' and req.method != 'HEAD':
            return not_allowed('GET, HEAD')
        db := pool.get()!
        _ = db.query_one(int, 'SELECT 1')!
        return http_server.json(Health{status: 'ok'})
    if req.path == '/tasks':
        switch req.method:
            case 'GET', 'HEAD': return list(pool, req)
            case 'POST': return create(pool, req)
            else: return not_allowed('GET, HEAD, POST')
    rest := req.path.strip_prefix('/tasks/') ?else return problem('Not found.', 404)
    -- `/tasks/12`: a number without a sign, so `/tasks/+1` or `/tasks/1/x` is not one.
    id := id_of(rest) ?else return problem('Not found.', 404)
    switch req.method:
        case 'GET', 'HEAD': return show(pool, id)
        case 'PATCH': return change(pool, id, req)
        case 'DELETE': return remove(pool, id)
        else: return not_allowed('GET, HEAD, PATCH, DELETE')

fn id_of(text str) -> ?int:
    if text.len() == 0 or text.len() > 18:
        return none
    for text |b|:
        if b < '0' or b > '9':
            return none
    return int.parse(text) !else none

fn not_allowed(allow str) -> http_server.Response:
    res := problem('The method is not allowed here.', 405)
    res.headers['Allow'] = allow
    return res

-- The body as `T`. On failure `diag` tells where it went wrong. Strict, since a wrong body is the client's mistake: a
-- number is not a title, a key does not come twice, and a member that is not a field is refused.
fn body_of(%T type, req &http_server.Request, diag &&json.Diag) -> !T:
    text := req.text() !else |err|:
        diag.msg = 'It is not UTF-8.'
        return err
    return json.decode(T, text, {strict: true, ignore_unknown: false}, diag)

fn bad_body(diag &json.Diag) -> http_server.Response:
    -- `$` is the whole body: a member that is missing.
    at := if (diag.path != '' and diag.path != '$') ' at `%{diag.path}`' else ''
    return problem('The body is not the JSON expected%{at}: %{diag.msg}', 400)

fn list(pool pg.Pool, req &http_server.Request) -> !http_server.Response:
    q := url.parse_query(req.query) !else return problem('The query is not valid.', 400)
    limit := 50
    if q.get('limit') |text|:
        limit = int.parse(text) !else 0
        if limit < 1 or limit > 200:
            return problem('Expected a `limit` from 1 to 200, found `%{text}`.', 400)
    var done ?bool = none
    if q.get('done') |text|:
        if text != 'true' and text != 'false':
            return problem('Expected `done=true` or `done=false`, found `%{text}`.', 400)
        done = text == 'true'
    db := pool.get()!
    if done |d|:
        return http_server.json(db.query(Task, 'SELECT %{columns} FROM tasks WHERE done = $1 ORDER BY id DESC LIMIT $2',
            {.bool(d), .int(limit)})!)
    return http_server.json(db.query(Task, 'SELECT %{columns} FROM tasks ORDER BY id DESC LIMIT $1', {.int(limit)})!)

fn create(pool pg.Pool, req &http_server.Request) -> !http_server.Response:
    var diag json.Diag = {}
    body := body_of(NewTask, req, &&diag) !else return bad_body(&diag)
    title := body.title.trim()
    if title_problem(title) |why|:
        return problem(why, 422)
    db := pool.get()!
    task := db.query_one(Task, 'INSERT INTO tasks(title) VALUES ($1) RETURNING %{columns}', {.str(title)})!
    res := http_server.json(task, 201)
    res.headers['Location'] = '/tasks/%{task.id}'
    return res

fn show(pool pg.Pool, id int) -> !http_server.Response:
    db := pool.get()!
    task := db.query_one(Task, 'SELECT %{columns} FROM tasks WHERE id = $1', {.int(id)}) !else |err|:
        if err == error.NoRows:
            return problem('No task has the id %{id}.', 404)
        return err
    return http_server.json(task)

fn change(pool pg.Pool, id int, req &http_server.Request) -> !http_server.Response:
    var diag json.Diag = {}
    body := body_of(Change, req, &&diag) !else return bad_body(&diag)
    var title pg.Param = .null
    if body.title |text|:
        t := text.trim()
        if title_problem(t) |why|:
            return problem(why, 422)
        title = .str(t)
    var done pg.Param = .null
    if body.done |d|:
        done = .bool(d)
    db := pool.get()!
    -- A member that is missing is NULL, and `coalesce` keeps the column as it is.
    task := db.query_one(Task, 'UPDATE tasks SET title = coalesce($2, title), done = coalesce($3, done) ' +
        'WHERE id = $1 RETURNING %{columns}', {.int(id), title, done}) !else |err|:
        if err == error.NoRows:
            return problem('No task has the id %{id}.', 404)
        return err
    return http_server.json(task)

fn remove(pool pg.Pool, id int) -> !http_server.Response:
    db := pool.get()!
    if db.exec('DELETE FROM tasks WHERE id = $1', {.int(id)})! == 0:
        return problem('No task has the id %{id}.', 404)
    return http_server.Response{status: 204}

-- Demo

fn visit(base str, stop FutureResolver[void]) -> !void:
    -- The server runs until `stop`, also when a request fails.
    requests(base) !else |err|:
        stop.complete()
        return err
    stop.complete()

fn requests(base str) -> !void:
    first := create_task(base, '{"title": "  Write the report  "}')!
    id := create_task(base, '{"title": "Book the room"}')!
    _ = send(base, 'POST', '/tasks', '{"title": " "}')!
    _ = send(base, 'POST', '/tasks', '{"name": "Book the room"}')!
    _ = send(base, 'PATCH', '/tasks/%{id}', '{"done": true}')!
    _ = send(base, 'GET', '/tasks?done=true&limit=1', '')!
    _ = send(base, 'GET', '/tasks/abc', '')!
    _ = send(base, 'PUT', '/tasks/%{id}', '{}')!
    _ = send(base, 'DELETE', '/tasks/%{first}', '')!
    _ = send(base, 'DELETE', '/tasks/%{id}', '')!
    _ = send(base, 'GET', '/tasks/%{id}', '')!

-- Makes a task and returns its id.
fn create_task(base str, body str) -> !int:
    res := send(base, 'POST', '/tasks', body)!
    if res.status != 201:
        return error.Refused
    return json.decode(Task, res.text()!)!.id

-- Sends a request and shows it and its answer.
fn send(base str, method str, path str, body str) -> !http.Response:
    var opts http.Options = {timeout: time.seconds(5)}
    if body != '':
        opts.body = body
        opts.headers['Content-Type'] = 'application/json'
    res := http.request(method, base + path, opts)!
    print('%{method} %{path} %{body}')
    print('  %{res.status} %{res.text()!}')
    return res

fn demo(pool pg.Pool) -> !void:
    l := net.listen('127.0.0.1', 0)!
    base := 'http://127.0.0.1:%{l.port()}'
    stop := FutureResolver.new(void)
    scope |s|:
        s.start(visit, {base, stop})
        s.start(http_server.serve, {move l, handler(pool), {stop: stop.future()}})

-- Program

fn open(db_url str) -> pg.Pool:
    -- `connect_timeout` and `read_timeout` bound how long a request waits while the database does not answer.
    var cfg pg.Config = pg.parse_url(db_url) !else |err|:
        eprint('Expected a `-db` like `postgres://user:password@host/database`: %{err}')
        os.exit(2)
    cfg.connect_timeout = time.seconds(2)
    cfg.read_timeout = time.seconds(10)
    -- Without the password, which a log should not show.
    at := '`%{cfg.database}` at %{cfg.host}:%{cfg.port}'
    var why pg.ServerError = {}
    pool := pg.pool(cfg, {size: 10}, &&why) !else |err|:
        eprint('Could not reach the database %{at}: %{why.message}')
        eprint('Start PostgreSQL, or give its URL in `DATABASE_URL` or with `-db=postgres://user:password@host/database`.')
        os.exit(1)
    db := pool.get() !else |err|:
        eprint('Could not reach the database %{at}: %{err}')
        os.exit(1)
    _ = db.exec(schema) !else |err|:
        eprint('Could not make the table `tasks`: %{err}')
        if db.last_error() |e|:
            eprint(e.message)
        os.exit(1)
    return pool

fn main() -> !void:
    args := os.parse_args({'db', 'listen'})
    -- From the environment, a password does not show in the list of processes.
    db_url := args.get('db') ?else os.get_env('DATABASE_URL') ?else 'postgres://localhost/postgres'
    pool := open(db_url)
    listen := args.get('listen') ?else:
        demo(pool)!
        return
    at := net.split_host_port(listen) !else:
        eprint('Expected a `-listen` like `127.0.0.1:8080`, found `%{listen}`.')
        os.exit(2)
    l := net.listen(at.host, at.port) !else |err|:
        eprint('Could not listen on `%{listen}`: %{err}')
        os.exit(1)
    print('http://%{net.join_host_port(at.host, l.port())}/tasks')
    http_server.serve(move l, handler(pool), {signals: {.interrupt, .terminate}})!
