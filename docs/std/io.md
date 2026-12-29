# io

The `Reader` and `Writer` traits, and `Scanner`, which reads lines or other pieces from a reader. Use it to read a
large file or a connection a line at a time. For a whole small file, `os.read_file` is enough, and for stdin,
`os.stdin_lines` ([os](os.md)).

```cy
use io
use os
use test

os.write_file('app.log', 'start\r\nstop\n')!
file := os.open_file('app.log')!
scanner := io.Scanner(&file)
lines := []str{}
while scanner.next_line()! |line|:
    lines += str.from_utf8(line)!
test.eq('start,stop', lines.join(','))
```

## API

| Name | What it does |
| --- | --- |
| `Reader` | A trait with `read(buf) -> !int`, which returns 0 at the end. `os.File` and `net.Conn` are readers. |
| `Writer` | A trait with `write(bytes) -> !int`. |
| `Reader(s)` | A reader over a `str`, for tests and for text that you already have. |
| `Scanner(&reader)`, `Scanner(&reader, size)` | A buffered scanner. `size` is the buffer size (8192 by default). |
| `s.next_line()`, `s.next_line(limit)` | The next line as bytes, without its break, or `none` at the end. |
| `s.next(fn)`, `s.next(fn, limit)` | The next piece that your function finds in the buffer. |
| `index_newline(buf)` | The index of the first `\n` or `\r`, or `none`. |

`cyber doc --api io` prints every signature.

## Gotchas

`next_line` returns bytes (`[]byte`), not a `str`. `str.from_utf8(line)` checks the UTF-8, `str.from_utf8_lossy`
replaces bad bytes, and `str(line)` does not check at all.

A line has no size limit unless you give one, so input without a line break can take all the memory. Give
`next_line(limit)` for input from outside. The rest of a long line comes as the next line, without any mark. A `limit`
of 0 panics.

The second argument of `Scanner` is the size of its buffer, not a limit on the line.

A lone `\r` ends a line too, not only `\n` and `\r\n`.

```cy
use io
use test

source := io.Reader('abcdef\rgh')
scanner := io.Scanner(&source, 2)
lines := []str{}
while scanner.next_line(4)! |line|:
    lines += str.from_utf8(line)!
test.eq('abcd|ef|gh', lines.join('|'))
```

A `Scanner` borrows its reader, so the reader needs a variable of its own that lives as long as the scanner. The
scanner reads ahead into its buffer. Do not read the reader directly while you use the scanner, or bytes are missed.

```cy
use io
use os
use test

os.write_file('two.txt', 'one\ntwo\n')!
file := os.open_file('two.txt')!
scanner := io.Scanner(&file)
_ = scanner.next_line()!
test.eq(0, file.read_all()!.len())
```

A `Scanner` is not used with `for`. Use `while scanner.next_line()! |line|:`.

`os.File.read_line` reads one byte at a time from a file, so use a `Scanner` for many lines.

## Real programs

- [log_stats.cy](../../examples/log_stats.cy): reads large log files a line at a time.
- [port_scanner.cy](../../examples/port_scanner.cy): reads the greeting of a server with a limit and a timeout.
- [ip_country.cy](../../examples/ip_country.cy): reads a request head with a line limit in its demo server.
- [site_checker.cy](../../examples/site_checker.cy): reads a request from a connection, line by line, until the empty
  line.

From [examples/port_scanner.cy](../../examples/port_scanner.cy):
```cy
fn greeting(conn &net.Conn) -> str:
    conn.set_timeout(GreetTime) !else return ''
    lines := io.Scanner(conn, GreetLimit)
    line := lines.next_line(GreetLimit) !else return ''
    return str.from_utf8_lossy(line ?else return '').escape().trim()
```

## See also

[Main function](../docs.md#main-function) for stdin and [TCP connections](../docs.md#tcp-connections) in the manual,
[os](os.md) and [net](net.md).
