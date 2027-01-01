use semver
use t 'test'

-- parse: the three numbers, the pre-release and the build.
v := semver.parse('1.4.2-rc.1+sha.5114f85')!
t.eq(1, v.major)
t.eq(4, v.minor)
t.eq(2, v.patch)
t.eq('rc.1', v.pre)
t.eq('sha.5114f85', v.build)
t.eq('1.4.2-rc.1+sha.5114f85', '%{v}')
t.eq(true, v.is_prerelease())
t.eq('1.2.3', semver.parse(' v1.2.3\n')!.text())
t.eq('0.0.0', semver.parse('0.0.0')!.text())
t.eq('1.0.0-x-y.0a.--', semver.parse('1.0.0-x-y.0a.--')!.text())

fn invalid(s str, msg str):
    var d semver.Diag = {}
    t.eq(error.Syntax, semver.parse(s, &&d).unwrap_error())
    t.eq(msg, d.msg)
    t.eq(false, semver.is_valid(s))

invalid('1.2', 'Expected a version such as `1.2.3`, found `1.2`.')
invalid('', 'Expected a version such as `1.2.3`, found ``.')
invalid('1.2.3.4', 'Expected a version such as `1.2.3`, found `1.2.3.4`.')
invalid('a.b.c', 'Expected a version such as `1.2.3`, found `a.b.c`.')
invalid('1.2.3beta', 'Expected a version such as `1.2.3`, found `1.2.3beta`.')
invalid('01.2.3', 'A number in `01.2.3` starts with 0.')
invalid('1.2.3-01', 'The pre-release number `01` in `1.2.3-01` starts with 0.')
invalid('1.2.3-', 'An identifier after `-` in `1.2.3-` is empty.')
invalid('1.2.3-a..b', 'An identifier after `-` in `1.2.3-a..b` is empty.')
invalid('1.2.3+', 'An identifier after `+` in `1.2.3+` is empty.')
invalid('1.2.3-a_b', 'Expected a version such as `1.2.3`, found `1.2.3-a_b`.')
invalid('99999999999999999999.0.0', 'A number in `99999999999999999999.0.0` is larger than 2^53 - 1.')
invalid('9007199254740992.0.0', 'A number in `9007199254740992.0.0` is larger than 2^53 - 1.')
invalid('v1.2.3.4', 'Expected a version such as `1.2.3`, found `v1.2.3.4`.')
invalid('V1.2.3', 'Expected a version such as `1.2.3`, found `V1.2.3`.')
-- The largest numbers, and the next version of them.
big := semver.parse('9007199254740991.9007199254740991.9007199254740991')!
t.eq('9007199254740991.9007199254740991.9007199254740992', big.next_patch().text())
-- A leading zero is fine in build metadata.
t.eq('01', semver.parse('1.2.3+01')!.build)

-- Precedence, as the example of SemVer 2.0.0 section 11 lists it.
list := {'1.0.0-alpha', '1.0.0-alpha.1', '1.0.0-alpha.beta', '1.0.0-beta', '1.0.0-beta.2', '1.0.0-beta.11',
    '1.0.0-rc.1', '1.0.0', '1.0.1', '1.1.0', '2.0.0'}
for 0..list.len() - 1 |i|:
    a := semver.parse(list[i])!
    b := semver.parse(list[i + 1])!
    t.eq(-1, semver.order(a, b))
    t.eq(1, semver.order(b, a))
    t.eq(true, a < b)
    t.eq(true, a <= b)
    t.eq(true, b > a)
    t.eq(true, b >= a)
    t.eq(false, a == b)
t.eq(true, semver.parse('1.2.3+a')! == semver.parse('1.2.3+b')!)
t.eq(0, semver.order(semver.parse('1.2.3')!, semver.parse('1.2.3+b')!))
t.eq(true, semver.parse('1.2.10')! > semver.parse('1.2.9')!)
t.eq(true, semver.parse('1.0.0-10')! > semver.parse('1.0.0-9')!)
-- A version made by hand with a leading zero still orders by number.
t.eq(true, semver.Version{major: 1, pre: '01'} < semver.Version{major: 1, pre: '2'})

var vs []semver.Version = {}
for {'1.10.0', '1.2.0', '1.2.0-rc.1', '0.9.9'} |s|:
    vs += semver.parse(s)!
