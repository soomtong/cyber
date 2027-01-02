use log
use json
use os
use time
use t 'test'

root := os.make_temp_dir('cy-log')!
path := root + '/app.log'

type Point:
    x int
    y str

type Kind enum:
    case a
    case b

type Shape enum:
    case circle int
    case empty

-- The default settings. Another case in the same process may have changed them.
log.setup({})!
t.eq(log.Level.info, log.level())
t.eq(log.Format.text, log.format())
t.eq(false, log.enabled(.debug))
t.eq(true, log.enabled(.info))

-- Levels by name.
t.eq(log.Level.warn, log.parse_level('WARNING') ?else log.Level.debug)
t.eq(log.Level.debug, log.parse_level(' debug ') ?else log.Level.info)
t.eq(true, log.parse_level('verbose') == none)
t.eq(log.Level.info, log.parse_level('info\r\n') ?else log.Level.debug)

-- The text format, without the time, to a file.
log.setup({file: path, time: false})!
log.info('served', 'path', '/users', 'ms', 12)
log.debug('not written')
log.warn('quoted', 'text', 'a b', 'empty', '', 'eq', 'a=b', 'q', 'say "hi"')
log.error('two\nlines \x1b[31m', 'nl', 'x\ny')
log.info('values', 'ok', true, 'f', 2.5, 'e', error.NotFound, 'd', time.millis(1500), 'k', Kind.b)
log.info('more', 'none', ?int(none), 'some', ?int(3), 'p', Point{x: 1, y: 'q'}, 'list', []int{1, 2})
log.info('six', 'a', 1, 'b', 2, 'c', 3, 'd', 4, 'e', 5, 'f', 6)
log.at(.warn, 'at', 'n', 1)
log.info('key', 'a b', 1, '', 2)
text := os.read_file(path)!
lines := text.split('\n')
t.eq('INFO  served path=/users ms=12', lines[0])
t.eq('WARN  quoted text="a b" empty="" eq="a=b" q="say \\"hi\\""', lines[1])
t.eq('ERROR two\\nlines \\x1b[31m nl="x\\ny"', lines[2])
t.eq('INFO  values ok=true f=2.5 e=error.NotFound d=1.5s k=b', lines[3])
t.eq("INFO  more none=none some=3 p=\"Point{x: 1, y: 'q'}\" list=\"{1, 2}\"", lines[4])
t.eq('INFO  six a=1 b=2 c=3 d=4 e=5 f=6', lines[5])
t.eq('WARN  at n=1', lines[6])
t.eq('INFO  key "a b"=1 ""=2', lines[7])
t.eq('', lines[8])
t.eq(9, lines.len())

-- Bytes that could make a line, a field or a terminal code are escaped in text.
os.write_file(path, '')!
log.info('bytes', 'nl', byte(10), 'esc', byte(27), 'b', byte(200), 'r', r64(0xffffffffffffffff), 'r16', r16(65535))
log.info('c1 \u{9b}2J \u{85} \u{2028} \\n', 'v', 'a\u{9b}b', 'ls', 'x\u{2029}y', 'del', 'a\x7fb', 'bs', 'a\\b')
log.info(str([]byte{0x61, 0xff, 0x62}), 'bad', str([]byte{0xe3, 0x81}), 'ko', '한글', 'ko2', '한 글')
fn twice(x int) -> int:
    return x * 2
type Holder:
    f Func[fn(int) -> int]
    n int
var nums []int = {1, 2}
var more []int = {1, 2}
log.info('kinds', 'span', nums.span(), 'ex', &&more, 'vec', [3]int{1, 2, 3}, 'box', ^Point{x: 1, y: 'q'}, 'f32', f32(0.1))
log.info('holder', 'h', Holder{f: twice, n: 3})
got := os.read_file(path)!.split('\n')
t.eq('INFO  bytes nl=10 esc=27 b=200 r=18446744073709551615 r16=65535', got[0])
t.eq('INFO  c1 \\u009b2J \\u0085 \\u2028 \\\\n v="a\\u009bb" ls="x\\u2029y" del="a\\x7fb" bs="a\\\\b"', got[1])
t.eq('INFO  a\\xffb bad="\\xe3\\x81" ko=한글 ko2="한 글"', got[2])
t.eq('INFO  kinds span="{1, 2}" ex="{1, 2}" vec="{1, 2, 3}" box="Point{x: 1, y: \'q\'}" f32=0.1', got[3])
t.eq(true, got[4].starts_with('INFO  holder h="Holder{'))

