use t 'test'

-- Single quote literal.
s := 'abc'
t.eq(s, 'abc')

-- Multi-line raw string literal.
s = '''abc
abc'''
t.eq(s, "abc\nabc")

-- Multi-line string literal.
s = """abc
abc"""
t.eq(s, "abc\nabc")

s = 'abcxyz'
lstr := 'aaaaaaaaaaaaaaaamaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaza'

-- index operator
t.eq(s[0], 'a')
t.eq(s[3], 'x')
t.eq(s[5], 'z')

-- slice operator
t.eq(s[0..], 'abcxyz')
t.eq(s[3..], 'xyz')
t.eq(s[5..], 'z')
t.eq(s[6..], '')
t.eq(s[0..0], '')
t.eq(s[0..3], 'abc')
t.eq(s[0..5], 'abcxy')
t.eq(s[0..6], 'abcxyz')
t.eq(s[0..0], '')
t.eq(s[0..1], 'a')
t.eq(s[3..6], 'xyz')
t.eq(s[5..6], 'z')
t.eq(s[6..6], '')

-- concat()
t.eq(s.concat('123'), 'abcxyz123')
t.eq(s.concat('123').is_ascii(), true)
t.eq(s.concat('🦊').is_ascii(), false)

-- count()
t.eq(s.count(), 6)

-- count(needle)
t.eq(s.count('x'), 1)
t.eq(s.count('q'), 0)
t.eq('aaaa'.count('aa'), 2)
t.eq('abab ab'.count('ab'), 3)
t.eq('a\nb\n\nc'.count('\n'), 3)
t.eq('ab'.count('abc'), 0)
t.eq('abc'.count(''), 4)
t.eq(''.count(''), 1)
t.eq(''.count('a'), 0)
t.eq(s[1..].count('c'), 1)

-- ends_with()
t.eq(s.ends_with('xyz'), true)
t.eq(s.ends_with('xy'), false)

-- index()
t.eq(1, s.index('bc').?)
t.assert(s.index('bd') == none)
t.eq(s.index('ab').?, 0)

-- index() simd 32-byte fixed. Need 'aaa' padding for needle.len = 3 to trigger simd fixed.
t.eq('abcdefghijklmnopqrstuvwxyz123456aaa'.index('bc').?, 1)
t.eq('abcdefghijklmnopqrstuvwxyz123456aaa'.index('bd'), none)
t.eq('abcdefghijklmnopqrstuvwxyz123456aaa'.index('ab').?, 0)
t.eq('abcdefghijklmnopqrstuvwxyz123456aaa'.index('456').?, 29)
t.eq('abcdefghijklmnopqrstuvwxyz123456aaa'.index('56').?, 30)
t.eq('abcdefghijklmnopqrstuvwxyz123456aaa'.index('6').?, 31)

-- index() simd 32-byte remain.
t.eq('abcdefghijklmnopqrstuvwxyz123456789'.index('7').?, 32)
t.eq('abcdefghijklmnopqrstuvwxyz123456789'.index('78').?, 32)
t.eq('abcdefghijklmnopqrstuvwxyz123456789'.index('789').?, 32)
t.eq('abcdefghijklmnopqrstuvwxyz123456789'.index('780'), none)
t.eq('abcdefghijklmnopqrstuvwxyz123456789'.index('mnopqrstuv').?, 12)
t.eq('abcdefghijklmnopqrstuvwxyz123456789'.index('mnopqrstuw'), none)

-- index_any([]byte)
t.eq(0, s.index_any({'a'}).?)
t.eq(0, s.index_any({'a', 'e'}).?)
t.eq(0, s.index_any({'e', 'a'}).?)
t.eq(?int(none), s.index_any({'f', 'e'}))
t.eq(2, s.index_any({'c', 'd'}).?)
t.eq(2, s.index_any({'d', 'c'}).?)
t.eq(2, s.index_any({'c', 'd', 'i'}).?)

-- index_any([]byte) simd 32-byte fixed
t.eq('abcdefghijklmnopqrstuvwxyz123456'.index_any({'a'}).?, 0)
t.eq('abcdefghijklmnopqrstuvwxyz123456'.index_any({'m'}).?, 12)
t.eq('abcdefghijklmnopqrstuvwxyz123456'.index_any({'6'}).?, 31)
t.eq('abcdefghijklmnopqrstuvwxyz123456'.index_any({'6', 'm'}).?, 12)
t.eq('abcdefghijklmnopqrstuvwxyz123456'.index_any({'0'}), none)
t.eq('abcdefghijklmnopqrstuvwxyz123456'.index_any({'0', '7'}), none)
t.eq('abcdefghijklmnopqrstuvwxyz123456'.index_any({'0', '7', 'm'}).?, 12)
-- `,` (0x2C) and `<` (0x3C) share a lower nibble.
t.eq('abcdefghijklmnopqrstuvwxyz12345,'.index_any({'<', ','}).?, 31)
t.eq('abcdefghijklmnopqrstuvwxyz12345,'.index_any({',', '<'}).?, 31)

-- index_any([]byte) simd 32-byte remain
t.eq('abcdefghijklmnopqrstuvwxyz123456789'.index_any({'7'}).?, 32)
t.eq('abcdefghijklmnopqrstuvwxyz123456789'.index_any({'8'}).?, 33)
t.eq('abcdefghijklmnopqrstuvwxyz123456789'.index_any({'9'}).?, 34)
t.eq('abcdefghijklmnopqrstuvwxyz123456789'.index_any({'9', '8'}).?, 33)
t.eq('abcdefghijklmnopqrstuvwxyz123456789'.index_any({'0'}), none)
t.eq('abcdefghijklmnopqrstuvwxyz123456789'.index_any({'0', '8'}).?, 33)
t.eq('abcdefghijklmnopqrstuvwxyz1234567,9'.index_any({'<', ','}).?, 33)

