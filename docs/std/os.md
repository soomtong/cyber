# os

Files, directories, environment variables, command line arguments, stdin and other programs. Use it where a shell
script uses commands and redirections. For path strings use [path](path.md), and to find files by pattern use
[glob](glob.md).

```cy
use os
use test

os.create_dir_all('out/2026')!
os.write_file('out/2026/report.txt', 'b\na\n')!
text := os.read_file('out/2026/report.txt')!
sorted := os.cmd({'sort'}).stdin(text).read()!
test.eq('a\nb\n', sorted)
os.remove_dir_all('out')!
test.eq(false, os.file_exists('out'))
```

## API

| Name | What it does |
| --- | --- |
| `read_file(p)`, `write_file(p, s)`, `append_file(p, s)` | Whole-file text. `*_bytes` variants take and give bytes. |
| `open_file(p, mode)`, `create_file(p)` | A `File` that closes when it goes away. |
| `read_dir(p)`, `open_dir(p)!.walk()` | One directory, or the whole tree under it. |
| `create_dir_all`, `remove_file`, `remove_dir_all`, `copy_file` | Like `mkdir -p`, `rm`, `rm -r`, `cp`. |
| `rename(a, b)`, `rename_new(a, b)` | `mv`. `rename_new` never replaces. |
| `file_info(p)`, `link_info(p)`, `file_exists(p)` | Size, kind, times. `link_info` does not follow a link. |
| `args()`, `parse_args(opts)`, `exit(code)` | The command line and the exit status. |
| `get_env`, `set_env`, `home_dir`, `cache_dir`, `make_temp_dir` | The environment and the usual directories. |
| `load_env_file(path)`, `parse_env(text)` | A `.env` file. Set variables keep their values unless `{override: true}`. |
| `read_line`, `input(prompt)`, `read_stdin`, `stdin_lines` | Standard input. |
| `cmd(args)`, `which(name)` | Another program. `.run()`, `.read()`, `.run_status()`, `.start()`, `.detach()`, `.pipe()`. `which` finds it in `PATH`. |
| `cmd(args).start_pty(opts)` | A `Pty`: the program in a pseudo terminal, with `read`, `write`, `resize`, `wait`. |
| `trap(signals)`, `watch(path)` | Catch Ctrl-C and `kill`, or wait for file changes. |
| `uptime`, `memory`, `process_memory`, `disk_usage(p)`, `load_avg`, `user` | What the system tells about itself. |

`cyber doc --api os` prints every signature.

## Gotchas

A failed call returns an `os.Error` value such as `error.NotFound`. It does not print and go on as a shell does. `!`
at the top level panics. `!else` handles it, and `!else none` turns a missing file into `none`.

```cy
use os
use test

test.eq(error.NotFound, os.read_file('missing').unwrap_error())
info := os.file_info('missing') !else none
test.assert(info == none)
test.eq(error.NotFound, os.write_file('no/such/dir/a.txt', 'x').unwrap_error())
```

There is no shell. `$HOME`, `*`, `~`, `|` and `>` reach the program as plain text. Use `get_env`, `glob.glob`,
`home_dir`, `pipe` and `stdout_file` instead. `os.cmd({'sh', '-c', script})` runs a shell, and then text from outside
must not be part of `script`.

`read()` keeps the final line break, unlike `$(...)`. When the program fails, `read()` returns `error.ExitStatus` and
the output is lost. `run_status()` gives the exit code, stdout and stderr, and an exit code other than 0 is not an
error there.

```cy
use os
use test

test.eq('$HOME *\n', os.cmd({'echo', '$HOME', '*'}).read()!)
test.eq(error.ExitStatus, os.cmd({'false'}).read().unwrap_error())
test.eq(1, os.cmd({'false'}).run_status()!.code)
```

