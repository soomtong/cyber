use t 'test'

-- Single quote literal.
s := 'abc🦊xyz🐶'
t.eq(s, 'abc🦊xyz🐶')

-- rune_at()
t.eq(s.rune_at(s.seek_pos(0)), 'a')
t.eq(s.rune_at(s.seek_pos(3)), '🦊')
t.eq(s.rune_at(s.seek_pos(7)), '🐶')

-- slice operator
t.eq(s[0..1].is_ascii(), true)
t.eq(s[3..4].is_ascii(), false)
t.eq(s[s.seek_pos(0)..], 'abc🦊xyz🐶')
t.eq(s[s.seek_pos(4)..], 'xyz🐶')
t.eq(s[s.seek_pos(7)..], '🐶')
t.eq(s[s.seek_pos(8)..], '')
t.eq(s[0..0], '')
t.eq(s[0..s.seek_pos(4)], 'abc🦊')
t.eq(s[0..s.seek_pos(7)], 'abc🦊xyz')
t.eq(s[0..s.seek_pos(8)], 'abc🦊xyz🐶')
t.eq(s[0..0], '')
t.eq(s[0..s.seek_pos(1)], 'a')
t.eq(s[s.seek_pos(4)..s.seek_pos(8)], 'xyz🐶')
t.eq(s[s.seek_pos(7)..s.seek_pos(8)], '🐶')
t.eq(s[s.seek_pos(8)..s.seek_pos(8)], '')

-- seek_pos() one past the last rune gives the length, for an ASCII string too.
t.eq('hello'.seek_pos(5), 5)
t.eq('hello'.seek_pos(0), 0)
t.eq('héllo'.seek_pos(5), 6)

-- concat()
t.eq(s.concat('123'), 'abc🦊xyz🐶123')

-- count()
t.eq(s.count(), 8)
t.eq('añ🐶añ'.count('ñ'), 2)
t.eq('añ🐶'.count(''), 4)
t.eq('🐶🐶🐶'.count('🐶🐶'), 1)

-- ends_with()
t.eq(s.ends_with('xyz🐶'), true)
t.eq(s.ends_with('xyz'), false)

-- index(str)
t.eq(s.index('bc🦊').?, 1)
t.eq(s.index('xy').?, 7)
t.assert(s.index('bd') == none)
t.eq(s.index('ab').?, 0)

-- index_any_rune([]int)
t.eq(0, s.index_any_rune({'a'}).?)
t.eq(3, s.index_any_rune({'🦊'}).?)        -- Find utf-8 rune.
t.eq(0, s.index_any_rune({'🦊', 'a'}).?)   -- Find ascii rune.
t.eq(7, s.index_any_rune({'x', 'y'}).?)
t.assert(s.index_any_rune({'e', 'f'}) == none)
-- index_any_rune(AsSpan[int]) called the byte search and did not compile.
t.eq(3, s.index_any_rune([]int{'🦊'}).?)
t.eq(1, 'héllo'.index_any_rune([]int{233}).?)

-- index_rune
t.eq(s.index_rune('a').?, 0)
t.eq(s.index_rune('🦊').?, 3)
t.eq(s.index_rune('x').?, 7)
t.assert(s.index_rune('d') == none)
t.eq(s.index_rune(97).?, 0)
t.eq(s.index_rune(129418).?, 3)
t.eq(s.index_rune(128054).?, 10)
t.assert(s.index_rune(100) == none)
-- A 2- or 3-byte rune was never found, and a surrogate aborted the host.
t.eq(1, 'héllo'.index_rune(233).?)
t.eq(1, 'a€b'.index_rune(0x20AC).?)
t.eq(0, 'a\0b€'.index_rune(0x61).?)
t.eq(1, 'a\0b€'.index_rune(0).?)
t.assert('héllo'.index_rune(0xD800) == none)
t.assert('héllo'.index_rune(0xDFFF) == none)
t.assert('héllo'.index_rune(0x110000) == none)
t.assert('héllo'.index_rune(-1) == none)
t.assert('hello'.index_rune(233) == none)

-- insert()
t.eq(s.insert(s.seek_pos(0), 'foo'), 'fooabc🦊xyz🐶')
t.eq(s.insert(s.seek_pos(3), 'foo🦊'), 'abcfoo🦊🦊xyz🐶')
t.eq(s.insert(s.seek_pos(7), 'foo'), 'abc🦊xyzfoo🐶')
t.eq(s.insert(s.seek_pos(8), 'foo'), 'abc🦊xyz🐶foo')

-- is_ascii()
t.eq(s.is_ascii(), false)

-- len()
t.eq(s.len(), 14)

-- less()
t.eq(s.less('ac'), true)
t.eq(s.less('aa'), false)