-- index(byte)
t.eq(s.index(byte('a')).?, 0)
t.eq(s.index(byte('b')).?, 1)
t.eq(s.index(byte('c')).?, 2)
t.eq(s.index(byte('d')), none)
t.eq(s.index(byte(97)).?, 0)
t.eq(s.index(byte(98)).?, 1)
t.eq(s.index(byte(99)).?, 2)
t.eq(s.index(byte(100)), none)

-- index(byte) simd
t.eq(lstr.index(byte('a')).?, 0)
t.eq(lstr.index(byte('m')).?, 16)
t.eq(lstr.index(byte('z')).?, 68)

-- insert()
t.eq(s.insert(0, 'foo'), 'fooabcxyz')
t.eq(s.insert(0, 'foo').is_ascii(), true)
t.eq(s.insert(3, 'foo🦊'), 'abcfoo🦊xyz')
t.eq(s.insert(3, 'foo🦊').is_ascii(), false)
t.eq(s.insert(5, 'foo'), 'abcxyfooz')
t.eq(s.insert(6, 'foo'), 'abcxyzfoo')

-- is_ascii()
t.eq(s.is_ascii(), true)

-- len()
t.eq(s.len(), 6)

-- less()
t.eq(s.less('ac'), true)
t.eq(s.less('aa'), false)

-- lower()
t.eq('abc', 'ABC'.lower())

-- repeat()
t.eq(s.repeat(0), '')
t.eq(s.repeat(0).is_ascii(), true)
t.eq(s.repeat(1), 'abcxyz')
t.eq(s.repeat(1).is_ascii(), true)
t.eq(s.repeat(2), 'abcxyzabcxyz')
t.eq(s.repeat(2).is_ascii(), true)
t.eq('abc'.repeat(3), 'abcabcabc')
t.eq('abc'.repeat(4), 'abcabcabcabc')
t.eq('abc'.repeat(5), 'abcabcabcabcabc')

-- replace()
t.eq(s.replace('abc', 'foo'), 'fooxyz')
t.eq(s.replace('bc', 'foo'), 'afooxyz')
t.eq(s.replace('bc', 'foo🦊'), 'afoo🦊xyz')
t.eq(s.replace('bc', 'foo🦊').is_ascii(), false)
t.eq(s.replace('xy', 'foo'), 'abcfooz')
t.eq(s.replace('xyz', 'foo'), 'abcfoo')
t.eq(s.replace('abcd', 'foo'), 'abcxyz')

-- rune_str_at()
t.eq(s.rune_str_at(0), 'a')
t.eq(s.rune_str_at(3), 'x')
t.eq(s.rune_str_at(5), 'z')

-- split()
t.eq_slice([]str{''}, ''.split(','))
t.eq_slice([]str{'abc'}, 'abc'.split(','))
res := 'abc,ab,a'.split(',')
t.eq(res.len(), 3)
t.eq(res[0], 'abc')
t.eq(res[1], 'ab')
t.eq(res[2], 'a')
-- Empty pieces stay, also the last one. Before, `'a,'` gave `{'a'}`.
t.eq_slice([]str{'a', ''}, 'a,'.split(','))
t.eq_slice([]str{'', 'a'}, ',a'.split(','))
t.eq_slice([]str{'a', '', 'b', ''}, 'a,,b,'.split(','))
t.eq_slice([]str{'', ''}, ','.split(','))
t.eq_slice([]str{'x', ''}, 'x\n'.split('\n'))

-- starts_with()
t.eq(s.starts_with('abc'), true)
t.eq(s.starts_with('bc'), false)

-- trim()
t.eq('bcxyz', s.trim_left('a'))
t.eq('abcxy', s.trim_right('z'))
t.eq('bcxy', s.trim({'a', 'z'}))
-- Without arguments, spaces, tabs and line breaks.
t.eq('a b', ' \t a b\r\n'.trim())
t.eq('', '  '.trim())
t.eq('a b\r\n', ' \t a b\r\n'.trim_left())
t.eq(' \t a b', ' \t a b\r\n'.trim_right())

-- upper()
t.eq('ABCXYZ', s.upper())

-- split_once and split_once_last: the two sides of the first or the last separator.
kv := 'name=ada=1'.split_once('=').?
t.eq('name', kv.before)
t.eq('ada=1', kv.after)
t.eq(true, 'abc'.split_once('x') == none)
t.eq(true, 'ab'.split_once('abc') == none)
e := 'a=='.split_once('==').?
t.eq('a', e.before)
t.eq('', e.after)
z := 'ab'.split_once('').?
t.eq('', z.before)
t.eq('ab', z.after)
l := 'a.tar.gz'.split_once_last('.').?
t.eq('a.tar', l.before)
t.eq('gz', l.after)
t.eq(true, 'x'.split_once_last('xyz') == none)
t.eq(true, 'abc'.split_once_last('.') == none)
z2 := 'ab'.split_once_last('').?
t.eq('ab', z2.before)
t.eq('', z2.after)
r := 'é=ü'.split_once('=').?
t.eq('ü', r.after)

-- strip_prefix and strip_suffix: once, or `none`.
t.eq('verbose', '--verbose'.strip_prefix('--').?)
t.eq('-x', '---x'.strip_prefix('--').?)
t.eq(true, 'verbose'.strip_prefix('--') == none)
t.eq('abc', 'abc'.strip_prefix('').?)
t.eq('', 'ab'.strip_prefix('ab').?)
t.eq('main', 'main.cy'.strip_suffix('.cy').?)
t.eq(true, 'main.cy'.strip_suffix('.zig') == none)
t.eq(true, 'y'.strip_suffix('xy') == none)

--cytest: pass