-- Picks out and reshapes parts of JSON with a small part of the language of `jq`:
--   cyber examples/json_query.cy '.users[] | select(.age >= 30) | .name' users.json
--   curl -s https://api.github.com/repos/OWNER/REPO/releases | cyber examples/json_query.cy -r '.[0].tag_name'
--   cyber examples/json_query.cy -c '.items | sort_by(.price) | map({name, price})' shop.json
--   cyber examples/json_query.cy
-- A filter takes a value and gives any number of values, and `a | b` runs `b` on each value of `a`. The filter can have
-- `.`, `.name`, `."any key"`, `.[0]`, `.[-1]`, `.[2:4]` (of an array or a string), `.[]`, `|`, `,`, `==`, `!=`, `<`,
-- `<=`, `>`, `>=`, `and`, `or`, numbers, strings, `true`, `false`, `null`, `[...]`, `{name, key: value, (f): value}`,
-- parentheses and the functions `length`, `keys`, `type`, `not`, `sort`, `add`, `select(f)`, `map(f)`, `sort_by(f)`,
-- `group_by(f)`, `has(key)` and `test(regex)`. The input is a file or stdin, with one JSON value or one on each line (JSON Lines). Each result is
-- printed indented, on one line with `-c`, and a string without quotes with `-r`. As with `jq`, the exit status is 2
-- for wrong arguments or a file that does not open, 3 for a filter that does not parse and 5 for input that is not JSON
-- or a filter that fails on it. Unlike `jq`, the first error stops the run: the input is read whole before the filter
-- runs, and the results of an input are printed once they are all made, so an input that fails prints none of them. Without arguments it runs a few filters on a list of books of
-- its own.
use json
use math
use os
use peg
use regex

-- The filter language from the loosest operator to the tightest, as in `jq`. Each level is a named capture, so the
-- match is a tree that `apply` walks. `.[f]` and `.[a:b]` share the rule `part`, so that the filter after `[` is read
-- once and not again for the second choice, which would double the work at each level of `.[.[.[0]]]`.
const Grammar = ```
    main   <- s pipe s !.
    pipe   <- {:pipe: comma (s '|' s comma)* :}
    comma  <- {:comma: or (s ',' s or)* :}
    or     <- {:or: and (s 'or' !w s and)* :}
    and    <- {:and: cmp (s 'and' !w s cmp)* :}
    cmp    <- {:cmp: path (s {:op: '==' / '!=' / '<=' / '>=' / '<' / '>' :} s path)? :}
    path   <- {:path: term suffix* :}
    term   <- {:lit: number / string / ('true' / 'false' / 'null') !w :}
            / {:dot: '.' :} (key / !'.')
            / {:array: '[' s pipe? s ']' :}
            / {:object: '{' s (entry (s ',' s entry)*)? s '}' :}
            / '(' s pipe s ')'
            / {:call: {:fn: name :} (s '(' s pipe s ')')? :}
    suffix <- '.' key
            / '.'? '[' s ({:each: ']' :} / part)
    part   <- {:part: {:from: pipe? :} s (':' s {:to: pipe? :} s)? ']' :}
    entry  <- {:entry: {:computed: '(' s pipe s ')' :} s ':' s or / key (s ':' s or)? :}
    key    <- {:key: name / string :}
    name   <- [_%a] [_%w]*
    w      <- [_%w]
    s      <- %s*
    number <- '-'? %d+ ('.' %d+)? ([eE] [+-]? %d+)?
    string <- '"' ('\\' . / [^"\\])* '"'
```

-- The functions, by the number of arguments they take.
const NoArgs = [6]str{'length', 'keys', 'type', 'not', 'sort', 'add'}
const OneArg = [6]str{'select', 'map', 'sort_by', 'group_by', 'has', 'test'}

const Books = '''
{"books": [
  {"title": "Dune", "author": "Frank Herbert", "year": 1965, "tags": ["sf", "classic"]},
  {"title": "Foundation", "author": "Isaac Asimov", "year": 1951, "tags": ["sf"]},
  {"title": "Emma", "author": "Jane Austen", "year": 1815, "tags": ["classic", "romance"]},
  {"title": "I, Robot", "author": "Isaac Asimov", "year": 1950, "tags": ["sf", "stories"]},
  {"title": "Persuasion", "author": "Jane Austen", "year": 1817, "tags": ["romance"]}
]}
'''