vs.sort(|a, b| a < b)
t.eq('0.9.9 1.2.0-rc.1 1.2.0 1.10.0', '%{vs[0]} %{vs[1]} %{vs[2]} %{vs[3]}')

-- next_*.
t.eq('2.0.0', semver.parse('1.4.2')!.next_major().text())
t.eq('1.5.0', semver.parse('1.4.2')!.next_minor().text())
t.eq('1.4.3', semver.parse('1.4.2+b')!.next_patch().text())
t.eq('1.4.2', semver.parse('1.4.2-rc.1')!.next_patch().text())
t.eq('1.5.0', semver.parse('1.4.2-rc.1')!.next_minor().text())
t.eq('1.5.0', semver.parse('1.5.0-rc.1')!.next_minor().text())
t.eq('2.0.0', semver.parse('2.0.0-rc.1')!.next_major().text())

-- Ranges that hold, from the tests of npm's node-semver.
yes := {
    {'1.0.0 - 2.0.0', '1.2.3'}, {'1.2.3-pre+asdf - 2.4.3-pre+asdf', '1.2.3'}, {'1.2 - 2.3', '2.3.9'},
    {'*', '1.2.3'}, {'', '1.0.0'}, {'x', '1.2.3'}, {'||', '1.3.4'},
    {'>=1.0.0', '1.0.0'}, {'>1.0.0', '1.0.1'}, {'<=2.0.0', '2.0.0'}, {'<2.0.0', '1.9999.9999'},
    {'>= 1.0.0', '1.0.0'}, {'>=   1.0.0', '1.0.0'}, {'0.1.20 || 1.2.4', '1.2.4'}, {'>=0.2.3 || <0.0.1', '0.0.0'},
    {'2.x.x', '2.1.3'}, {'1.2.x || 2.x', '2.1.3'}, {'2.*.*', '2.1.3'}, {'1.2.x', '1.2.0'},
    {'~2.4', '2.4.5'}, {'~>3.2.1', '3.2.2'}, {'~1', '1.2.3'}, {'~> 1', '1.2.3'}, {'~1.0', '1.0.2'},
    {'~v0.5.4-pre', '0.5.5'}, {'~v0.5.4-pre', '0.5.4'}, {'~1.2.1 >=1.2.3', '1.2.3'},
    {'>=1', '1.0.0'}, {'<1.2', '1.1.1'}, {'>1.2', '1.3.0'}, {'<=1.2', '1.2.9'},
    {'=0.7.x', '0.7.2'}, {'<=0.7.x', '0.7.2'}, {'>=0.7.x', '0.7.2'}, {'1', '1.9.0'}, {'1.2', '1.2.9'},
    {'^1.2.3', '1.8.1'}, {'^0.1.2', '0.1.2'}, {'^0.1', '0.1.9'}, {'^0.0.1', '0.0.1'}, {'^1.2', '1.4.2'},
    {'^0', '0.9.0'}, {'^0.0', '0.0.9'}, {'^x', '1.2.3'}, {'^1.2.3+build', '1.2.3'},
    {'^1.2.3-alpha', '1.2.3-pre'}, {'^1.2.0-alpha', '1.2.0-pre'}, {'^0.0.1-alpha', '0.0.1-beta'},
    {'>=1.2.4-beta', '1.2.4-rc.1'}, {'1.2.3-beta', '1.2.3-beta'}, {'=1.2.3', '1.2.3+build'},
    {'^0.0.x', '0.0.5'}, {'~0', '0.9.0'}, {'>=1.2.3-beta <1.2.3', '1.2.3-rc'}, {'^1.2.3-beta.2', '1.2.3-beta.10'},
    {'1 || || 2', '2.0.0'}, {'1.*.*', '1.5.0'}, {'x.x', '3.0.0'}, {'=v1.2.3', '1.2.3'}, {'^ 1', '1.9.0'},
    {'>9007199254740990', '9007199254740991.0.0'},
}
for yes |c|:
    if !semver.satisfies(c[1], c[0])!:
        panic('`%{c[1]}` should be in `%{c[0]}`.')

