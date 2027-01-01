--| Semantic versions (SemVer 2.0.0) and npm version ranges: read the version of a tool, check it against what a script
--| needs, and pick the newest release that fits:
--| ```cy
--| use semver
--|
--| v := semver.parse('1.4.2-rc.1')!
--| print(v.major)                                   --> 1
--| print(v < semver.parse('1.4.2')!)                --> true
--| print(semver.satisfies(v, '^1.2'))               --> false
--| print(semver.satisfies('1.4.2', '>=1.2 <2')!)    --> true
--| ```
--| Versions compare by the precedence of SemVer 2.0.0 section 11: the numbers, then a version with a pre-release is
--| lower than the one without, and pre-release identifiers compare one by one, numbers as numbers. Build metadata
--| (`+sha.5114f85`) does not count, so `==` is true for two versions that differ only in it.
--| A range is written as npm and Bun write it: `1.2.3`, `=1.2.3`, `>1.2`, `>=1.2.3 <2`, `^1.2`, `~1.2.3`, `1.x`, `*`,
--| `1.2 - 2.3` and `||` between sets.

--| A version that `parse` read. `pre` and `build` are the dot-separated identifiers after `-` and `+`, without them.
type Version:
    with Display
    major int
    minor int = 0
    patch int = 0
    --| The pre-release, such as `rc.1`, or `''`.
    pre   str = ''
    --| The build metadata, such as `sha.5114f85`, or `''`. It does not count for order.
    build str = ''

type ParseError error:
    --| The text is not a version or a range.
    case Syntax

--| Why `parse` or `parse_range` failed.
type Diag:
    msg str = ''

--| The largest number of a version, 2^53 - 1, as npm allows. A number past it is `error.Syntax`.
const max_number = 9007199254740991

--| Reads a version: `1.2.3`, `1.2.3-rc.1`, `1.2.3+build.5`. A `v` in front, as git tags write it (`v1.2.3`), is
--| skipped, and so is white space around it. The three numbers are all required: `1.2` is `error.Syntax`; use
--| `satisfies` with a range to match a partial version.
fn parse(s str) -> ParseError!Version:
    var diag Diag = {}
    return parse(s, &&diag)

--| Reads a version. On `error.Syntax`, `diag.msg` tells why.
fn parse(s str, diag &&Diag) -> ParseError!Version:
    t := s.trim()
    text := if (t.starts_with('v')) t[1..] else t
    var p Partial = {}
    var r Reader = {src: text, whole: t}
    if !r.partial(&&p, false) or r.pos < text.len() or p.parts < 3:
        diag.msg = r.why('a version such as `1.2.3`')
        return error.Syntax
    return p.version()

--| Whether `s` is a version that `parse` reads.
fn is_valid(s str) -> bool:
    _ = parse(s) !else return false
    return true

--| -1, 0 or 1 as `a` is lower than, equal to or higher than `b` by precedence. Build metadata does not count.
--| `versions.sort(|a, b| semver.order(a, b) < 0)` sorts releases; `a < b` says the same as `order(a, b) < 0`.
fn order(a Version, b Version) -> int:
    if a.major != b.major:
        return if (a.major < b.major) -1 else 1
    if a.minor != b.minor:
        return if (a.minor < b.minor) -1 else 1
    if a.patch != b.patch:
        return if (a.patch < b.patch) -1 else 1
    return order_pre(a.pre, b.pre)

fn (&Version) `<`(o Version) -> bool:
    return order(self.*, o) < 0

fn (&Version) `<=`(o Version) -> bool:
    return order(self.*, o) <= 0

fn (&Version) `>`(o Version) -> bool:
    return order(self.*, o) > 0

fn (&Version) `>=`(o Version) -> bool:
    return order(self.*, o) >= 0

--| Equal by precedence: `1.2.3+a == 1.2.3+b`. Compare `build` too to tell such versions apart.
fn (&Version) `==`(o Version) -> bool:
    return order(self.*, o) == 0

