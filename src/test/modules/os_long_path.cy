use os
use meta
use path
use t 'test'

-- A path over 260 characters works as a short one, also on Windows, whose calls stop at 260 without `\\?\`.
root := os.make_temp_dir('cyber-long')!
top := root + '/' + 'x'.repeat(120)
long := top + '/' + 'y'.repeat(120) + '/' + 'z'.repeat(40)
t.assert(long.len() > 300)

os.create_dir_all(long)!
t.assert(os.file_exists(long))
f := long + '/f.txt'
os.write_file(f, 'long')!
os.append_file(f, '+')!
t.eq('long+', os.read_file(f)!)
t.eq(5, os.file_info(f)!.size)
os.copy_file(f, long + '/g.txt')!
os.rename(long + '/g.txt', long + '/h.txt')!
os.rename_new(long + '/h.txt', long + '/i.txt')!
os.set_file_mtime(f, 1000000000, 0)!
t.eq(1000000000, os.file_info(f)!.mtime_sec)
os.set_file_mode(f, 0o444)!
t.eq(0, os.file_info(f)!.mode && 0o200)
os.set_file_mode(f, 0o644)!
os.create_dir(long + '/sub')!

var names []str = {}
for os.read_dir(long)! |e|:
    names += e.name
names.sort()
t.eq('f.txt,i.txt,sub', names.join(','))

t.assert(os.disk_usage(long)!.total > 0)
os.remove_dir(long + '/sub')!
os.remove_file(long + '/i.txt')!
t.assert(!os.file_exists(long + '/i.txt'))

-- A relative path that is short, in a directory whose path is long, is as long as the two together.
rel := path.relative(os.cwd()!, long) ?else ''
if rel.len() > 0:
    t.eq('long+', os.read_file(rel + '/f.txt')!)

-- `/` and `\` both work on Windows, and `..` is read before the path gets long.
if meta.system() == .windows:
    t.eq('long+', os.read_file(long.replace('/', '\\') + '\\f.txt')!)
    t.eq('long+', os.read_file(long + '/../' + 'z'.repeat(40) + '/f.txt')!)

os.remove_dir_all(top)!
t.assert(!os.file_exists(top))
os.remove_dir_all(root)!

--cytest: pass
