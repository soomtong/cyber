-- `json.DecodeOptions`: `strict` refuses a number for a `str`, an integer written with a fraction or an exponent, and a
-- key that comes twice; `ignore_unknown: false` refuses a member that is not a field.
use json
use t 'test'

type Task:
    title str
    done bool = false
    count int = 0
    score float = 0.0
    tags ?[]str

-- The lenient default, for JSON that others wrote.
lax := json.decode(Task, '{"title": 5, "count": 2.0, "extra": 1, "title": "x"}')!
t.eq('x', lax.title)
t.eq(2, lax.count)
t.eq('5', json.decode(Task, '{"title": 5}')!.title)

-- Strict: the wrong kind is `error.Type`, and `diag` says where.
strict := json.DecodeOptions{strict: true}
var diag json.Diag = {}
t.eq(error.Type, json.decode(Task, '{"title": 5}', strict, &&diag).unwrap_error())
t.eq('$.title', diag.path)
t.eq('Expected a string, found number.', diag.msg)
t.eq(error.Type, json.decode(Task, '{"title": "a", "count": 2.0}', strict, &&diag).unwrap_error())
t.eq('Expected an integer, found a number with a fraction or an exponent.', diag.msg)
t.eq(error.Type, json.decode(Task, '{"title": "a", "count": 1e2}', strict).unwrap_error())
t.eq(error.Type, json.decode(Task, '{"title": "a", "tags": [1]}', strict, &&diag).unwrap_error())
t.eq('$.tags[0]', diag.path)

-- What strict still takes: an integer for a float, an unknown member, and a large integer for an integer type.
ok := json.decode(Task, '{"title": "a", "score": 3, "extra": true, "count": -7}', strict)!
t.eq(3.0, ok.score)
t.eq(-7, ok.count)
t.eq(r64(18446744073709551615), json.decode(r64, '18446744073709551615', strict)!)

-- A key that comes twice is `error.Syntax` in strict `decode`, also in a large object and in a nested one.
t.eq(error.Syntax, json.decode(Task, '{"title": "a", "title": "b"}', strict, &&diag).unwrap_error())
t.eq('The key `title` comes twice in an object.', diag.msg)
var big str = '{'
for 0..20 |i|:
    big += '"k%{i}": %{i}, '
big += '"k3": 0}'
t.eq(error.Syntax, json.decode(Map[str, int], big, strict).unwrap_error())
t.eq(21, json.decode(Map[str, int], big.replace('"k3": 0', '"k20": 0'), strict)!.size())
t.eq(error.Syntax, json.parse('{"a": {"b": 1, "b": 2}}', json.ParseOptions{unique_keys: true}).unwrap_error())
t.eq(2, json.parse('{"a": {"b": 1, "b": 2}}')!['a']['b'].as_int().?)

-- `ignore_unknown: false`: a member that is not a field, at its path; in a nested struct too.
type List:
    name str
    tasks []Task

closed := json.DecodeOptions{ignore_unknown: false}
t.eq(error.UnknownField, json.decode(Task, '{"title": "a", "id": 9}', closed, &&diag).unwrap_error())
t.eq('$.id', diag.path)
t.eq('`id` is not a field of `Task`.', diag.msg)
t.eq(error.UnknownField, json.decode(List, '{"name": "n", "tasks": [{"title": "a"}, {"title": "b", "x": 1}]}', closed,
    &&diag).unwrap_error())
t.eq('$.tasks[1].x', diag.path)
t.eq('5', json.decode(Task, '{"title": 5}', closed)!.title)

-- `to` takes the options too.
t.eq(error.Type, json.to(str, json.Value.int(5), strict).unwrap_error())
t.eq('5', json.to(str, json.Value.int(5))!)

--cytest: pass