fn fail(status int, msg str) -> never:
    eprint(msg)
    os.exit(status)

-- A filter that fails on its input, such as `.a` on a number.
fn fail_run(msg str) -> never:
    fail(5, 'error: %{msg}')

fn compile_filter(grammar &peg.Peg, text str) -> peg.Capture:
    var diag peg.Diag = {}
    m := grammar.parse(text, &&diag) !else:
        fail(3, 'The filter does not parse here:\n  %{text}\n  %{' '.repeat(diag.pos)}^')
    check_filter(&m)
    return m

-- Unknown functions and strings or numbers that are not JSON are found before the filter runs, as `jq` does.
fn check_filter(c &peg.Capture):
    if c.name == 'call':
        name := c.kids[0].text
        args := c.kids.len() - 1
        known := if (args == 0) NoArgs.contains(name) else OneArg.contains(name)
        if !known:
            fail(3, 'The function `%{name}` with %{args} arguments is not defined. Functions: %{(NoArgs + OneArg).join(', ')}')
    if c.name == 'part' and c.kids.len() == 2 and c.kids[0].text == '' and c.kids[1].text == '':
        fail(3, 'The slice `[:]` needs a start or an end.')
    if c.name == 'lit' or (c.name == 'key' and c.text.starts_with('"')):
        _ = json.parse(c.text) !else fail(3, 'The filter has `%{c.text}`, which is not JSON.')
    for c.kids |&k|:
        check_filter(k)

-- The values that the filter `c` gives for the input `x`.
fn apply(c &peg.Capture, x json.Value) -> []json.Value:
    switch c.name:
        case '', 'pipe', 'path':
            return chain(c, x)
        case 'comma':
            res := []json.Value{}
            for c.kids |&k|:
                res += apply(k, x)
            return res
        case 'or', 'and':
            return logic(c, x)
        case 'cmp':
            return compare(c, x)
        case 'lit':
            return {json.parse(c.text) !else panic('`check_filter` lets only JSON through.')}
        case 'dot':
            return {x}
        case 'key':
            return {member(x, key_text(c))}
        case 'each':
            return elements(x)
        case 'array':
            items := if (c.kids.len() > 0) apply(&c.kids[0], x) else []json.Value{}
            return {json.Value.array(items)}
        case 'object':
            return build_object(c, x)
        case 'call':
            return call(c, x)
        else:
            panic('The grammar has no capture `%{c.name}`.')

-- The kids of `c` one after another, each on every value that the one before gave. In a path such as `.a[.i]`, the
-- index is a filter on the input of the whole path, as in `jq`.
fn chain(c &peg.Capture, x json.Value) -> []json.Value:
    vals := []json.Value{x}
    for c.kids |&k|:
        out := []json.Value{}
        for vals |v|:
            switch k.name:
                case 'part':
                    if k.kids.len() == 1:
                        for apply(&k.kids[0].kids[0], x) |i|:
                            out += index(v, i)
                    else:
                        -- Each start with each end, as in `jq`.
                        for bounds(&k.kids[0], x) |from|:
                            for bounds(&k.kids[1], x) |to|:
                                out += slice(v, from, to)
                else:
                    out += apply(k, v)
        vals = out
    return vals

fn key_text(c &peg.Capture) -> str:
    if c.text.starts_with('"'):
        v := json.parse(c.text) !else panic('`check_filter` lets only JSON through.')
        return v.as_str().?
    return c.text

fn member(x json.Value, key str) -> json.Value:
    switch x:
        case .null: return .null
        case .object |o|: return o.get(key) ?else .null
        else: fail_run('Cannot index %{type_name(x)} with "%{key}".')

fn index(x json.Value, i json.Value) -> json.Value:
    if i.as_str() |key|:
        return member(x, key)
    f := to_float(i) ?else fail_run('Cannot index %{type_name(x)} with %{type_name(i)}.')
    switch x:
        case .null: return .null
        case .array |xs|:
            -- A fraction goes toward 0, and then a negative index counts from the end, as in `jq`.
            n := float(xs.len())
            t := math.trunc(f)
            at := if (t < 0) n + t else t
            if !(at >= 0 and at < n):
                return .null
            return xs[int(at)]
        else: fail_run('Cannot index %{type_name(x)} with a number.')

