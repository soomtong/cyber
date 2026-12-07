use t 'test'
use hash
use os

-- A file, read in blocks of 64 KiB: one block and a part.
dir := os.make_temp_dir('cy-hash-')!
path := dir + '/f.bin'
data := 'xyz'.repeat(30000)
os.write_file(path, data)!
t.eq(hash.sha256(data), hash.file(.sha256, path)!)
os.write_file(path, '')!
t.eq(hash.sha256(''), hash.file(.sha256, path)!)
t.eq(error.NotFound, hash.file(.sha256, dir + '/none').unwrap_error())
t.eq(error.IsADirectory, hash.file(.sha256, dir).unwrap_error())
os.remove_dir_all(dir)!

--cytest: pass
