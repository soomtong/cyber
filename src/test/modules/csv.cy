use t 'test'
use csv

-- parse: quotes, `""`, line breaks inside quotes, CRLF, blank lines, a BOM, a missing last line break.
t.eq({{'a', 'b'}, {'1', 'x,y'}}, csv.parse('a,b\n1,"x,y"\n')!)
t.eq({{'say "hi"', 'two\nlines'}}, csv.parse('"say ""hi""","two\nlines"')!)
t.eq({{'a', 'b'}, {'c', ''}}, csv.parse('\xef\xbb\xbfa,b\r\n\r\nc,\r\n')!)
t.eq({{'a'}, {'b'}}, csv.parse('a\rb')!)
t.eq({{'', ''}, {''}}, csv.parse(',\n""\n')!)
t.eq({{'a"b', 'c'}}, csv.parse('a"b,c')!)
var empty [][]str = {}
t.eq(empty, csv.parse('')!)
t.eq(empty, csv.parse('\n\n')!)

-- Options: a separator, a comment, trim.
t.eq({{'a', 'b;c'}}, csv.parse('a;"b;c"', {sep: ';'})!)
t.eq({{'a', 'b'}}, csv.parse('# note\na\tb\n', {sep: '\t', comment: '#'})!)
t.eq({{'a', ' b ', 'c'}}, csv.parse(' a , " b " ,c', {trim: true})!)

-- Syntax errors tell the line.
var diag csv.Diag = {}
t.eq(error.Syntax, csv.parse('a\n"open\nmore', &&diag).unwrap_error())
t.eq(2, diag.line)
t.eq(error.Syntax, csv.parse('a,"b"c\n', &&diag).unwrap_error())
t.eq(1, diag.line)

-- format: quotes what needs it; a row of one empty field is `""`.
t.eq('a,"b,c","say ""hi"""\n"two\nlines"\n""\n', csv.format({{'a', 'b,c', 'say "hi"'}, {'two\nlines'}, {''}}))
t.eq('a;b\r\n', csv.format({{'a', 'b'}}, {sep: ';', crlf: true}))
t.eq('" a",b', csv.format_row({' a', 'b'}, {trim: true}))
t.eq('"#a",b', csv.format_row({'#a', 'b'}, {comment: '#'}))
rows := [][]str{{'x', 'y,z'}, {'"q"', ''}, {'line\r\nbreak', ' s '}}
t.eq(rows, csv.parse(csv.format(rows))!)

-- decode by the header; columns that no field names are skipped.
type Level enum:
    case low
    case high

type Item:
    name  str
    count int = 1
    price ?float
    ok    bool
    level Level
    small i8 = 0

items := csv.decode(Item, 'extra,name,count,price,ok,level\nz,pen,3,1.5,true,low\nz,ink,,,0,high\n')!
t.eq(2, items.len())
t.eq('pen', items[0].name)
t.eq(3, items[0].count)
t.eq(1.5, items[0].price.?)
t.eq(true, items[0].ok)
t.eq(Level.high, items[1].level)
t.eq(1, items[1].count)
t.eq(true, items[1].price == none)
t.eq(false, items[1].ok)

-- decode errors.
t.eq(error.MissingField, csv.decode(Item, 'name,price\npen,1\n', &&diag).unwrap_error())
t.eq('ok', diag.column)
t.eq(error.FieldCount, csv.decode(Item, 'name,ok,level\npen,true\n', &&diag).unwrap_error())
t.eq(2, diag.line)
t.eq(error.Type, csv.decode(Item, 'name,ok,level\npen,yes,low\n', &&diag).unwrap_error())
t.eq('ok', diag.column)
t.eq('`yes` is not a `bool`.', diag.msg)
t.eq(error.Type, csv.decode(Item, 'name,ok,level,small\npen,1,low,300\n', &&diag).unwrap_error())
t.eq('small', diag.column)
t.eq(error.Type, csv.decode(Item, 'name,ok,level\npen,1,mid\n', &&diag).unwrap_error())
t.eq(0, csv.decode(Item, '')!.len())
-- A finite number too large for the float type is an error, not `inf`.
type Fl:
    x float
    y f32
