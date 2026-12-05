use t 'test'

-- `escape` shows control characters as escape sequences; other runes stay.
t.eq('tab\\there\\n', 'tab\there\n'.escape())
t.eq('\\e[31mred\\a\\0\\b\\r', '\e[31mred\a\x00\b\r'.escape())
t.eq('\\x01\\x1f\\x7f', '\x01\x1f\x7f'.escape())
t.eq('café ok', 'café ok'.escape())
t.eq('a\\\\b', 'a\\b'.escape())
-- C1 controls, such as the one-byte CSI U+009B, and bytes that are not UTF-8.
t.eq('\\u{9b}31m', '\u{9b}31m'.escape())
t.eq('c\\xe9!', str([]byte{0x63, 0xe9, 0x21}).escape())
t.eq('\\xed\\xa0\\x80', str([]byte{0xed, 0xa0, 0x80}).escape())
t.eq('', ''.escape())

-- `from_utf8_lossy` puts U+FFFD for each byte that is not part of valid UTF-8.
t.eq('caf\u{fffd}!', str.from_utf8_lossy([]byte{0x63, 0x61, 0x66, 0xe9, 0x21}))
t.eq('\u{fffd}\u{fffd}', str.from_utf8_lossy([]byte{0xc0, 0xaf}))
t.eq('한', str.from_utf8_lossy([]byte{0xed, 0x95, 0x9c}))
t.eq('\u{fffd}\u{fffd}', str.from_utf8_lossy([]byte{0xed, 0x95}))
t.eq('ok', str.from_utf8_lossy('ok'.to_bytes()))
t.eq(true, str.is_utf8(str.from_utf8_lossy([]byte{0xff, 0xfe, 0x41}).to_bytes().span()))

--cytest: pass
