use meta
use t 'test'
use glob

-- match: globs over a whole glob.
t.eq(true, glob.match('*.cy', 'main.cy'))
t.eq(false, glob.match('*.cy', 'src/main.cy'))
t.eq(true, glob.match('*/*.cy', 'src/main.cy'))
t.eq(true, glob.match('src/**/*.cy', 'src/main.cy'))
t.eq(true, glob.match('src/**/*.cy', 'src/a/b/main.cy'))
t.eq(true, glob.match('**', 'a/b/c'))
t.eq(false, glob.match('src/**/*.cy', 'src/.git/x.cy'))
t.eq(true, glob.match('src/**/.git/*.cy', 'src/.git/x.cy'))
t.eq(true, glob.match('*.{cy,zig}', 'os.zig'))
t.eq(false, glob.match('*.{cy,zig}', 'os.c'))
t.eq(true, glob.match('{a,b{c,d}}', 'bd'))
t.eq({'x.a.1', 'x.a.2', 'x.b.1', 'x.b.2'}, glob.expand_braces('x.{a,b}.{1,2}'))
t.eq({'a{b'}, glob.expand_braces('a{b'))
-- A `{` without its `}` is plain, and a group after it still counts.
t.eq({'{a', '{b'}, glob.expand_braces('{{a,b}'))
if meta.system() != .windows:
    t.eq({'a\\{b,c}'}, glob.expand_braces('a\\{b,c}'))
else:
    t.eq({'a/b', 'a/c'}, glob.expand_braces('a\\{b,c}'))
-- Braces in a `[...]` are plain.
t.eq({'[{]a,b}'}, glob.expand_braces('[{]a,b}'))
t.eq(true, glob.match('[{]a,b}', '{a,b}'))
t.eq({'x[,]1', 'x[,]2'}, glob.expand_braces('x[,]{1,2}'))
t.eq({'[a,b]', 'c'}, glob.expand_braces('{[a,b],c}'))
t.eq(false, glob.match('*', '.env'))
t.eq(false, glob.match('?env', '.env'))
t.eq(true, glob.match('.*', '.env'))
t.eq(true, glob.match('[a-c]?.txt', 'bé.txt'))
t.eq(true, glob.match('?', 'é'))
t.eq(true, glob.match('[é]', 'é'))
t.eq(true, glob.match('[!a-c]*', 'dog'))
t.eq(true, glob.match('[^a-c]*', 'dog'))
t.eq(false, glob.match('[!a-c]*', 'cat'))
t.eq(true, glob.match('[]]', ']'))
t.eq(true, glob.match('[', '['))
-- `\` escapes, but on Windows it is a `/`; `[*]` is a plain `*` on every system.
if meta.system() != .windows:
    t.eq(true, glob.match('a\\*b', 'a*b'))
    t.eq(false, glob.match('a\\*b', 'axb'))
else:
    t.eq(true, glob.match('a\\*b', 'a/xb'))
t.eq(true, glob.match('a[*]b', 'a*b'))
t.eq(false, glob.match('a[*]b', 'axb'))
t.eq(true, glob.match('*a*b*c', 'xxaxxbxxc'))
t.eq(false, glob.match('*a*b*c', 'xxaxxbxx'))
t.eq(true, glob.match('', ''))
t.eq(false, glob.match('', 'a'))
t.eq(true, glob.match_name('a*', 'abc'))

-- Braces without a comma are plain text; a run of `**` is one.
t.eq({'{a}'}, glob.expand_braces('{a}'))
t.eq({'{}'}, glob.expand_braces('{}'))
t.eq({'{a}x', '{a}y'}, glob.expand_braces('{a}{x,y}'))
t.eq(true, glob.match('{a}', '{a}'))
t.eq(true, glob.match('**/**/**/**/**/**/**/**/**/**/x', 'a/b/c/d/e/f/g/h/i/j/k/l/m/n/o/p/q/r/s/t/x'))
t.eq(false, glob.match('**/a/**/a/**/a/**/a/**/a/**/b', 'a/a/a/a/a/a/a/a/a/a/a/a/a/a/a/a/a/a/a/a/c'))
t.eq(true, glob.match('a/**', 'a/x.cy'))

--cytest: pass