t.eq(error.Type, csv.decode(Fl, 'x,y\n1e999,1\n').unwrap_error())
t.eq(error.Type, csv.decode(Fl, 'x,y\n1,1e39\n').unwrap_error())
t.eq(1, csv.decode(Fl, 'x,y\ninf,-inf\n')!.len())
-- A first field that starts with a BOM is quoted, so that reading it back keeps the BOM.
bom := [][]str{{'\xef\xbb\xbfa', 'b'}}
t.eq(bom[0][0], csv.parse(csv.format(bom))![0][0])

-- encode writes the header from the field names; decode reads it back.
type City:
    name       str
    population int
    area       ?float
    level      Level

cities := []City{{name: 'Seoul, KR', population: 9411000, area: 605.2, level: .high}, {name: 'Busan', population: 3329000, area: none, level: .low}}
text := csv.encode(cities)
t.eq('name,population,area,level\n"Seoul, KR",9411000,605.2,high\nBusan,3329000,,low\n', text)
back := csv.decode(City, text)!
t.eq('Seoul, KR', back[0].name)
t.eq(true, back[1].area == none)

-- trim does not eat a tab or space that is the separator.
t.eq({{'a', '', 'b'}, {'', 'c'}}, csv.parse('a\t\tb\n\tc\n', {sep: '\t', trim: true})!)
tsv := [][]str{{'a\tb', '', 'c'}}
t.eq(tsv, csv.parse(csv.format(tsv, {sep: '\t', trim: true}), {sep: '\t', trim: true})!)

-- Many `""` in one field, and a lone `\r` inside quotes counts as a line.
t.eq({{'"'.repeat(1000)}}, csv.parse('"' + '""'.repeat(1000) + '"')!)
t.eq(error.Syntax, csv.parse('"a\rb"\r"c"x', &&diag).unwrap_error())
t.eq(3, diag.line)
-- A new call starts a clean diag.
t.eq('', diag.column)

-- r64 up to 2^64 - 1, and bool and enum cells with spaces.
type Big:
    n     r64
    b     bool
    level Level
bigs := []Big{{n: r64(0xffffffffffffffff), b: true, level: .low}}
back_big := csv.decode(Big, csv.encode(bigs))!
t.eq(r64(0xffffffffffffffff), back_big[0].n)
t.eq(error.Type, csv.decode(Big, 'n,b,level\n18446744073709551616,true,low\n', &&diag).unwrap_error())
t.eq(true, csv.decode(Big, 'n,b,level\n1, true , high\n')![0].b)


-- parse_rows: the line where each row starts, past a field with a line break and a skipped blank or comment line.
lined := csv.parse_rows('name,note\nAda,"two\nlines"\n\n# c\nBob,x\n', {comment: '#'})!
t.eq(3, lined.len())
t.eq(1, lined[0].line)
t.eq(2, lined[1].line)
t.eq({'Ada', 'two\nlines'}, lined[1].fields)
t.eq(6, lined[2].line)
t.eq(1, csv.parse_rows('\xef\xbb\xbfa\r\nb')![0].line)
t.eq(2, csv.parse_rows('\xef\xbb\xbfa\r\nb')![1].line)
t.eq(0, csv.parse_rows('')!.len())
var rows_diag csv.Diag = {}
t.eq(error.Syntax, csv.parse_rows('a\n"b', &&rows_diag).unwrap_error())
t.eq(2, rows_diag.line)

-- keep_blank: a blank line is a row of one empty field, so a table of one column keeps its empty cells.
t.eq({{'a'}, {''}, {'b'}}, csv.parse('a\n\nb\n', {keep_blank: true})!)
t.eq({{'a'}, {''}}, csv.parse('a\r\n\r\n', {keep_blank: true})!)
t.eq({{'a'}, {'b'}}, csv.parse('a\n\nb\n')!)
kept := csv.parse_rows('a\n\n# c\nb\n', {keep_blank: true, comment: '#'})!
t.eq(3, kept.len())
t.eq(2, kept[1].line)
t.eq({''}, kept[1].fields)
t.eq(4, kept[2].line)
-- `format` writes a row of one empty field as `""`, so it reads back the same.
t.eq('x\n""\ny\n', csv.format(csv.parse('x\n\ny\n', {keep_blank: true})!))

--cytest: pass
