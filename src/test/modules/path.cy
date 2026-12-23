use t 'test'
use meta
use path

t.eq(path.join('a', 'b'), 'a/b')
t.eq(path.join('a/', '/b'), 'a/b')
t.eq(path.join('/a', '../b'), '/b')
t.eq(path.join('', 'b'), 'b')
t.eq(path.join('', ''), '')
t.eq(path.join({'a', 'b', 'c.txt'}), 'a/b/c.txt')
t.eq(path.join('src', 'std/path.cy'), 'src/std/path.cy')

t.eq(path.normalize(''), '.')
t.eq(path.normalize('.'), '.')
t.eq(path.normalize('/'), '/')
t.eq(path.normalize('//'), '/')
t.eq(path.normalize('a//b/./../c/'), 'a/c')
t.eq(path.normalize('../a/..'), '..')
t.eq(path.normalize('../../a'), '../../a')
t.eq(path.normalize('/../a'), '/a')
t.eq(path.normalize('a/..'), '.')

t.eq(path.base(''), '.')
t.eq(path.base('/'), '/')
t.eq(path.base('a'), 'a')
t.eq(path.base('a/b/'), 'b')
t.eq(path.base('/a/b.txt'), 'b.txt')

t.eq(path.dir(''), '.')
t.eq(path.dir('a'), '.')
t.eq(path.dir('/'), '/')
t.eq(path.dir('/a'), '/')
t.eq(path.dir('a/b/'), 'a')
t.eq(path.dir('a/b/c.txt'), 'a/b')
t.eq(path.dir('a//b'), 'a')

t.eq(path.ext('a/b.tar.gz'), '.gz')
t.eq(path.ext('a/b'), '')
t.eq(path.ext('.bashrc'), '')
t.eq(path.ext('a.'), '.')
t.eq(path.ext('..'), '')
t.eq(path.ext('a.d/b'), '')

t.eq(path.stem('a/b.tar.gz'), 'b.tar')
t.eq(path.stem('.bashrc'), '.bashrc')
t.eq(path.stem('a/b'), 'b')

t.assert(path.is_absolute('/usr'))
t.assert(!path.is_absolute('usr'))
t.assert(!path.is_absolute(''))

-- relative: the path from a directory to a target, by the strings only.
t.eq('../c/d', path.relative('a/b', 'a/c/d').?)
t.eq('.', path.relative('/a/b', '/a/b/').?)
t.eq('b/c', path.relative('/a', '/a/b/c').?)
t.eq('../..', path.relative('a/b/c', 'a').?)
t.eq('../../b', path.relative('a', '../b').?)
t.eq('x', path.relative('.', 'x').?)
t.eq('x', path.relative('', 'x').?)
t.eq('..', path.relative('/a', '/').?)
t.eq(true, path.relative('/a', 'b') == none)
t.eq(true, path.relative('a', '/b') == none)
t.eq(true, path.relative('../x', 'y') == none)

-- On Windows `\` separates too, and a drive is a root.
if meta.system() == .windows:
    t.eq('src/a.cy', path.relative('C:\\tmp\\x', 'C:/tmp/x/src/a.cy').?)
    t.eq('../y', path.relative('C:/tmp/x', 'C:\\tmp\\y').?)
    t.eq(true, path.relative('C:/a', 'D:/a') == none)
    t.eq(true, path.relative('a', 'C:/a') == none)
    t.eq('.', path.relative('c:/a', 'C:/a').?)
    t.eq('../b', path.relative('C:/a', 'C:/../b').?)
    t.eq(true, path.relative('C:', 'C:/a') == none)
    t.eq(true, path.relative('C:../x', 'C:y') == none)
    t.eq('b', path.relative('//s/sh/a', '//s/sh/a/b').?)
    t.eq(true, path.relative('//s1/sh/a', '//s2/sh/a') == none)
else:
    t.eq('../a\\b', path.relative('x', 'a\\b').?)

--cytest: pass
