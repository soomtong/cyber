# Recipes (guide for coding agents)

Whole small programs for tasks that scripts often do. Each one runs as it is: it makes the files it needs in a temporary directory and checks its result with `use test`. Take the parts you need. A real script reads its input from the arguments (`os.args()`, `os.parse_args`) or stdin instead of making it.

Check a function in `cyber doc --api <module>` before you call one that is not here. Cyber has no `defer`: the recipes that make a temporary directory collect their results, remove the directory, and check last.

## Count the words of a file

Read a whole file, split it at whitespace with `split()`, count with a Map, and print the most frequent first. Ties go in alphabetical order, so the output does not depend on the hash order of the Map.

~~~cy
use os
use path
use test

type WordCount:
    word str
    n int

-- The `n` most frequent words. `n` must not be negative.
fn top_words(text str, n int) -> []WordCount:
    counts := Map[str, int]{}
    for text.lower().split() |w|:
        counts[w] = (counts.get(w) ?else 0) + 1
    rows := []WordCount{}
    for counts |e|:
        rows += WordCount{word = e.key, n = e.value}
    rows.sort(|a, b| a.n > b.n or (a.n == b.n and a.word < b.word))
    if rows.len() > n:
        return rows[..n]
    return rows

dir := os.make_temp_dir('words')!
file := path.join(dir, 'words.txt')
os.write_file(file, 'The cat and the hat\nA cat  a bat\n\tthe end\n')!

lines := []str{}
for top_words(os.read_file(file)!, 3) |r|:
    lines += '%{r.word} %{r.n}'
os.remove_dir_all(dir)!
test.eq('the 3\na 2\ncat 2', lines.join('\n'))
~~~

## Read stdin line by line

A filter reads stdin a line at a time with `for os.stdin_lines() |line|:`, so a large input is never held whole. A read error ends the loop in `else |err|:`. Lines come without their line break. This recipe only declares the filter, so it does not wait for input; the program calls `grep_lines('error')` and is run as `cat app.log | cyber filter.cy`.

~~~cy
use os

-- Prints the lines of stdin that contain `word`, with their numbers. Returns how many matched.
fn grep_lines(word str) -> int:
    num := 0
    found := 0
    for os.stdin_lines() |line|:
        num += 1
        if line.contains(word):
            print('%{num}: %{line}')
            found += 1
    else |err|:
        eprint('error: can not read stdin: %{err}')
    return found
~~~

## Rename the files of a directory

List a directory, work out every new name first, refuse a plan that puts two files on one name, then rename. `read_dir` gives the entries sorted by name. `os.rename_new` fails with `error.AlreadyExists` instead of replacing a file that is there, while `os.rename` replaces it. A real script prints the plan and renames only when asked (an option such as `-apply`).

~~~cy
use os
use path
use test

type Move:
    from str
    to str

fn new_name(name str) -> str:
    return '%{path.stem(name).lower().replace(' ', '-').replace('_', '-')}%{path.ext(name).lower()}'

-- The renames of the `.txt` files of `dir`, or `error.Clash` when two files would get one name.
fn plan_moves(dir str) -> ![]Move:
    moves := []Move{}
    seen := Map[str, str]{}
    for os.read_dir(dir)! |e|:
        if e.kind != .file or path.ext(e.name).lower() != '.txt':
            continue
        to := new_name(e.name)
        if seen.get(to) |other|:
            eprint('`%{other}` and `%{e.name}` would both be `%{to}`')
            return error.Clash
        seen[to] = e.name
        if to != e.name:
            moves += Move{from = e.name, to = to}
    return moves

dir := os.make_temp_dir('rename')!
for {'My Notes.txt', 'todo_list.TXT', 'keep.md'} |name|:
    os.write_file(path.join(dir, name), '')!

plan := []str{}
for plan_moves(dir)! |m|:
    plan += '%{m.from} -> %{m.to}'
    os.rename_new(path.join(dir, m.from), path.join(dir, m.to))!
renamed := os.file_exists(path.join(dir, 'my-notes.txt'))

-- Two names that clash.
os.write_file(path.join(dir, 'a b.txt'), '1')!
os.write_file(path.join(dir, 'a_b.TXT'), '2')!
clash := false
try:
    _ = plan_moves(dir)!
else |e|:
    clash = e == error.Clash
os.remove_dir_all(dir)!

test.eq('My Notes.txt -> my-notes.txt\ntodo_list.TXT -> todo-list.txt', plan.join('\n'))
test.eq(true, renamed)
test.eq(true, clash)
~~~

