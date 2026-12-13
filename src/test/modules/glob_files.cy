use meta
use t 'test'
use glob
use os
use path

-- glob: sorted paths that fit, relative to the current directory or absolute.
-- The paths that `glob` gives have `/`, on Windows too.
groot := os.make_temp_dir('cy-glob-')!.replace('\\', '/')
for {'a.cy', 'b.zig', 'c.txt', '.hidden.cy', 'sub/d.cy', 'sub/deep/e.cy', '.git/f.cy', 'sub/.cache/g.cy'} |name|:
    os.create_dir_all(path.dir(groot + '/' + name))!
    os.write_file(groot + '/' + name, '')!
t.eq({groot + '/a.cy'}, glob.glob(groot + '/*.cy'))
if meta.system() == .windows:
    -- `\` is a separator there, and `C:/` a root.
    t.eq({groot + '/a.cy'}, glob.glob(groot.replace('/', '\\') + '\\*.cy'))
    t.eq(true, glob.match('C:\\a\\*.cy', 'C:/a/b.cy'))
t.eq({groot + '/a.cy', groot + '/b.zig'}, glob.glob(groot + '/*.{cy,zig}'))
t.eq({groot + '/a.cy', groot + '/sub/d.cy', groot + '/sub/deep/e.cy'}, glob.glob(groot + '/**/*.cy'))
t.eq({groot + '/.hidden.cy'}, glob.glob(groot + '/.*.cy'))
t.eq({groot + '/.git/f.cy'}, glob.glob(groot + '/.git/*'))
t.eq({groot + '/sub/'}, glob.glob(groot + '/s*/'))
t.eq({groot + '/sub/deep'}, glob.glob(groot + '/sub/de?p'))
t.eq({groot + '/c.txt'}, glob.glob(groot + '/c.txt'))
t.eq(0, glob.glob(groot + '/none/*').len())
t.eq(0, glob.glob(groot + '/x.txt').len())
here := os.cwd()!
os.chdir(groot)!
t.eq({'sub/d.cy', 'sub/deep/e.cy'}, glob.glob('sub/**/*.cy'))
t.eq({'a.cy', 'b.zig', 'c.txt', 'sub'}, glob.glob('*'))
os.chdir(here)!
os.remove_dir_all(groot)!

-- `**` at the end gives the files too; a link that points nowhere is found by its name.
g2 := os.make_temp_dir('cy-glob2-')!.replace('\\', '/')
os.create_dir_all(g2 + '/a/b')!
os.write_file(g2 + '/a/x.cy', '')!
os.write_file(g2 + '/a/b/y.cy', '')!
t.eq({g2 + '/a', g2 + '/a/b', g2 + '/a/b/y.cy', g2 + '/a/x.cy'}, glob.glob(g2 + '/a/**'))
t.eq(glob.glob(g2 + '/**/*.cy'), glob.glob(g2 + '/**/**/**/*.cy'))
if meta.system() != .windows:
    os.symlink(g2 + '/none', g2 + '/broken')!
    t.eq({g2 + '/broken'}, glob.glob(g2 + '/broken'))
    t.eq({g2 + '/broken'}, glob.glob(g2 + '/brok*'))
os.remove_dir_all(g2)!

--cytest: pass
