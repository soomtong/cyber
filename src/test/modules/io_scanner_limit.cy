use io
use t 'test'

-- The lines of `text`, read with a buffer of `buf` bytes and cut at `limit`.
fn lines(text str, buf int, limit int) -> ![]str:
    r := io.Reader(text)
    sc := io.Scanner(&r, buf)
    var out []str = {}
    while sc.next_line(limit)! |l|:
        out += str(l)
    return out

-- The result does not depend on how the reads split the input.
for []int{1, 2, 3, 4, 5, 6, 7, 64} |b|:
    t.eq({'aaaa', 'bbb'}, lines('aaaa\r\nbbb\n', b, 5)!)
    t.eq({'aaaaa', 'bbb'}, lines('aaaaa\nbbb\n', b, 5)!)
    t.eq({'aaaaa', 'bbb'}, lines('aaaaa\r\nbbb\n', b, 5)!)
    t.eq({'aaaaa', 'b', 'c'}, lines('aaaaab\r\nc', b, 5)!)
    t.eq({'aa'}, lines('aa\r', b, 2)!)
    t.eq({'abcde', 'fghij', 'kl'}, lines('abcdefghijkl', b, 5)!)
    t.eq({'a', 'b', 'c'}, lines('a\nb\r\nc', b, -1)!)

-- `StrReader` ends with 0 bytes, as a file does.
r := io.Reader('ab')
sc := io.Scanner(&r)
t.eq('ab', str(sc.next_line()!.?))
t.eq(true, sc.next_line()! == none)

--cytest: pass