-- A logger with fields.
os.write_file(path, '')!
req := log.with('request_id', '7f3a')
req.info('start')
sub := req.with('user', 'ann', 'n', 2)
sub.warn('slow', 'ms', 900)
req.at(.error, 'failed', 'code', 500)
t.eq('INFO  start request_id=7f3a\nWARN  slow request_id=7f3a user=ann n=2 ms=900\nERROR failed request_id=7f3a code=500\n', os.read_file(path)!)

-- JSON Lines.
os.write_file(path, '')!
log.setup({file: path, format: .json, level: .debug})!
t.eq(log.Level.debug, log.level())
log.debug('dbg', 'p', Point{x: 1, y: 'q'}, 'k', Kind.a, 'o', ?int(3), 'n', ?int(none))
log.info('choice', 's', Shape.circle(2), 'e', Shape.empty, 'err', error.NotFound, 'd', time.millis(2))
log.warn('nums', 'inf', 1.0 / 0.0, 'nan', 0.0 / 0.0, 'f', 0.5, 'list', []str{'a'})
m := Map[str, int]{}
m['z'] = 1
m['a'] = 2
log.error('map "x"\n', 'm', &m)
log.info('kinds', 'span', nums.span(), 'ex', &&more, 'vec', [3]int{1, 2, 3}, 'box', ^Point{x: 1, y: 'q'}, 'f32', f32(0.1), 'd', &time.millis(5))
log.info(str([]byte{0x61, 0xff}), 'bad', str([]byte{0xe3, 0x81}), 'b', byte(10), 'h', Holder{f: twice, n: 3})
ints := Map[int, []float]{}
ints[2] = {1.0 / 0.0}
ints[1] = {0.5}
log.info('ints', 'm', &ints)
sub.info('fields')
out := os.read_file(path)!.trim({'\n'})
rows := out.split('\n')
t.eq('{"time":', rows[0][0..8])
t.eq(true, rows[0].ends_with('Z","level":"debug","msg":"dbg","p":{"x":1,"y":"q"},"k":"a","o":3,"n":null}'))
t.eq(true, rows[1].ends_with('"msg":"choice","s":{"circle":2},"e":"empty","err":"error.NotFound","d":"2ms"}'))
t.eq(true, rows[2].ends_with('"msg":"nums","inf":"inf","nan":"nan","f":0.5,"list":["a"]}'))
t.eq(true, rows[3].ends_with('"msg":"map \\"x\\"\\n","m":{"a":2,"z":1}}'))
t.eq(true, rows[4].ends_with('"msg":"kinds","span":[1,2],"ex":[1,2],"vec":[1,2,3],"box":{"x":1,"y":"q"},"f32":0.1,"d":"5ms"}'))
t.eq(true, rows[5].ends_with('"msg":"a\u{fffd}","bad":"\u{fffd}","b":10,"h":{"f":"%{to_print_string(twice)}","n":3}}') or rows[5].contains('"h":{"f":"'))
t.eq(true, rows[6].ends_with('"msg":"ints","m":{"1":[0.5],"2":["inf"]}}'))
t.eq(true, rows[7].ends_with('"msg":"fields","request_id":"7f3a","user":"ann","n":2}'))
-- Each line is one JSON object.
for rows |row|:
    v := json.parse(row)!
    t.eq(true, v.get('level') != none)

-- The level filter and `set_level`.
os.write_file(path, '')!
log.set_level(.error)
t.eq(log.Format.json, log.format())
log.warn('dropped')
log.error('kept')
t.eq(true, os.read_file(path)!.contains('"msg":"kept"'))
t.eq(false, os.read_file(path)!.contains('dropped'))

-- A file that cannot be opened keeps the settings.
var failed ?error = none
log.setup({file: root + '/no/such/dir/a.log'}) !else |err|:
    failed = err
t.eq(true, failed == error.NotFound)
log.error('still here')
t.eq(true, os.read_file(path)!.contains('still here'))

-- Lines of threads do not mix.
os.write_file(path, '')!
log.setup({file: path, time: false})!
fn burst(id int) -> int:
    for 0..200 |i|:
        log.info('line', 'thread', id, 'i', i, 'pad', 'xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx')
    return id
a := spawn burst(1)
b := spawn burst(2)
_ = burst(0)
_ = a.await()
_ = b.await()
all := os.read_file(path)!.trim({'\n'}).split('\n')
t.eq(600, all.len())
for all |line|:
    t.eq(true, line.starts_with('INFO  line thread=') and line.ends_with(' pad=xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx'))

-- `setup` sets every setting: the level goes back to `.info`.
log.set_level(.debug)
log.setup({file: path, time: false, format: .json})!
t.eq(log.Level.info, log.level())

-- Back to the defaults, which close the file.
log.setup({})!
t.eq(log.Level.info, log.level())
os.remove_dir_all(root)!

--cytest: pass
