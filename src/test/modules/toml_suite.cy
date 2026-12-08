-- The `toml-test` suite for TOML 1.1.0 (`src/test/assets/toml-test`): each valid document parses to the values of its
-- `.json` file, and each invalid one is refused.
use t 'test'
use os
use json
use math
use toml

root := 'src/test/assets/toml-test/'

--| Whether `v` is the value that the tagged JSON of `toml-test` describes: `{"type": "integer", "value": "42"}` for
--| a value, arrays and objects for arrays and tables.
fn matches(v toml.Value, exp json.Value) -> bool:
    switch exp:
        case .array |a|:
            got := v.as_array() ?else:
                return false
            if got.len() != a.len():
                return false
            for 0..a.len() |i|:
                if !matches(got[i], a[i]):
                    return false
            return true
        case .object |o|:
            if is_tagged(o):
                return scalar_matches(v, o.get('type').?.as_str().?, o.get('value').?.as_str().?)
            tbl := v.as_table() ?else:
                return false
            if tbl.len() != o.len():
                return false
            for o.entries |e|:
                got := tbl.get(e.key) ?else:
                    return false
                if !matches(got, e.value):
                    return false
            return true
        else:
            return false

fn is_tagged(o json.Object) -> bool:
    if o.len() != 2:
        return false
    ty := o.get('type') ?else:
        return false
    val := o.get('value') ?else:
        return false
    return ty.as_str() != none and val.as_str() != none

fn scalar_matches(v toml.Value, ty str, text str) -> bool:
    if v.kind() != ty:
        return false
    switch ty:
        case 'string':
            return v.as_str().? == text
        case 'integer':
            n := int.parse(text) !else:
                return false
            return v.as_int().? == n
        case 'bool':
            return v.as_bool().? == (text == 'true')
        case 'float':
            -- `300` and `-0` are floats here: the text is read as a float, and the sign of zero counts.
            f := v.as_float().?
            if text == 'nan' or text == '+nan' or text == '-nan':
                return math.is_nan(f)
            exp := if (text == 'inf' or text == '+inf') math.inf else if (text == '-inf') math.neginf else float(text)
            return f == exp and math.copysign(1.0, f) == math.copysign(1.0, exp)
        else:
            -- Dates and times: the text is TOML, read as TOML.
            exp := toml.parse('x = ' + text) !else:
                return false
            return v.eq(exp.get('x').?)

var fails []str = {}
valid_n := 0
invalid_n := 0
for os.read_file(root + 'files-toml-1.1.0')!.split('\n') |line|:
    if !line.ends_with('.toml'):
        continue
    src := str(os.read_file_bytes(root + line)!)
    if line.starts_with('valid/'):
        valid_n += 1
        exp := json.parse(os.read_file(root + line[0..line.len() - 5] + '.json')!)!
        var diag toml.Diag = {}
        try:
            doc := toml.parse(src, &&diag)!
            if !matches(toml.Value.table(doc), exp):
                fails.append('%{line}: other values: %{toml.stringify(doc)!}')
            -- What `stringify` writes reads back as the same values.
            again := toml.parse(toml.stringify(doc)!)!
            if !toml.Value.table(again).eq(toml.Value.table(doc)):
                fails.append('%{line}: written and read back: %{toml.stringify(again)!}')
        else |err|:
            fails.append('%{line}: %{err} %{diag.line}:%{diag.col} %{diag.msg}')
    else:
        invalid_n += 1
        try:
            doc := toml.parse(src)!
            fails.append('%{line}: accepted: %{toml.stringify(doc)!}')
        else:
            pass
for fails |f|:
    print(f)
print('%{fails.len()} of %{valid_n} valid and %{invalid_n} invalid cases fail')
t.eq(0, fails.len())
-- All of the list ran.
t.eq(218, valid_n)
t.eq(502, invalid_n)

--cytest: pass