-- The starts or the ends of `.[a:b]` that a bound gives, `none` for one that is left out or `null`.
fn bounds(c &peg.Capture, x json.Value) -> []?float:
    if c.text == '':
        return {none}
    res := []?float{}
    for apply(&c.kids[0], x) |v|:
        if v.is_null():
            res += none
            continue
        f := to_float(v) ?else fail_run('A slice bound must be a number, not %{type_name(v)}.')
        res += if (math.is_nan(f)) none else f
    return res

-- `.[a:b]` of an array, or of a string by code points. `null` gives `null`.
fn slice(x json.Value, from, to ?float) -> json.Value:
    switch x:
        case .null: return .null
        case .array |xs|:
            r := span(from, to, xs.len())
            return json.Value.array(xs[r.start..r.end])
        case .str |s|:
            runes := []r32{}
            for s.runes() |c|:
                runes += c
            r := span(from, to, runes.len())
            return .str(str(runes[r.start..r.end]))
        else: fail_run('Cannot slice %{type_name(x)}.')

type Span:
    start int
    end   int

-- The part that `.[a:b]` takes of `n` elements. A negative bound counts from the end and a bound out of range stops at
-- an end. Then a fraction moves the start down and the end up, as in `jq`.
fn span(from, to ?float, n int) -> Span:
    a := clamp(from ?else 0.0, float(n))
    b := max(a, clamp(to ?else float(n), float(n)))
    return {start: int(math.floor(a)), end: int(math.ceil(b))}

fn clamp(f, n float) -> float:
    at := if (f < 0) n + f else f
    return min(max(at, 0.0), n)

-- A number as a `float` to compute with. A number beyond the range of `float` is infinite, as in `jq`.
fn to_float(v json.Value) -> ?float:
    if v.as_float() |f|:
        return f
    if v.number_text() |text|:
        return if (text.starts_with('-')) -math.inf else math.inf
    return none

fn elements(x json.Value) -> []json.Value:
    switch x:
        case .array |xs|: return xs
        case .object |o|:
            res := []json.Value{}
            for o.entries |e|:
                res += e.value
            return res
        else: fail_run('Cannot iterate over %{type_name(x)}.')

-- The name of the type of `v` in `jq`.
fn type_name(v json.Value) -> str:
    return if (v.kind() == 'bool') 'boolean' else v.kind()

-- `false` and `null` are false, and every other value is true.
fn truthy(v json.Value) -> bool:
    switch v:
        case .null: return false
        case .bool |b|: return b
        else: return true

-- `a or b` and `a and b` give a `bool` for each value of `a`, and look at `b` only when `a` does not decide.
fn logic(c &peg.Capture, x json.Value) -> []json.Value:
    vals := apply(&c.kids[0], x)
    for 1..c.kids.len() |i|:
        out := []json.Value{}
        for vals |a|:
            if truthy(a) == (c.name == 'or'):
                out += json.Value.bool(truthy(a))
                continue
            for apply(&c.kids[i], x) |b|:
                out += json.Value.bool(truthy(b))
        vals = out
    return vals

fn compare(c &peg.Capture, x json.Value) -> []json.Value:
    if c.kids.len() == 1:
        return apply(&c.kids[0], x)
    op := c.kids[1].text
    res := []json.Value{}
    for apply(&c.kids[2], x) |b|:
        for apply(&c.kids[0], x) |a|:
            holds := switch op:
                case '==' => a.eq(b)
                case '!=' => !a.eq(b)
                case '<'  => order(a, b) < 0
                case '<=' => order(a, b) <= 0
                case '>'  => order(a, b) > 0
                else      => order(a, b) >= 0
            res += json.Value.bool(holds)
    return res

-- The order of `jq`, which puts any two values in order: null, false, true, numbers, strings, arrays, objects.
fn rank(v json.Value) -> int:
    switch v:
        case .null: return 0
        case .bool |b|: return if (b) 2 else 1
        case .int, .float, .number: return 3
        case .str: return 4
        case .array: return 5
        case .object: return 6