## Find files in a tree

`glob.glob` takes a pattern with `*`, `?`, `[...]`, `{a,b}` and `**` for any number of directories, and gives the paths sorted. `os.file_info` gives the size and the times of one file.

~~~cy
use glob
use os
use path
use test

dir := os.make_temp_dir('tree')!
os.create_dir_all(path.join(dir, 'src/util'))!
os.write_file(path.join(dir, 'src/main.cy'), 'print(1)\n')!
os.write_file(path.join(dir, 'src/util/text.cy'), '-- empty\n')!
os.write_file(path.join(dir, 'notes.md'), '')!

found := []str{}
total := 0
for glob.glob(path.join(dir, '**/*.cy')) |p|:
    found += path.relative(dir, p) ?else p
    total += os.file_info(p)!.size
os.remove_dir_all(dir)!

test.eq('src/main.cy src/util/text.cy', found.join(' '))
test.eq(18, total)
~~~

## Options, arguments and the exit code

`os.parse_args` takes the option names without `-`. A value is written `-top=5`. Every other argument goes to `rest`, the script path first. An option that is not in the list prints 'Unknown option' and ends the program with 2 at once. Keep the rest of the logic in a function that takes the arguments, so it can be tested; the program calls it with `os.args()`. A setting can also come from the environment: `os.get_env('COUNT_TOP') ?else '10'`. Print errors with `eprint` and end with `os.exit(code)`: 0 for success, 1 for a failure, 2 for wrong arguments.

~~~cy
use os
use test

type Config:
    top int
    quiet bool
    files []str

-- `error.Usage` for wrong arguments.
fn parse_config(args []str) -> !Config:
    res := os.parse_args({'top', 'quiet'}, args)
    top := 10
    if res.contains('top'):
        top = int.parse(res.at('top')) !else return error.Usage
        if top < 0:
            return error.Usage
    if res.rest.len() < 2:
        return error.Usage
    return Config{top = top, quiet = res.contains('quiet'), files = res.rest[1..]}

fn run(args []str) -> int:
    cfg := parse_config(args) !else |e|:
        eprint('usage: cyber count.cy [-top=N] [-quiet] file...')
        return 2
    if !cfg.quiet:
        print('top %{cfg.top} of %{cfg.files.len()} files')
    return 0

test.eq(0, run({'count.cy', '-top=5', 'a.txt', 'b.txt'}))
test.eq(2, run({'count.cy', '-top=x', 'a.txt'}))
test.eq(2, run({'count.cy', '-top=-3', 'a.txt'}))
test.eq(2, run({'count.cy'}))
cfg := parse_config({'count.cy', '-quiet', 'a.txt'})!
test.eq(10, cfg.top)
test.eq(true, cfg.quiet)

-- The program: `os.exit(run(os.args()))`.
~~~

## Run other programs

`os.cmd` takes the program and its arguments as a list. There is no shell, so an argument with spaces or `$` reaches the program as it is. `read` returns stdout and fails with `error.ExitStatus` when the program exits with a code other than 0. `run_status` returns the stdout, the stderr and the exit code instead. `pipe` joins programs as `|` does. Split output with `lines()`, which gives no empty last line.

~~~cy
use os
use test

out := os.cmd({'printf', '%s\n', 'b', 'a $HOME', 'b'}).pipe(os.cmd({'sort'})).pipe(os.cmd({'uniq', '-c'})).read()!
counted := []str{}
for out.lines() |line|:
    counted += line.trim()
test.eq('1 a $HOME\n2 b', counted.join('\n'))

res := os.cmd({'sh', '-c', 'echo oops >&2; exit 3'}).run_status()!
test.eq(3, res.code)
test.eq('oops', res.err.trim())

try:
    _ = os.cmd({'sh', '-c', 'exit 1'}).read()!
    test.fail()
else |e|:
    test.eq(error.ExitStatus, e)

-- A program that is not there.
missing := os.cmd({'no-such-program-xyz'}).read() !else 'not found'
test.eq('not found', missing)
~~~

## Read, change and write JSON

Declare a type with the fields you need and let `json.decode` fill it. Members that the type has no field for are skipped. `json.encode` writes a value back. For JSON whose shape is not known, `json.parse` gives a `json.Value`: `get` and `at` give `?json.Value`, so `?.` goes down several levels, and `as_str`, `as_int` and `as_float` take out a value.

~~~cy
use json
use test

type Item:
    name str
    price float
    tags []str

