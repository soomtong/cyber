# archive

Reads and writes tar and zip archives: `.tar`, `.tar.gz` (`.tgz`) and `.zip` both ways, and `.tar.zst` and `.tar.xz`
for reading. Use it for backups, release bundles and downloads. The files go through as streams. For one compressed
file without an archive, use `compress`.

```cy
use archive
use os
use test

dir := os.make_temp_dir('doc-archive')!
os.write_file(dir + '/notes.txt', 'hello\n')!
archive.create(dir + '/b.tar.gz', {'notes.txt'}, {base: dir})!
archive.extract(dir + '/b.tar.gz', dir + '/out')!
test.eq('hello\n', os.read_file(dir + '/out/notes.txt')!)
os.remove_dir_all(dir)!
```

## API

| Name | What it does |
| --- | --- |
| `create(dest, paths)`, `create(dest, paths, opts)` | Writes the files and directories of `paths`. |
| `extract(src, dest)`, `extract(src, dest, opts)` | Unpacks into `dest`, with the checks below. |
| `list(src)` | The `[]Entry` of an archive. |
| `open(src)` | A `Reader`: `next()` gives the `?Entry`, `read()` and `read_part()` its content. |
| `writer(dest)`, `writer(dest, opts)` | A `Writer`: `add_path`, `add_bytes`, `add_dir`, then `finish()`. |
| `Entry` | `name`, `kind`, `size`, `mode`, `mtime` (seconds), `link`. |
| `ExtractOptions` | `max_size` (4 GiB), `max_entries` (100000), `links` (`.inside` or `.skip`). |
| `CreateOptions` | `format`, `base`, `level` (1 to 9), `mtime`. |

`cyber doc --api archive` prints every signature.

## Gotchas

`extract` refuses an entry that would reach outside `dest` with `error.UnsafePath`: an absolute name, a `..` part, a
path through a link, and a link whose target is outside. It stops at that entry, and the entries before it stay. A
file already at the path of an entry is replaced.

```cy
use archive
use os
use test

dir := os.make_temp_dir('doc-archive')!
os.write_file(dir + '/a.txt', 'a')!
archive.create(dir + '/a.zip', {'a.txt'}, {base: dir})!
os.write_file(dir + '/a.txt', 'old')!
archive.extract(dir + '/a.zip', dir)!
test.eq('a', os.read_file(dir + '/a.txt')!)
os.remove_dir_all(dir)!
```

The limits of `extract` are for the files of the archive together. An archive from outside deserves smaller ones.

```cy
use archive
use os
use test

dir := os.make_temp_dir('doc-archive')!
os.write_file(dir + '/big.txt', 'x'.repeat(5000))!
archive.create(dir + '/big.tar', {'big.txt'}, {base: dir})!
test.assert(archive.extract(dir + '/big.tar', dir + '/out', {max_size: 1000}) == error.TooBig)
os.remove_dir_all(dir)!
```

The names of `create` are the paths as given, without a `/` or `./` at the start, and a path with `..` is
`error.InvalidArgument`. Give `base` to archive a directory without its own path in the names.

The format of `create` and `writer` follows the name of `dest`. Another name needs `format`, and zstd and xz are read
only: `format: .tar_xz` is `error.Unsupported`.

A zip holds the file that a link points to, and skips a link to nothing: many unzip programs make no links. A tar
keeps links as links. A zip is at most 4 GiB and 65534 entries (no zip64): more is `error.TooBig`.

xz unpacks a whole block at a time, and a block past 1 GiB is `error.TooBig`. `xz` without `-T` writes one block for
the whole file: pack a large `.tar.xz` with `xz -T0`, or use gzip or zstd.