A command has no time limit unless you add `timeout(d)`. Captured stdout and stderr are limited to 10 MiB each
(`error.TooBig`). Without `stdin(text)` or `stdin_file`, `read` and `run_status` give the program an empty input,
while `run` passes on the stdin of the script. `os.exec` panics when the program cannot be started, so prefer `cmd`.

A `Pty` echoes what `write` sends, so the input comes back in `read`, and its line breaks are `\r\n`. `read` gives
chunks, not lines: wait for a prompt with `read(timeout)` in a loop. On Linux a program that leaves a process behind keeps
the output open, but `wait` returns when the program itself ends. On Windows the pseudo console (ConPTY) adds escape sequences of its own, and a batch
file is `error.InvalidArgument`.

`os.args()[0]` is the script. `parse_args` names have no hyphen, and a value needs `=`: with `-min 3`, `min` is `''`
and `3` is a plain argument. `--min=3` and an unknown option print a message and exit with status 2.

`get_env` returns `none` for a variable that is not set and `''` for one that is set to nothing. `get_env_all` works
only on Windows and panics elsewhere. `load_env_file` does not expand `${NAME}`, and a file with a syntax error sets
nothing.

`write_file` empties the file and then writes, so a script that stops halfway leaves a partial file. Write to a
second name and `rename` it over the first. `rename` replaces a file without a question and does not cross file
systems (`error.CrossesDevices`). `File.write` can write less than you give it. Use `write_all`.

`read_file` returns `error.Unicode` for text that is not UTF-8. Use `read_file_bytes` for binary files.

`read_dir` sorts by bytes, so `B` comes before `a`. A walk keeps the order of the OS and includes hidden files.

```cy
use os
use test

os.create_dir('d')!
os.write_file('d/a', '')!
os.write_file('d/B', '')!
names := []str{}
for os.read_dir('d')! |e|:
    names += e.name
test.eq('B a', names.join(' '))
```

`file_exists` is true for a directory and false for a link that points nowhere. `resolve_path` works only for a path
that exists. `FileInfo.mode` has more than the permission bits, so mask it with `&& 0o777`.

`os.exit` ends the process at once. Remove temporary directories and finish your output files before you call it.

`os.sleep` takes nanoseconds as an `int`. Prefer `time.sleep` with a `Duration` ([time](time.md)).

On Windows only the `interrupt` signal arrives, and making a symbolic link needs Developer Mode or a privilege.

## Real programs

- [copy_tree.cy](../../examples/copy_tree.cy): keeps a copy of a tree in step, with a walk, `file_info` and
  `set_file_mtime`.
- [bulk_rename.cy](../../examples/bulk_rename.cy): renames many files without replacing one, and undoes a failure.
- [dup_finder.cy](../../examples/dup_finder.cy): a walk that goes on past directories it cannot read.
- [parallel_jobs.cy](../../examples/parallel_jobs.cy): several commands at once with `Cmd.start`.
- [ip_country.cy](../../examples/ip_country.cy): a cache under `cache_dir`, replaced in one `rename`.
- [log_stats.cy](../../examples/log_stats.cy): reads files or stdin, line by line.

From [examples/ip_country.cy](../../examples/ip_country.cy):
```cy
fn save(path str, ranges &[]Range) -> !void:
    var lines []str = {}
    for ranges |&r|:
        lines += '%{r.first} %{r.last} %{r.country} %{r.registry}'
    os.write_file(path + '.new', lines.join('\n'))!
    os.rename(path + '.new', path)!
```

From [examples/parallel_jobs.cy](../../examples/parallel_jobs.cy):
```cy
start := time.monotonic()
procs := Array[os.Process]{}
for jobs |job|:
    p := job.start()!
    print('started pid %{p.pid()}')
    procs.append(p)
```

## See also

[Running programs](../docs.md#running-programs), [Files and directories](../docs.md#files-and-directories),
[Signals](../docs.md#signals), [Watching files](../docs.md#watching-files) and
[OS errors](../docs.md#os-errors) in the manual, [io](io.md), [path](path.md) and [glob](glob.md).
