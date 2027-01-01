use json
use t 'test'

-- Comments and trailing commas (JSONC), each by its own option.
jsonc := json.ParseOptions{comments: true, trailing_commas: true}
src := '''// settings
{
  "a": [1, 2, /* two */ 3,],
  "b": "x // not a comment /* nor this */", // tail
  /* a block
     over lines */
  "c": {"d": true,},
}
/* end */'''
t.eq('{"a":[1,2,3],"b":"x // not a comment /* nor this */","c":{"d":true}}', json.stringify(json.parse(src, jsonc)!))
t.eq('[1]', json.stringify(json.parse('[1,]', {trailing_commas: true})!))
t.eq('[1]', json.stringify(json.parse('[1 // one\n]', {comments: true})!))
t.eq('2', json.stringify(json.parse('/**/2/***/', {comments: true})!))

fn syntax(src str, opts json.ParseOptions) -> json.Diag:
    var diag json.Diag = {}
    t.eq(error.Syntax, json.parse(src, opts, &&diag).unwrap_error())
    return diag

var d json.Diag = syntax('[1,]', {})
t.eq('Expected a value after `,`, found `]`. `ParseOptions{trailing_commas: true}` allows a `,` at the end.', d.msg)
t.eq(4, d.col)
d = syntax('{"a": 1,}', {comments: true})
t.eq('Expected a string key after `,`, found `}`. `ParseOptions{trailing_commas: true}` allows a `,` at the end.', d.msg)
d = syntax('// c\n1', {})
t.eq('Expected a value, found `/`. JSON has no comments; `ParseOptions{comments: true}` skips them.', d.msg)
d = syntax('[1, /* open', {comments: true})
t.eq('The comment `/*` does not end with `*/`.', d.msg)
t.eq(5, d.col)
d = syntax('[1 / 2]', {comments: true})
t.eq('Found a `/` that does not start a comment (`//` or `/*`).', d.msg)
d = syntax('{"a": 1 /', {comments: true})
t.eq('Found a `/` that does not start a comment (`//` or `/*`).', d.msg)
-- A comma with nothing before it is still an error.
d = syntax('[,]', jsonc)
t.eq('Expected a value, found `,`.', d.msg)
d = syntax('[1,,]', jsonc)
t.eq('Expected a value, found `,`.', d.msg)
d = syntax('{,}', jsonc)
t.eq('Expected a string key in an object, found `,`.', d.msg)

-- Edges: `/*/` does not end, comments in any script, only `\n` ends a `//` comment, nested trailing commas.
d = syntax('/*/ 1', {comments: true})
t.eq('The comment `/*` does not end with `*/`.', d.msg)
t.eq('[1,2]', json.stringify(json.parse('// 한글 주석\n[1, /* é */ 2] // 끝', {comments: true})!))
t.eq('[[1],[2]]', json.stringify(json.parse('[[1,],[2,],]', jsonc)!))
d = syntax('// a\r2', {comments: true})
t.eq('Expected a value, found the end of input.', d.msg)
d = syntax('{"a":1}/', {})
t.eq('Expected the end of input after the value, found `/`.', d.msg)
-- A byte order mark at the start is skipped.
t.eq(1, json.parse('\xef\xbb\xbf1')!.as_int().?)
-- A string that ends after a `\`.
d = syntax('"a\\', {})
t.eq('Expected `"` to end the string, found the end of input.', d.msg)

-- decode takes both options, for a settings file.
type Settings:
    name  str
    ports []int
cfg := json.decode(Settings, '{\n  // the service\n  "name": "api",\n  "ports": [80, 443,],\n}', {comments: true, trailing_commas: true})!
t.eq('api', cfg.name)
t.eq(443, cfg.ports[1])

-- parse_lines: one value a line, `\r\n` too, blank lines skipped.
vs := json.parse_lines('{"a":1}\r\n\n  [2, 3]  \n"s"\n')!
t.eq(3, vs.len())
t.eq('{"a":1}', json.stringify(vs[0]))
t.eq('[2,3]', json.stringify(vs[1]))
t.eq('s', vs[2].as_str().?)
t.eq(0, json.parse_lines('')!.len())
t.eq(0, json.parse_lines('\n \n\r\n')!.len())
-- The options apply to each line; a line of only a comment is blank.
t.eq(1, json.parse_lines('// head\n{"a": 1,} // note\n', jsonc)!.len())

fn lines_syntax(src str) -> json.Diag:
    var diag json.Diag = {}
    t.eq(error.Syntax, json.parse_lines(src, &&diag).unwrap_error())
    return diag

d = lines_syntax('1\n2\n{"a":\n}')
t.eq(3, d.line)
t.eq(6, d.col)
t.eq(9, d.pos)
t.eq('Expected a value, found the end of the line.', d.msg)
d = lines_syntax('1\n2 3\n')
t.eq(2, d.line)
t.eq('Expected the end of the line after the value, found `3`.', d.msg)
d = lines_syntax('"open\n"')
t.eq(1, d.line)
t.eq('Expected `"` to end the string, found the end of the line.', d.msg)
d = lines_syntax('1\n  /\n')
t.eq(2, d.line)
t.eq(3, d.col)
t.eq(4, d.pos)
t.eq('Expected a value, found `/`. JSON has no comments; `ParseOptions{comments: true}` skips them.', d.msg)
var cd json.Diag = {}
t.eq(error.Syntax, json.parse_lines('1\n/* a\n */ 2\n', {comments: true}, &&cd).unwrap_error())
t.eq(2, cd.line)
t.eq('The comment `/*` does not end with `*/` on its line.', cd.msg)
d = lines_syntax('1\n"a\\')
t.eq('Expected `"` to end the string, found the end of the line.', d.msg)
t.eq(2, json.parse_lines('\xef\xbb\xbf1\n2')!.len())
-- A call that succeeds clears `diag`.
_ = json.parse_lines('1', &&d)!
t.eq('', d.msg)
var ud json.Diag = {}
t.eq(error.Unicode, json.parse_lines('1\n\xff\n', &&ud).unwrap_error())

-- decode_lines: each line to `T`, and the line of the one that does not convert.
type Event:
    id   int
    name str
evs := json.decode_lines(Event, '{"id":1,"name":"a"}\n{"id":2,"name":"b"}\n')!
t.eq(2, evs.len())
t.eq('b', evs[1].name)
var ed json.Diag = {}
t.eq(error.Type, json.decode_lines(Event, '{"id":1,"name":"a"}\n\n{"id":"x","name":"b"}\n', &&ed).unwrap_error())
t.eq(3, ed.line)
t.eq('$.id', ed.path)
ed = {}
t.eq(error.UnknownField, json.decode_lines(Event, '{"id":1,"name":"a","x":0}', {ignore_unknown: false}, &&ed).unwrap_error())
t.eq(1, ed.line)
ed = {}
t.eq(error.Syntax, json.decode_lines(Event, '{"id":1,"id":2,"name":"a"}', {strict: true}, &&ed).unwrap_error())
t.eq('The key `id` comes twice in an object.', ed.msg)

--cytest: pass