-- Below 0 when `a` comes before `b`, 0 when neither does and above 0 when `b` comes first. Arrays compare by their
-- elements in turn, and objects by their sorted keys and then by the values of those keys.
fn order(a, b json.Value) -> int:
    if rank(a) != rank(b):
        return rank(a) - rank(b)
    switch a:
        case .int, .float, .number:
            -- Two `int`s compare as they are, since a `float` loses the last digits of a large one.
            if a.as_int() |i|:
                if b.as_int() |j|:
                    return if (i < j) -1 else if (i > j) 1 else 0
            fa, fb := to_float(a).?, to_float(b).?
            return if (fa < fb) -1 else if (fa > fb) 1 else 0
        case .str |s|:
            t := b.as_str().?
            return if (s < t) -1 else if (s > t) 1 else 0
        case .array |xs|:
            return order_lists(xs, b.as_array().?)
        case .object |o|:
            p := b.as_object().?
            ka, kb := sorted_keys(o), sorted_keys(p)
            d := order(json.Value.array(ka), json.Value.array(kb))
            if d != 0:
                return d
            for ka |k|:
                d = order(o.get(k.as_str().?).?, p.get(k.as_str().?).?)
                if d != 0:
                    return d
            return 0
        else:
            -- `null` and the two `bool`s have ranks of their own, so the ranks have decided them.
            return 0

fn order_lists(xs, ys []json.Value) -> int:
    for 0..min(xs.len(), ys.len()) |i|:
        d := order(xs[i], ys[i])
        if d != 0:
            return d
    return xs.len() - ys.len()

fn sorted_keys(o json.Object) -> []json.Value:
    keys := o.keys()
    keys.sort()
    res := []json.Value{}
    for keys |k|:
        res += json.Value.str(k)
    return res

-- `{a: f, b, (g): h}` gives an object for each choice of a key and a value from each member, as in `jq`. `b` alone is
-- `b: .b`, and the keys of `(g)` are the strings that `g` gives.
fn build_object(c &peg.Capture, x json.Value) -> []json.Value:
    objs := []json.Object{{}}
    for c.kids |&e|:
        keys := member_keys(&e.kids[0], x)
        out := []json.Object{}
        for objs |o|:
            for keys |key|:
                vals := if (e.kids.len() > 1) apply(&e.kids[1], x) else []json.Value{member(x, key)}
                for vals |v|:
                    -- Its own entries, so that `set` does not change the objects that share them.
                    obj := json.Object{entries: o.entries.clone()}
                    obj.set(key, v)
                    out += obj
        objs = out
    res := []json.Value{}
    for objs |o|:
        res += json.Value.object(o)
    return res

fn member_keys(c &peg.Capture, x json.Value) -> []str:
    if c.name == 'key':
        return {key_text(c)}
    res := []str{}
    for apply(&c.kids[0], x) |k|:
        res += k.as_str() ?else fail_run('An object key must be a string, not %{type_name(k)}.')
    return res

fn call(c &peg.Capture, x json.Value) -> []json.Value:
    name := c.kids[0].text
    if c.kids.len() == 1:
        return {call0(name, x)}
    f := &c.kids[1]
    switch name:
        case 'select':
            res := []json.Value{}
            for apply(f, x) |v|:
                if truthy(v):
                    res += x
            return res
        case 'map':
            -- `[.[] | f]`, so it takes an object too.
            res := []json.Value{}
            for elements(x) |v|:
                res += apply(f, v)
            return {json.Value.array(res)}
        case 'sort_by':
            res := []json.Value{}
            for keyed(array_of(x, name), f) |k|:
                res += k.val
            return {json.Value.array(res)}
        case 'group_by':
            return {group_by(keyed(array_of(x, name), f))}
        case 'has':
            res := []json.Value{}
            for apply(f, x) |key|:
                res += json.Value.bool(has(x, key))
            return res
        case 'test':
            s := x.as_str() ?else fail_run('`test` takes a string, not %{type_name(x)}.')
            res := []json.Value{}
            for apply(f, x) |p|:
                pattern := p.as_str() ?else fail_run('The pattern of `test` must be a string.')
                var diag regex.Diag = {}
                re := regex.compile(pattern, &&diag) !else:
                    fail_run('The pattern `%{pattern}` does not compile: %{diag.msg}')
                res += json.Value.bool(re.is_match(s))
            return res
        else:
            panic('`check_filter` lets only known functions through.')

