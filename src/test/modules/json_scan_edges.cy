use test
use json

-- The parser skips plain string bytes and white space natively. Escapes, control bytes, the end of input and the
-- error positions stay as before.
fn parse(t str) -> str:
    var d json.Diag = {}
    v := json.parse(t, &&d) !else |e|:
        return '%{d.msg} %{d.line}:%{d.col}'
    return json.stringify(v)

test.eq('"abc"', parse('"abc"'))
test.eq('""', parse('""'))
test.eq('"a\\nb"', parse('"a\\nb"'))
test.eq('"éxA"', parse('"\\u00e9x\\u0041"'))
test.eq('"한글 \\"q\\" end"', parse('"한글 \\"q\\" end"'))
test.eq('"tail\\\\"', parse('"tail\\\\"'))
test.eq('"😀"', parse('"\\ud83d\\ude00"'))
test.eq('"plain run then \\t and more plain"', parse('"plain run then \\t and more plain"'))
test.eq('{"k\\n":["v","w/z"]}', parse(' {"k\\n" : [ "v",\n"w\\/z" ] } '))
test.eq('[1,-20,3.5,123456789012]', parse('[1, -20, 3.5, 123456789012]'))
test.eq('A string cannot contain byte 0x09, escape it. 1:5', parse('"bad\tctl"'))
test.eq('Expected `"` to end the string, found the end of input. 1:14', parse('"unterminated'))
test.eq('A string cannot contain byte 0x0a, escape it. 1:12', parse('"esc\\n then\nctl"'))
test.eq('Unknown escape `\\q`. 1:4', parse('"x\\q"'))
test.eq('A string cannot contain byte 0x01, escape it. 2:4', parse('["a",\n "b\x01"]'))
test.eq('A number cannot have a leading zero. 1:2', parse('[01]'))

--cytest: pass