--| The version as text: `1.2.3-rc.1+build.5`.
fn (&Version) text() -> str:
    res := '%{self.major}.%{self.minor}.%{self.patch}'
    if self.pre.len() > 0:
        res = res + '-' + self.pre
    if self.build.len() > 0:
        res = res + '+' + self.build
    return res

--| Whether the version has a pre-release, such as `2.0.0-beta.1`.
fn (&Version) is_prerelease() -> bool:
    return self.pre.len() > 0

--| The next major version, `2.0.0` for `1.4.2` and for `1.4.2-rc.1`. `next_minor` and `next_patch` go on the same
--| way. A pre-release of a patch release becomes that release: `next_patch` of `1.4.2-rc.1` is `1.4.2`, as npm's
--| `inc` does.
fn (&Version) next_major() -> Version:
    if self.minor == 0 and self.patch == 0 and self.pre.len() > 0:
        return {major: self.major}
    return {major: self.major + 1}

fn (&Version) next_minor() -> Version:
    if self.patch == 0 and self.pre.len() > 0:
        return {major: self.major, minor: self.minor}
    return {major: self.major, minor: self.minor + 1}

fn (&Version) next_patch() -> Version:
    if self.pre.len() > 0:
        return {major: self.major, minor: self.minor, patch: self.patch}
    return {major: self.major, minor: self.minor, patch: self.patch + 1}

--| A range that `parse_range` read, to test many versions against it.
type Range:
    with Display
    -src str
    -sets [][]Comparator

--| Reads an npm range. See the top of this module for the forms. An empty range, like `*`, allows every version
--| without a pre-release.
fn parse_range(s str) -> ParseError!Range:
    var diag Diag = {}
    return parse_range(s, &&diag)

--| Reads an npm range. On `error.Syntax`, `diag.msg` tells why.
fn parse_range(s str, diag &&Diag) -> ParseError!Range:
    var sets [][]Comparator = {}
    for s.split('||') |part|:
        set := parse_set(part, diag)!
        sets += set
    return Range{src: s.trim(), sets: sets}

--| Whether `v` is in the range. A version with a pre-release is in it only when a comparator of the same set names a
--| pre-release of the same `major.minor.patch`, as npm and Bun do: `1.3.0-rc.1` is not in `^1.2`, and
--| `1.2.4-rc.1` is in `>=1.2.4-beta`.
fn (&Range) has(v Version) -> bool:
    for self.sets |set|:
        if set_has(set, v):
            return true
    return false

--| The range as it was written, without the white space around it.
fn (&Range) text() -> str:
    return self.src

--| Whether `v` is in `range`. An invalid range is never satisfied; use `parse_range` to tell why it is invalid.
fn satisfies(v Version, range str) -> bool:
    r := parse_range(range) !else return false
    return r.has(v)

--| Whether the version `v` is in `range`: `semver.satisfies(node_version, '>=18')!`. An invalid version or range is
--| `error.Syntax`.
fn satisfies(v str, range str) -> ParseError!bool:
    ver := parse(v)!
    r := parse_range(range)!
    return r.has(ver)

--| The highest of `versions` that is in `range`, or `none`: the release to install.
fn max_satisfying(versions [&]Version, range str) -> ParseError!?Version:
    r := parse_range(range)!
    var best ?Version = none
    for versions |v|:
        if !r.has(v):
            continue
        if best |b|:
            if v > b:
                best = v
        else:
            best = v
    return best

--| The highest of `versions`, texts such as tags, that is in `range`. Texts that are not versions are skipped.
fn max_satisfying(versions [&]str, range str) -> ParseError!?Version:
    var vs []Version = {}
    for versions |s|:
        vs += parse(s) !else continue
    return max_satisfying(vs[..], range)

-- A comparison with a version: `>=1.2.3`.
-type Comparator:
    op  Op
    ver Version