fn call0(name str, x json.Value) -> json.Value:
    switch name:
        case 'length':
            switch x:
                case .null: return .int(0)
                case .str |s|: return .int(s.count())
                case .array |xs|: return .int(xs.len())
                case .object |o|: return .int(o.len())
                case .int |n|:
                    if n >= 0:
                        return x
                    -- `-n` of the least `int` does not fit in an `int`.
                    if (0).checked_sub(n) |m|:
                        return .int(m)
                    return .float(-float(n))
                case .float |f|:
                    return .float(math.abs(f))
                case .number |text|:
                    -- A number that `json` keeps as its text, such as one beyond `float`.
                    return .number(text.strip_prefix('-') ?else text)
                else: fail_run('%{type_name(x)} has no length.')
        case 'keys':
            switch x:
                case .object |o|: return json.Value.array(sorted_keys(o))
                case .array |xs|:
                    res := []json.Value{}
                    for 0..xs.len() |i|:
                        res += json.Value.int(i)
                    return json.Value.array(res)
                else: fail_run('%{type_name(x)} has no keys.')
        case 'type':
            return .str(type_name(x))
        case 'not':
            return .bool(!truthy(x))
        case 'sort':
            xs := array_of(x, name).clone()
            xs.sort(|a, b| order(a, b) < 0)
            return json.Value.array(xs)
        case 'add':
            return add_all(elements(x))
        else:
            panic('`check_filter` lets only known functions through.')

fn array_of(x json.Value, fn_name str) -> []json.Value:
    return x.as_array() ?else fail_run('`%{fn_name}` takes an array, not %{type_name(x)}.')

-- The elements of an array with the values that `f` gives for each as their key, sorted by the key. The sort is
-- stable, so elements with the same key keep their order.
type Keyed:
    keys []json.Value
    val  json.Value

fn keyed(xs []json.Value, f &peg.Capture) -> []Keyed:
    res := []Keyed{}
    for xs |v|:
        res += Keyed{keys: apply(f, v), val: v}
    res.sort(|a, b| order_lists(a.keys, b.keys) < 0)
    return res

fn group_by(sorted []Keyed) -> json.Value:
    groups := []json.Value{}
    group := []json.Value{}
    for sorted |i, k|:
        if i > 0 and order_lists(sorted[i - 1].keys, k.keys) != 0:
            groups += json.Value.array(group)
            group = {}
        group += k.val
    if group.len() > 0:
        groups += json.Value.array(group)
    return json.Value.array(groups)

fn has(x json.Value, key json.Value) -> bool:
    switch x:
        case .null: return false
        case .object |o|:
            k := key.as_str() ?else fail_run('An object has only string keys, not %{type_name(key)}.')
            return o.contains(k)
        case .array |xs|:
            f := to_float(key) ?else fail_run('An array has only number keys, not %{type_name(key)}.')
            t := math.trunc(f)
            return t >= 0 and t < float(xs.len())
        else: fail_run('Cannot check whether %{type_name(x)} has a key.')

-- `+` of `jq`: numbers add, strings and arrays join, objects merge with the right side winning, and `null` adds
-- nothing.
fn add(a, b json.Value) -> json.Value:
    if a.is_null(): return b
    if b.is_null(): return a
    switch a:
        case .int |i|:
            if b.as_int() |j|:
                if i.checked_add(j) |n|:
                    return .int(n)
        case .str |s|:
            if b.as_str() |t|:
                return .str(s + t)
        case .array |xs|:
            if b.as_array() |ys|:
                return json.Value.array(xs + ys)
        case .object |o|:
            if b.as_object() |p|:
                res := json.Object{entries: o.entries.clone()}
                for p.entries |e|:
                    res.set(e.key, e.value)
                return json.Value.object(res)
        else:
            pass
    if rank(a) == 3 and rank(b) == 3:
        return finite(to_float(a).? + to_float(b).?)
    fail_run('%{type_name(a)} and %{type_name(b)} cannot be added.')

-- JSON has no infinity, so the result of an operation goes to the greatest `float` of its sign, as in `jq`.
fn finite(f float) -> json.Value:
    if math.is_finite(f) or math.is_nan(f):
        return .float(f)
    return .float(if (f > 0) MaxFloat else -MaxFloat)