-- lower()
t.eq('AB🦊C'.lower(), 'ab🦊c')
-- Unicode case mappings, full and with Final_Sigma, as Python's `str.lower`.
t.eq('naïve café', 'NAÏVE Café'.lower())
t.eq('éàü', 'ÉÀÜ'.lower())
t.eq('i\xcc\x87', 'İ'.lower())
t.eq('οδος σας σ', 'ΟΔΟΣ ΣΑΣ Σ'.lower())
t.eq('ας.', 'ΑΣ.'.lower())
t.eq('ǆ', 'ǅ'.lower())
t.eq('한국어 abc', '한국어 ABC'.lower())
-- The Kelvin sign becomes an ASCII `k`.
t.assert('K\xe2\x84\xaa'.lower().is_ascii())
t.eq('kk', 'K\xe2\x84\xaa'.lower())
-- Bytes that are not UTF-8 are kept.
t.eq('a\xffb', 'A\xffB'.lower())
-- Before a final `Σ`, a byte that is not UTF-8 is not cased.
t.eq('a\xffσ', 'A\xffΣ'.lower())
t.eq('aé\x80σ', 'Aé\x80Σ'.lower())
t.eq('a\x80\x80\x80\x80σ', 'A\x80\x80\x80\x80Σ'.lower())
t.eq('a\xf0\x9f\xa6σ', 'A\xf0\x9f\xa6Σ'.lower())
t.eq('aς\xe9', 'AΣ\xe9'.lower())

-- repeat()
t.eq(s.repeat(0), '')
t.eq(s.repeat(0).is_ascii(), true)
t.eq(s.repeat(1), 'abc🦊xyz🐶')
t.eq(s.repeat(1).is_ascii(), false)
t.eq(s.repeat(2), 'abc🦊xyz🐶abc🦊xyz🐶')
t.eq(s.repeat(2).is_ascii(), false)

-- replace()
t.eq(s.replace('abc🦊', 'foo'), 'fooxyz🐶')
t.eq(s.replace('bc🦊', 'foo'), 'afooxyz🐶')
t.eq(s.replace('bc', 'foo🦊'), 'afoo🦊🦊xyz🐶')
t.eq(s.replace('xy', 'foo'), 'abc🦊fooz🐶')
t.eq(s.replace('xyz🐶', 'foo'), 'abc🦊foo')
t.eq(s.replace('abcd', 'foo'), 'abc🦊xyz🐶')

-- rune_str_at().
t.eq(s.rune_str_at(0), 'a')
t.eq(s.rune_str_at(0).is_ascii(), true)
t.eq(s.rune_str_at(s.seek_pos(3)), '🦊')
t.eq(s.rune_str_at(s.seek_pos(3)).is_ascii(), false)
t.eq(s.rune_str_at(s.seek_pos(7)), '🐶')
-- A sequence cut off by the end of the string gives its first byte. Read past the string before.
cut := s[0..5]
t.eq(cut.rune_str_at(3).len(), 1)
t.eq(cut.rune_str_at(3)[0], s[3])

-- split()
res := 'abc,🐶ab,a'.split(',')
t.eq(res.len(), 3)
t.eq(res[0], 'abc')
t.eq(res[1], '🐶ab')
t.eq(res[2], 'a')

-- starts_with()
t.eq(s.starts_with('abc🦊'), true)
t.eq(s.starts_with('bc🦊'), false)

-- trim()
t.eq(s.trim_left('a'), 'bc🦊xyz🐶')
t.eq(s.trim_right('🐶'), 'abc🦊xyz')
t.eq(s.trim({'a', '🐶'}), 'bc🦊xyz')
-- Several delimiters are trimmed in any order, until none is left at that end.
t.eq('abc  \r'.trim_right({' ', '\r', '\t'}), 'abc')
t.eq(' \t abc'.trim_left({'\t', ' '}), 'abc')
t.eq('x cabcx c'.trim({'x', 'c', ' '}), 'ab')
-- An empty delimiter trims nothing.
t.eq('abc'.trim(''), 'abc')
t.eq('abc'.trim_left({'', 'a'}), 'bc')

-- upper()
t.eq(s.upper(), 'ABC🦊XYZ🐶')
t.eq('STRASSE FI ʼN', 'Straße ﬁ ŉ'.upper())
t.eq('ÉÀÜ', 'éàü'.upper())
t.eq('Ǆ', 'ǆ'.upper())
t.eq('ΑΣ', 'ας'.upper())
t.eq('A\xffB', 'a\xffb'.upper())

-- from_utf8() validates, str(bytes) does not.
t.eq(str.from_utf8('abc🦊'.span()) !else 'bad', 'abc🦊')
t.eq(str.from_utf8([]byte{104, 105}) !else 'bad', 'hi')
t.eq(str.from_utf8([]byte{}) !else 'bad', '')
t.eq(str.from_utf8([]byte{0xff, 0x61}) !else 'bad', 'bad')
t.eq(str.from_utf8([]byte{0xf0, 0x9f, 0xa6}) !else 'bad', 'bad')
t.eq(str.is_utf8([]byte{0xf0, 0x9f, 0xa6, 0x8a}.span()), true)
t.eq(str.is_utf8([]byte{0xc0, 0x80}.span()), false)
t.eq(str([]byte{0xff, 0x61}).len(), 2)

-- index_any with a set that has a byte of 128 or more searches each byte and keeps the first hit.
t.eq(4, 'abc🦊xyz🐶'.index_any({0x9f, 'z'}).?)
t.eq(8, 'abc🦊xyz🐶'.index_any({'z', 'y'}).?)
t.eq(0, 'abc🦊xyz🐶'.index_any({0xf0, 'a'}).?)
t.eq(?int(none), 'abc'.index_any({0xf0, 'q'}))

-- A needle with a NUL byte. Before, the last vector of the search read zeros past the end and matched them.
t.eq(?int(none), 'holiday-001.jpg'.index('\x00'))
t.eq(?int(none), 'abc'.index('c\x00'))
t.eq(false, 'abc'.contains('\x00'))
t.eq(1, 'a\x00c'.index('\x00c').?)

--cytest: pass