-- Ranges that do not hold, and pre-releases that a range does not name.
no := {
    {'1.0.0 - 2.0.0', '2.2.3'}, {'1.2.3+asdf - 2.4.3+asdf', '1.2.3-pre.2'}, {'1.2 - 2.3', '2.4.0'},
    {'^1.2.3+build', '2.0.0'}, {'^1.2.3', '1.2.3-pre'}, {'^1.2', '1.2.0-pre'}, {'>1.2', '1.3.0-beta'},
    {'<=1.2.3', '1.2.3-beta'}, {'^1.2.3', '1.2.3-beta'}, {'=0.7.x', '0.7.0-asdf'}, {'>=0.7.x', '0.7.0-asdf'},
    {'~1.2.1 >=1.2.3', '1.2.2'}, {'~1.2.1 =1.2.3', '1.2.2'}, {'>1.2', '1.2.8'}, {'^1.2.3', '2.0.0-alpha'},
    {'^1.2.3', '1.2.2'}, {'^1.2', '1.1.9'}, {'*', '1.3.0-beta'}, {'<2.0.0', '2.0.0-beta'}, {'<1.2', '1.2.0-rc.1'},
    {'^0.1.2', '0.2.0'}, {'^0.0.1', '0.0.2'}, {'^0', '1.0.0'}, {'~1.2', '1.3.0'}, {'~1', '2.0.0'},
    {'>=1.2.4-beta', '1.2.5-rc.1'}, {'^1.2.3-alpha', '1.2.4-pre'}, {'>*', '1.0.0'}, {'<*', '0.0.0'},
    {'2.x', '3.0.0'}, {'1.2.3', '1.2.4'}, {'^0.0.x', '0.1.0'}, {'~0', '1.0.0'}, {'^1.2.3-beta.2', '1.2.3-beta.1'},
}
for no |c|:
    if semver.satisfies(c[1], c[0])!:
        panic('`%{c[1]}` should not be in `%{c[0]}`.')

-- A Range to test many versions, and the one to install.
r := semver.parse_range(' >=1.2 <2 || ^3 ')!
t.eq('>=1.2 <2 || ^3', r.text())
t.eq(true, r.has(semver.parse('3.4.0')!))
t.eq(false, r.has(semver.parse('2.0.0')!))
t.eq(true, semver.satisfies(semver.parse('1.5.0')!, '^1'))
tags := {'v1.2.0', 'v1.10.1', 'v2.0.0', 'latest', 'v1.11.0-rc.1'}
t.eq('1.10.1', semver.max_satisfying(tags[..], '^1.2')!.?.text())
t.eq(true, semver.max_satisfying(tags[..], '^4')! == none)
t.eq('1.10.0', semver.max_satisfying(vs[..], '*')!.?.text())

fn bad_range(s str, msg str):
    var d semver.Diag = {}
    t.eq(error.Syntax, semver.parse_range(s, &&d).unwrap_error())
    t.eq(msg, d.msg)

bad_range('^1.2.3.4', 'Expected a version such as `1.2.3`, `1.2` or `1.x`, found `1.2.3.4`.')
bad_range('>=abc', 'Expected a version such as `1.2.3`, `1.2` or `1.x`, found `abc`.')
bad_range('1.2 -', 'A hyphen range is written `1.2.3 - 2.3.4`, alone in its set, in `1.2 -`.')
bad_range('1.2 - 2 - 3', 'A hyphen range is written `1.2.3 - 2.3.4`, alone in its set, in `1.2 - 2 - 3`.')
bad_range('>=01.2', 'A number in `01.2` starts with 0.')
bad_range('>=', 'Expected a version after `>=`.')
bad_range('1.x.3', 'Expected a version such as `1.2.3`, `1.2` or `1.x`, found `1.x.3`.')
bad_range('x.1garbage', 'Expected a version such as `1.2.3`, `1.2` or `1.x`, found `x.1garbage`.')
bad_range('1.2.x.4', 'Expected a version such as `1.2.3`, `1.2` or `1.x`, found `1.2.x.4`.')
bad_range('^9007199254740992', 'A number in `9007199254740992` is larger than 2^53 - 1.')
bad_range('1.2.3 - 2 >1', 'A hyphen range is written `1.2.3 - 2.3.4`, alone in its set, in `1.2.3 - 2 >1`.')
t.eq(error.Syntax, semver.max_satisfying(tags[..], '^1.x.2').unwrap_error())
t.eq(error.Syntax, semver.satisfies('1.2', '*').unwrap_error())
t.eq(error.Syntax, semver.satisfies('1.2.3', '>=x.y').unwrap_error())

--cytest: pass
