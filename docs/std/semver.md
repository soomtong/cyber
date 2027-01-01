# semver

Semantic versions (SemVer 2.0.0) and version ranges as npm and Bun write them. Use it to check the version of a
tool that a script needs, to sort releases and to pick the newest one that a range allows.

```cy
use semver
use test

v := semver.parse('v1.4.2-rc.1')!
test.eq(1, v.major)
test.eq(true, v < semver.parse('1.4.2')!)
test.eq(false, semver.satisfies(v, '^1.2'))
test.eq(true, semver.satisfies('1.4.2', '>=1.2 <2')!)
```

## API

| Name | What it does |
| --- | --- |
| `parse(s)`, `parse(s, &&diag)` | Text to `Version`: `major`, `minor`, `patch`, `pre`, `build`. `diag.msg` gets the reason. |
| `is_valid(s)` | Whether `parse` reads `s`. |
| `a < b`, `a == b`, `order(a, b)` | Compare by precedence; build metadata does not count. `order` gives -1, 0 or 1. |
| `v.text()`, `v.is_prerelease()` | The version as text, and whether it has a pre-release. |
| `v.next_major()`, `next_minor()`, `next_patch()` | The next release, as npm's `inc` gives it. |
| `satisfies(v, range)` | Whether a `Version` or a text is in an npm range. |
| `parse_range(s)`, `r.has(v)` | Read a range once to test many versions. |
| `max_satisfying(versions, range)` | The highest version in the range, or `none`. |

`cyber doc --api semver` prints every signature.

## Gotchas

`parse` needs all three numbers. `1.2` is `error.Syntax`; a range takes it: `satisfies(v, '1.2')` means `1.2.x`.

A pre-release is not in a range unless the range names a pre-release of the same three numbers. This keeps
`^1.2` from installing `2.0.0-rc.1` or `1.3.0-beta`.

```cy
use semver
use test

test.eq(false, semver.satisfies('1.3.0-beta', '^1.2')!)
test.eq(true, semver.satisfies('1.3.0-beta', '>=1.3.0-alpha <2')!)
```

`==` ignores build metadata, as the order does. Compare `build` too to tell `1.0.0+a` from `1.0.0+b`.

`satisfies` with a `Version` returns `false` for an invalid range, and with a text returns `error.Syntax` for an
invalid version or range. Use `parse_range(s, &&diag)` to learn why a range is invalid.

Numbers go up to 2^53 - 1, as in npm. The forms that npm reads loosely are errors: `V1.2.3`, a build on a
partial version (`1.2+build`), `1.x.3`, and `=` or `v` twice (`^=1.2.3`, `vv1`).

## Real programs

No program in [examples](../../examples) uses `semver` yet.

## See also

[Semantic versions](../docs.md#semantic-versions) in the manual and [os](os.md) for running the tool that prints
its version.