-type Op enum:
    case eq
    case lt
    case le
    case gt
    case ge

-- A version with the parts that were written: `1.x` has 1 part, and `*` has 0.
-type Partial:
    major int = 0
    minor int = 0
    patch int = 0
    parts int = 0
    pre   str = ''
    build str = ''

fn (&Partial) version() -> Version:
    return {major: self.major, minor: self.minor, patch: self.patch, pre: self.pre, build: self.build}

-type Reader:
    src str
    -- The text to show in a message: `src` with the `v` that was skipped.
    whole str
    pos int = 0
    -- Why reading failed, when it did not fail at `pos`.
    err str = ''

fn (&Reader) peek() -> byte:
    return if (self.pos < self.src.len()) self.src[self.pos] else byte(0)

fn (&Reader) why(want str) -> str:
    if self.err.len() > 0:
        return self.err
    return 'Expected %{want}, found `%{self.whole}`.'

-- Reads a number: no leading zero, no more than `max_number`, so that adding 1 cannot overflow.
fn (&&Reader) number(out &&int) -> bool:
    start := self.pos
    n := 0
    while self.pos < self.src.len():
        c := self.src[self.pos]
        if c < '0' or c > '9':
            break
        d := int(c - '0')
        if n > (max_number - d) / 10:
            self.err = 'A number in `%{self.whole}` is larger than 2^53 - 1.'
            return false
        n = n * 10 + d
        self.pos += 1
    if self.pos == start:
        return false
    if self.pos - start > 1 and self.src[start] == '0':
        self.err = 'A number in `%{self.whole}` starts with 0.'
        return false
    out.* = n
    return true

-- Reads a version with its parts: `1`, `1.2`, `1.2.3-rc.1+b`, and with `wild`, `1.x`, `1.2.*` or `*`.
fn (&&Reader) partial(out &&Partial, wild bool) -> bool:
    nums := [3]int(0)
    i := 0
    while i < 3:
        c := self.peek()
        if wild and (c == 'x' or c == 'X' or c == '*'):
            self.pos += 1
            -- Only wildcards may follow a wildcard, up to three parts: `1.x.x`, `*.*`. `1.x.3` is an error, as in npm.
            j := i + 1
            while j < 3 and self.peek() == '.':
                next := if (self.pos + 1 < self.src.len()) self.src[self.pos + 1] else byte(0)
                if next != 'x' and next != 'X' and next != '*':
                    break
                self.pos += 2
                j += 1
            break
        var n int = 0
        if !self.number(&&n):
            return false
        nums[i] = n
        i += 1
        if i < 3 and self.peek() == '.':
            self.pos += 1
            continue
        break
    out.* = {major: nums[0], minor: nums[1], patch: nums[2], parts: i}
    if i == 3 and self.peek() == '-':
        self.pos += 1
        out.pre = self.idents(true) ?else return false
    if i == 3 and self.peek() == '+':
        self.pos += 1
        out.build = self.idents(false) ?else return false
    return true

-- Reads dot-separated identifiers of `[0-9A-Za-z-]`. In a pre-release, a number has no leading zero.
fn (&&Reader) idents(pre bool) -> ?str:
    start := self.pos
    while:
        id_start := self.pos
        digits := true
        while self.pos < self.src.len():
            c := self.src[self.pos]
            if c >= '0' and c <= '9':
                self.pos += 1
            else (c >= 'a' and c <= 'z') or (c >= 'A' and c <= 'Z') or c == '-':
                digits = false
                self.pos += 1
            else:
                break
        if self.pos == id_start:
            self.err = 'An identifier after `%{if (pre) '-' else '+'}` in `%{self.whole}` is empty.'
            return none
        if pre and digits and self.pos - id_start > 1 and self.src[id_start] == '0':
            self.err = 'The pre-release number `%{self.src[id_start..self.pos]}` in `%{self.whole}` starts with 0.'
            return none
        if self.peek() != '.':
            break
        self.pos += 1
    return self.src[start..self.pos]