const MaxFloat = 1.7976931348623157e308

-- `add` of `jq`: `+` of the values from the first to the last. When they are all strings, all arrays or all objects
-- (`null` adds nothing), they are joined at once, so that a long input is not copied again for each value.
fn add_all(vals []json.Value) -> json.Value:
    present := []json.Value{}
    for vals |v|:
        if !v.is_null():
            present += v
    if present.len() == 0:
        return .null
    kind := present[0].kind()
    if present.count(|v| v.kind() == kind) == present.len():
        switch present[0]:
            case .str:
                parts := []str{}
                for present |v|:
                    parts += v.as_str().?
                return .str(parts.join(''))
            case .array:
                items := []json.Value{}
                for present |v|:
                    for v.as_array().? |item|:
                        items += item
                return json.Value.array(items)
            case .object:
                -- `Object.set` looks for the key from the start, so the places of the keys are kept in a map.
                entries := []json.Entry{}
                places := Map[str, int]{}
                for present |v|:
                    for v.as_object().?.entries |e|:
                        if places.get(e.key) |at|:
                            entries[at].value = e.value
                        else:
                            places[e.key] = entries.len()
                            entries += e
                return json.Value.object({entries: entries})
            else:
                pass
    sum := json.Value.null
    for present |v|:
        sum = add(sum, v)
    return sum

-- One JSON value, or JSON Lines: one value on each line that is not blank. A text that is not one value is read as
-- JSON Lines when its first line that is not blank is a value by itself, and an error then tells the line that is
-- wrong. Otherwise the error is that of the whole text.
fn parse_input(name str, input str) -> []json.Value:
    -- A byte order mark, which some editors on Windows write at the start.
    text := input.strip_prefix('\u{FEFF}') ?else input
    if text.trim() == '':
        return {}
    var diag json.Diag = {}
    whole := json.parse(text, &&diag) !else:
        lines := text.lines()
        res := []json.Value{}
        for lines |i, line|:
            if line.trim() == '':
                continue
            var line_diag json.Diag = {}
            v := json.parse(line, &&line_diag) !else:
                if res.len() == 0:
                    fail(5, '%{name}:%{diag.line}:%{diag.col}: %{diag.msg}')
                fail(5, '%{name}:%{i + 1}:%{line_diag.col}: %{line_diag.msg}')
            res += v
        return res
    return {whole}

fn show(v json.Value, compact, raw bool) -> str:
    if raw:
        if v.as_str() |s|:
            return s
    return if (compact) json.stringify(v) else json.stringify(v, 2)

fn demo(grammar &peg.Peg) -> !void:
    books := json.parse(Books)!
    for {
        '.books[0].title',
        '.books[] | select(.year < 1900) | .title',
        '[.books[].author] | sort',
        '.books | map(select(.tags | has(1))) | length',
        '.books | sort_by(.year) | .[:2] | map({title, year})',
        '.books | group_by(.author) | map({author: .[0].author, count: length})',
        '.books[] | select(.title | test("^[A-F]")) | {title, sf: (.tags[0] == "sf")}',
    } |text|:
        print('$ %{text}')
        f := compile_filter(grammar, text)
        for apply(&f, books) |v|:
            print(show(v, true, false))

fn main() -> !void:
    grammar := peg.compile(Grammar)!
    args := os.parse_args({'c', 'r'})
    if args.rest.len() == 1:
        if args.contains('c') or args.contains('r'):
            fail(2, 'Give a filter.')
        demo(&grammar)!
        return
    if args.rest.len() > 3:
        fail(2, 'Give a filter and at most one file. Without a file the input is stdin.')
    filter := compile_filter(&grammar, args.rest[1])
    file := args.rest.get(2) ?else '-'
    text := (if (file == '-') os.read_stdin() else os.read_file(file)) !else |err|:
        fail(2, '%{file}: %{err}')
    for parse_input(file, text) |input|:
        out := []str{}
        for apply(&filter, input) |v|:
            out += show(v, args.contains('c'), args.contains('r'))
        if out.len() > 0:
            os.stdout().write_all(out.join('\n') + '\n')!
