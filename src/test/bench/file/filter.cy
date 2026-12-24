use os
use path

-- Reads a file of 50,000 lines, keeps the lines that contain a word and writes them to another file, as `grep` does.
fn run(src str, dst str) -> !str:
    kept := []str{}
    for os.read_file(src)!.lines() |line|:
        if line.contains('error'):
            kept += line
    os.write_file(dst, kept.join('\n'))!
    return '%{kept.len()} %{os.read_file(dst)!.len()}'

fn remove_files(dir str, src str, dst str) -> !void:
    os.remove_file(src)!
    os.remove_file(dst)!
    os.remove_dir(dir)!

dir := os.make_temp_dir('cyber-bench-')!
src := path.join({dir, 'in.log'})
dst := path.join({dir, 'out.log'})
lines := []str{}
for 0..50000 |i|:
    lines += if (i % 7 == 0) '%{i} error: disk is full' else '%{i} info: request done'
os.write_file(src, lines.join('\n'))!

var first float = 0
var best float = 0
result := ''
for 0..10 |round|:
    start := os.now()!
    result = run(src, dst) !else |err|:
        remove_files(dir, src, dst) !else:
            pass
        panic('Cannot filter the file: %{err}')
    ms := float(os.now()! - start) / 1000000
    if round == 0:
        first = ms
        best = ms
    if ms < best:
        best = ms

remove_files(dir, src, dst)!

print('time: %{first}')
print('best: %{best}')
print(result)