-- Orders two pre-releases; `''` (none) is higher than any.
-fn order_pre(a str, b str) -> int:
    if a == b:
        return 0
    if a.len() == 0:
        return 1
    if b.len() == 0:
        return -1
    xs := a.split('.')
    ys := b.split('.')
    i := 0
    while i < xs.len() and i < ys.len():
        c := order_ident(xs[i], ys[i])
        if c != 0:
            return c
        i += 1
    if xs.len() == ys.len():
        return 0
    return if (xs.len() < ys.len()) -1 else 1

-- Numbers compare as numbers and are lower than other identifiers, which compare by ASCII.
-fn order_ident(a str, b str) -> int:
    an := all_digits(a)
    bn := all_digits(b)
    if an and bn:
        -- Without leading zeros, a longer number is larger. `parse` refuses them, but a `Version` made by hand may
        -- have them.
        a = a.trim_left('0')
        b = b.trim_left('0')
        if a.len() != b.len():
            return if (a.len() < b.len()) -1 else 1
    else an:
        return -1
    else bn:
        return 1
    if a == b:
        return 0
    return if (a.less(b)) -1 else 1

-fn all_digits(s str) -> bool:
    for 0..s.len() |i|:
        if s[i] < '0' or s[i] > '9':
            return false
    return true

-- Reads the comparators of one set: `>=1.2 <2`, `^1.2`, `1.2 - 2`.
-fn parse_set(part str, diag &&Diag) -> ParseError![]Comparator:
    var res []Comparator = {}
    words := part.split()
    -- A hyphen range: `1.2 - 2.3`.
    if words.len() == 3 and words[1] == '-':
        lo := read_partial(words[0], diag)!
        hi := read_partial(words[2], diag)!
        res += lower_bound(lo)
        add_upper_inclusive(&&res, hi)
        return res
    i := 0
    while i < words.len():
        word := words[i]
        i += 1
        -- An operator alone, as in `>= 1.2.3`, takes the next word.
        if is_op(word) and i < words.len():
            word = word + words[i]
            i += 1
        else word == '-':
            diag.msg = 'A hyphen range is written `1.2.3 - 2.3.4`, alone in its set, in `%{part.trim()}`.'
            return error.Syntax
        add_comparator(&&res, word, diag)!
    return res

-fn is_op(w str) -> bool:
    return w == '>' or w == '>=' or w == '<' or w == '<=' or w == '=' or w == '~' or w == '~>' or w == '^'

-fn read_partial(s str, diag &&Diag) -> ParseError!Partial:
    text := if (s.starts_with('v')) s[1..] else s
    var p Partial = {}
    var r Reader = {src: text, whole: s}
    if !r.partial(&&p, true) or r.pos < text.len():
        diag.msg = r.why('a version such as `1.2.3`, `1.2` or `1.x`')
        return error.Syntax
    return p

