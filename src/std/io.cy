--| Returns the index of the first `\n` or `\r` in `buf`, or `none`. SIMD accelerated.
#[bind] fn index_newline(buf [&const]byte) -> ?int

--| A source of bytes. `read` returns an open `!int`, because each implementation (`os.File`, `StrReader`) has its own
--| errors. An implementation must declare the same return type.
type Reader trait:
    fn read(bytes [&]byte) -> !int

fn Reader :: @init(s str) -> StrReader:
    return {
        val = s
    }

type Scanner[T Reader]:
    reader &T
    buf []byte
    cur int = 0
    end int = 0
    -- The reader returned 0 bytes: the input ended.
    eof bool = false
    -- An error of the reader that came after part of a piece: the part is returned first, and the error next.
    err ?error = none

const Scanner :: DefaultBufferSize = 8192

fn Scanner :: @init(scope reader &%T) -> scope Scanner[T]:
    return Scanner(reader, Scanner.DefaultBufferSize)

fn Scanner :: @init(scope reader &%T, buf_size int) -> scope Scanner[T]:
    return {
        reader = reader,
        -- One spare byte that `read_more` never fills: `take` puts a byte back in front.
        buf = []byte(buf_size + 1, 0),
        cur = 0,
        end = 0,
    }

-- Reads into the free part of the buffer once. A reader returns 0 at the end of its input.
#[runs_script]
-fn (&Scanner[]) read_more() -> !void:
    n := self.reader.read(self.buf.span()[self.end..self.buf.len() - 1])!
    if n == 0:
        self.eof = true
    self.end += n

type ScannerNextFn = fn([&]byte) -> !?NextRange

type NextRange:
    start int
    end   int
    advance_end int

--| Returns the next piece that `next_fn` finds in the buffered input. While `next_fn` returns `none`, the scanner
--| reads more input. At the end of the input, the rest is the last piece, and `none` follows.
--| The errors are those of `next_fn` and of the reader, so the result is an open `!T`.
#[runs_script]
fn (&Scanner[]) next(next_fn ScannerNextFn) -> !?[]byte:
    return self.next(next_fn, -1)

--| Returns the next piece as `next(next_fn)` does, but cuts a piece longer than `limit` bytes at the limit. The rest
--| is read as the start of the next piece. Input from outside the program can be one piece without end, and the limit
--| bounds the memory that it takes. A negative `limit` means no limit, and 0 panics.
--| When the reader fails after part of a piece, as a connection does when its time is up, that part is returned and
--| the error comes from the next call.
#[runs_script]
fn (&Scanner[]) next(next_fn ScannerNextFn, limit int) -> !?[]byte:
    if limit == 0:
        -- Each piece would be empty, and the input would not move on.
        panic('Expected a `limit` of 1 or more, or -1 for none, found 0.')
    if self.err |err|:
        self.err = none
        return err
    var res []byte = {}
    while:
        if self.cur < self.end:
            if next_fn(self.buf.span()[self.cur..self.end])! |range|:
                size := res.len() + range.end - range.start
                -- When two reads split a `\r\n`, the piece can end with the `\r`, one byte past the limit. `next_line`
                -- drops that `\r`.
                split_cr := size == limit + 1 and range.end == range.start and res.len() > 0 and
                    res[res.len() - 1] == '\r'
                if limit >= 0 and size > limit and !split_cr:
                    if res.len() == 0:
                        self.cur += range.start
                    return self.take(res, limit)
                slice := self.buf[self.cur+range.start..self.cur+range.end]
                self.cur += range.advance_end
                if res.len() > 0:
                    return res + slice
                return slice
            -- A piece whose end is not in the buffer yet is cut only when it is more than one byte past the limit: a
            -- line of `limit` bytes can end with a `\r` whose `\n` comes in the next read.
            if limit >= 0 and res.len() + self.end - self.cur > limit + 1:
                return self.take(res, limit)
            -- Keep the partial piece and read more.
            res += self.buf[self.cur..self.end]
            self.cur = self.end
        if self.eof:
            if res.len() > 0:
                return res
            return none
        self.cur = 0
        self.end = 0
        self.read_more() !else |err|:
            if res.len() == 0:
                return err
            -- What came before the error, as Go's `bufio` gives the data before the error.
            self.err = err
            return res

-- `res` and the next bytes of the buffer, `limit` bytes in all.
-fn (&Scanner[]) take(res []byte, limit int) -> []byte:
    if res.len() >= limit:
        -- The byte past the limit goes back in front of the buffer, in its spare byte.
        rest := res[limit..] + self.buf[self.cur..self.end]
        self.buf.span()[0..rest.len()].set(rest.span())
        self.cur = 0
        self.end = rest.len()
        return res[0..limit]
    n := limit - res.len()
    piece := res + self.buf[self.cur..self.cur + n]
    self.cur += n
    return piece

--| Returns the next line without its line break (`\n`, `\r\n` or `\r`). The last line can be without one.
--| Returns `none` at the end of the input. The errors are those of the reader.
#[runs_script]
fn (&Scanner[]) next_line() -> !?[]byte:
    return self.next_line(-1)

--| Returns the next line as `next_line()` does, but cuts a line longer than `limit` bytes at the limit. The rest comes
--| as the next line, as with Python's `readline(limit)`. Use it for a server or a file whose lines can be without end.
#[runs_script]
fn (&Scanner[]) next_line(limit int) -> !?[]byte:
    next := fn(span [&]byte) -> !?NextRange:
        idx := index_newline(span) ?else:
            return none
        advance_end := idx + 1
        if span[idx] == '\r':
            if idx + 1 == span.length:
                -- A `\n` can follow in the next read.
                return none
            if span[idx + 1] == '\n':
                advance_end += 1
        return NextRange{start=0, end=idx, advance_end=advance_end}
    line := self.next(next, limit)! ?else:
        return none
    -- The input ended right after a `\r`.
    if line.len() > 0 and line[line.len() - 1] == '\r':
        return line[0..line.len() - 1]
    return line

--| A sink of bytes. `write` returns an open `!int` for the same reason as `Reader.read`.
type Writer trait:
    fn write(bytes [&const]byte) -> !int

-- TODO: Wrapper for AsSpan types.
type SpanReader

type StrReader:
    with Reader
    val str
    idx int = 0

--| Copies the next bytes of the string into `buf` and returns their number. At the end it returns 0, as a file does.
fn (&StrReader) read(buf [&]byte) -> !int:
    vlen := self.val.len()
    if self.idx == vlen:
        return 0

    local := self.val
    rest := local.span()[self.idx..]
    if rest.len() < buf.len():
        buf[0..rest.len()].set(rest)
        self.idx = vlen
        return rest.len()
    else:
        buf.set(rest[0..buf.len()])
        self.idx += buf.len()
        return buf.len()