src := '[{"name": "pen", "price": 1.5, "tags": ["office"], "id": 7}, {"name": "cup", "price": 4, "tags": []}]'
items := json.decode([]Item, src)!
total := 0.0
for items |it|:
    total += it.price
test.eq(5.5, total)

items[1].tags += 'kitchen'
test.eq('[{"name":"pen","price":1.5,"tags":["office"]},{"name":"cup","price":4,"tags":["kitchen"]}]', json.encode(items))

v := json.parse('{"user": {"name": "Ann", "langs": ["cy", "zig"]}}')!
test.eq('Ann', v.get('user')?.get('name')?.as_str() ?else '?')
test.eq(2, v.get('user')?.get('langs')?.len() ?else 0)
test.eq('?', v.get('owner')?.get('name')?.as_str() ?else '?')
~~~

## Sum a CSV file by a column

`csv.decode` reads rows into a type, by the names in the header line. `csv.encode` writes a list of values with a header. Sort the groups before you print them.

~~~cy
use csv
use test

type Sale:
    region str
    amount int

type Total:
    region str
    amount int
    sales int

text := 'region,amount\nwest,10\neast,5\nwest,7\n'
totals := Map[str, Total]{}
for csv.decode(Sale, text)! |s|:
    t := totals.get(s.region) ?else Total{region = s.region, amount = 0, sales = 0}
    t.amount += s.amount
    t.sales += 1
    totals[s.region] = t

rows := []Total{}
for totals |e|:
    rows += e.value
rows.sort(|a, b| a.region < b.region)
test.eq('region,amount,sales\neast,5,1\nwest,17,2\n', csv.encode(rows))
~~~

## Pick fields out of log lines

Compile the regular expression once, outside the loop. Write the pattern in backticks, where a backslash is just a backslash (in quotes, `\d` is a compile error). `captures` gives the groups of one match; `get` takes the number or the name of a group (`(?P<name>...)`) and gives a `?regex.Match` with its `text`, `none` when the group took no part.

~~~cy
use regex
use test

log := '2026-12-01 10:02:03 ERROR db: timeout\n2026-12-01 10:02:09 INFO web: ok\n2026-12-01 11:15:00 ERROR web: 502\n'
re := regex.compile(`^(?P<day>\d{4}-\d{2}-\d{2}) \d{2}:\d{2}:\d{2} (?P<level>\w+) (?P<service>\w+):`)!
errors := Map[str, int]{}
for log.lines() |line|:
    m := re.captures(line) ?else continue
    level := m.get('level') ?else continue
    if level.text != 'ERROR':
        continue
    service := (m.get('service') ?else continue).text
    errors[service] = (errors.get(service) ?else 0) + 1

names := errors.keys()
names.sort()
parts := []str{}
for names |n|:
    parts += '%{n}=%{errors[n]}'
test.eq('db=1 web=1', parts.join(' '))
~~~

## Get a web page

`http.get` returns the response for any status: check `status` (or `ok()`) yourself. Its failures are those of the request, such as a name that does not resolve, a timeout or a bad URL. This recipe only declares the function, so it runs without the network; a declared function is still checked by the compiler.

~~~cy
use http
use time

-- The title of the page at `url`, or `none` when it has none.
fn page_title(url str) -> !?str:
    res := http.get(url, {timeout = time.seconds(10)})!
    if !res.ok():
        eprint('%{url}: %{res.status} %{res.reason}')
        return error.HttpStatus
    html := res.text()!
    start := (html.index('<title>') ?else return none) + 7
    end := html[start..].index('</title>') ?else return none
    return html[start..start + end].trim()

-- The program: `title := page_title('https://example.com')!`.
~~~

## Do work on several threads

`spawn f(x)` runs a call on a thread of its own and gives a `Future`. `Future.await_all` waits for a list of them and gives their results in order. Pass values in and return results: a spawned thread can not use a global that holds a string, list or Map (numbers are shared). For many waits on the network or on programs, use `scope` with fibers instead (`cyber doc --list` lists the sections on fibers and `scope`).

~~~cy
use test

fn count_primes(lo int, hi int) -> int:
    n := 0
    for lo..hi |x|:
        if x < 2:
            continue
        prime := true
        d := 2
        while d * d <= x:
            if x % d == 0:
                prime = false
                break
            d += 1
        if prime:
            n += 1
    return n

var tasks []Future[int] = {}
for 0..4 |i|:
    tasks += spawn count_primes(i * 2500, (i + 1) * 2500)
total := 0
for Future.await_all(tasks) |n|:
    total += n
test.eq(1229, total)
~~~