-fn add_comparator(res &&[]Comparator, word str, diag &&Diag) -> ParseError!void:
    op := ''
    rest := word
    for {'>=', '<=', '~>', '>', '<', '=', '~', '^'} |o|:
        if word.starts_with(o):
            op = o
            rest = word[o.len()..]
            break
    if rest.len() == 0:
        diag.msg = 'Expected a version after `%{op}`.'
        return error.Syntax
    p := read_partial(rest, diag)!
    switch op:
        case '', '=':
            if p.parts == 3:
                res.* += Comparator{op: .eq, ver: p.version()}
            else:
                -- `1.2` is `>=1.2.0 <1.3.0-0`, `*` allows all.
                if p.parts > 0:
                    res.* += lower_bound(p)
                    add_upper_exclusive(res, p)
        case '>':
            if p.parts == 3:
                res.* += Comparator{op: .gt, ver: p.version()}
            else p.parts == 0:
                -- `>*` allows nothing.
                res.* += Comparator{op: .lt, ver: {major: 0, pre: '0'}}
            else:
                -- `>1.2` is `>=1.3.0`.
                next := if (p.parts == 1) Version{major: p.major + 1} else Version{major: p.major, minor: p.minor + 1}
                res.* += Comparator{op: .ge, ver: next}
        case '>=':
            res.* += lower_bound(p)
        case '<':
            if p.parts == 0:
                res.* += Comparator{op: .lt, ver: {major: 0, pre: '0'}}
            else:
                -- `<1.2` is `<1.2.0-0`: not a pre-release of 1.2.0 either.
                v := p.version()
                if p.parts < 3:
                    v.pre = '0'
                res.* += Comparator{op: .lt, ver: v}
        case '<=':
            add_upper_inclusive(res, p)
        case '~', '~>':
            -- `~1.2.3` is `>=1.2.3 <1.3.0-0`, `~1` is `>=1.0.0 <2.0.0-0`.
            res.* += lower_bound(p)
            if p.parts >= 2:
                res.* += Comparator{op: .lt, ver: {major: p.major, minor: p.minor + 1, pre: '0'}}
            else p.parts == 1:
                res.* += Comparator{op: .lt, ver: {major: p.major + 1, pre: '0'}}
        case '^':
            -- The first part that is not 0 may not change: `^1.2.3` is `<2.0.0-0`, `^0.2.3` is `<0.3.0-0`, and
            -- `^0.0.3` is `<0.0.4-0`.
            res.* += lower_bound(p)
            if p.parts == 0:
                pass
            else p.major > 0 or p.parts == 1:
                res.* += Comparator{op: .lt, ver: {major: p.major + 1, pre: '0'}}
            else p.minor > 0 or p.parts == 2:
                res.* += Comparator{op: .lt, ver: {major: 0, minor: p.minor + 1, pre: '0'}}
            else:
                res.* += Comparator{op: .lt, ver: {major: 0, minor: 0, patch: p.patch + 1, pre: '0'}}
        else:
            pass

-- `>=` the lowest version of a partial: `1.2` is `>=1.2.0`, `*` is `>=0.0.0`.
-fn lower_bound(p Partial) -> Comparator:
    return {op: .ge, ver: p.version()}

-- `<=` a partial: `<=1.2` is `<1.3.0-0`.
-fn add_upper_inclusive(res &&[]Comparator, p Partial):
    if p.parts == 3:
        res.* += Comparator{op: .le, ver: p.version()}
    else p.parts > 0:
        add_upper_exclusive(res, p)

-- `<` the version after a partial: `1.2` gives `<1.3.0-0`, `1` gives `<2.0.0-0`.
-fn add_upper_exclusive(res &&[]Comparator, p Partial):
    if p.parts == 1:
        res.* += Comparator{op: .lt, ver: {major: p.major + 1, pre: '0'}}
    else p.parts == 2:
        res.* += Comparator{op: .lt, ver: {major: p.major, minor: p.minor + 1, pre: '0'}}

-fn set_has(set [&]Comparator, v Version) -> bool:
    for set |c|:
        if !comparator_has(c, v):
            return false
    if v.pre.len() == 0:
        return true
    -- A pre-release needs a comparator with a pre-release of the same `major.minor.patch`. A bound that this module
    -- makes, such as `<2.0.0-0`, cannot let one through: a pre-release of 2.0.0 is not below it.
    for set |c|:
        if c.ver.pre.len() > 0 and c.ver.major == v.major and c.ver.minor == v.minor and c.ver.patch == v.patch:
            return true
    return false

-fn comparator_has(c Comparator, v Version) -> bool:
    o := order(v, c.ver)
    switch c.op:
        case .eq: return o == 0
        case .lt: return o < 0
        case .le: return o <= 0
        case .gt: return o > 0
        case .ge: return o >= 0
