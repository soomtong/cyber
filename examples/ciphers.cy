-- Encrypts and decrypts with three classic ciphers. Caesar shifts each letter by a number, Vigenère by the letters of
-- a key word in turn, and Vernam XORs each byte with a key as long as the text, a one-time pad that `random` makes
-- from the system's secure source. Caesar and Vigenère change only the letters A to Z, keep their case and leave the
-- rest as it is. A Vernam key and message are hex digits.
--   cyber examples/ciphers.cy caesar 3 'Attack at dawn!'
--   cyber examples/ciphers.cy caesar -3 'Dwwdfn dw gdzq!'
--   cyber examples/ciphers.cy vigenere LEMON 'Attack at dawn!'
--   cyber examples/ciphers.cy unvigenere LEMON 'Lxfopv ef rnhr!'
--   cyber examples/ciphers.cy vernam 'Attack at dawn!'
--   cyber examples/ciphers.cy unvernam <key> <message>
--   cyber examples/ciphers.cy crack 'Wkh vhfuhw lv rxw.'
use math
use os
use random

-- The letter `c` shifted by `k` places in the alphabet, round from Z to A. Other bytes stay.
fn shift(c byte, k int) -> byte:
    if !str.is_ascii_alpha(c):
        return c
    base := if (str.is_ascii_upper(c)) int('A') else int('a')
    return byte(base + ((int(c) - base + k) % 26 + 26) % 26)

fn caesar(text str, k int) -> str:
    out := []byte{}
    for text |c|:
        out += shift(c, k)
    return str(out)

-- Each letter is shifted by the next letter of the key, `A` by 0 to `Z` by 25. Only letters use up the key.
fn vigenere(text str, key str, dir int) -> str:
    out := []byte{}
    i := 0
    for text |c|:
        if str.is_ascii_alpha(c):
            out += shift(c, dir * int(str.ascii_upper(key[i % key.len()]) - 'A'))
            i += 1
        else:
            out += c
    return str(out)

-- The bytes XOR the key, byte by byte. The key must be as long as the text and used once.
fn vernam(data [&const]byte, key [&const]byte) -> []byte:
    out := []byte{}
    for 0..data.len() |i|:
        out += data[i] ~ key[i]
    return out

fn hex(bytes [&const]byte) -> str:
    out := ''
    for bytes |b|:
        out += b.fmt(.hex, {pad: '0', width: 2})
    return out

fn unhex(text str) -> ?[]byte:
    if text.len() % 2 != 0:
        return none
    out := []byte{}
    for 0..text.len() / 2 |i|:
        out += byte(int.parse(text[i * 2..i * 2 + 2], .hex) !else return none)
    return out

-- English letter frequencies in percent, A to Z.
const English = [_]float{8.2, 1.5, 2.8, 4.3, 12.7, 2.2, 2.0, 6.1, 7.0, 0.15, 0.77, 4.0, 2.4, 6.7, 7.5, 1.9, 0.095, 6.0,
    6.3, 9.1, 2.8, 0.98, 2.4, 0.15, 2.0, 0.074}

-- The Caesar shift that `text` was most likely encrypted with: the one that brings the counts of its letters closest
-- to those of English, by the chi-squared distance.
fn crack(text str) -> int:
    counts := [26]int(0)
    letters := 0
    for text |c|:
        if str.is_ascii_alpha(c):
            counts[int(str.ascii_upper(c) - 'A')] += 1
            letters += 1
    best, best_score := 0, math.inf
    for 0..26 |k|:
        score := 0.0
        for 0..26 |i|:
            expected := English[i] / 100.0 * float(letters)
            seen := float(counts[(i + k) % 26])
            score += (seen - expected) * (seen - expected) / expected
        if score < best_score:
            best, best_score = k, score
    return best

fn is_word(key str) -> bool:
    for key |c|:
        if !str.is_ascii_alpha(c):
            return false
    return key.len() > 0

fn usage() -> never:
    eprint("""Usage:
  ciphers caesar <shift> <text>          ciphers vigenere <key> <text>     ciphers vernam <text>
  ciphers crack <text>                   ciphers unvigenere <key> <text>   ciphers unvernam <key> <message>""")
    os.exit(2)

fn main() -> !void:
    args := os.args()[1..]
    if args.len() < 2:
        usage()
    switch args[0]:
        case 'caesar':
            if args.len() != 3:
                usage()
            k := int.parse(args[1]) !else:
                eprint('The shift is a whole number, found `%{args[1]}`.')
                os.exit(1)
            print(caesar(args[2], k))
        case 'vigenere', 'unvigenere':
            if args.len() != 3:
                usage()
            key := args[1]
            if !is_word(key):
                eprint('The key is a word of the letters A to Z, found `%{key}`.')
                os.exit(1)
            print(vigenere(args[2], key, if (args[0] == 'vigenere') 1 else -1))
        case 'vernam':
            text := args[1]
            key := random.secure_bytes(text.len())
            print('key:     %{hex(key)}')
            print('message: %{hex(vernam(text.span(), key))}')
        case 'unvernam':
            if args.len() != 3:
                usage()
            key := unhex(args[1]) ?else usage()
            msg := unhex(args[2]) ?else usage()
            if key.len() != msg.len():
                eprint('The key has %{key.len()} bytes and the message %{msg.len()}. A one-time pad is as long as the message.')
                os.exit(1)
            print(str.from_utf8(vernam(msg, key)) !else '(not UTF-8 text: a wrong key)')
        case 'crack':
            k := crack(args[1])
            print('shift %{k}: %{caesar(args[1], -k)}')
        else:
            usage()
