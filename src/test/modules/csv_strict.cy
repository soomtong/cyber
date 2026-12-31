use csv
use t 'test'

type Color enum:
    case red
    case blue

type Item:
    name str
    count int
    ok bool
    color ?Color = none

strict := csv.Options{strict: true}
closed := csv.Options{ignore_unknown: false}
both := csv.Options{strict: true, ignore_unknown: false}
var diag csv.Diag = {}

-- By default a cell is trimmed, a bool can be `1` or `TRUE`, a column twice reads the first, and an unknown column is
-- skipped.
loose := 'name,count,ok,note,count\na, 3 ,TRUE,x,9\nb,4,0,y,9\n'
items := csv.decode(Item, loose)!
t.eq(3, items[0].count)
t.eq(true, items[0].ok)
t.eq(false, items[1].ok)

-- `strict`: a column twice is `error.Syntax` at the header.
t.eq(error.Syntax, csv.decode(Item, loose, strict, &&diag).unwrap_error())
t.eq(1, diag.line)
t.eq('count', diag.column)
t.eq('The header has a column twice.', diag.msg)
-- Spaces around a cell that is not a `str`.
text := 'name,count,ok\n a ,3,true\nb, 4,false\n'
t.eq(error.Type, csv.decode(Item, text, strict, &&diag).unwrap_error())
t.eq(3, diag.line)
t.eq('count', diag.column)
t.eq('A cell for `int` has spaces around it.', diag.msg)
-- `trim` drops them first, and a `str` keeps them.
trimmed := csv.decode(Item, text, {strict: true, trim: true})!
t.eq('a', trimmed[0].name)
t.eq(' a ', csv.decode(Item, 'name,count,ok\n a ,3,true\n', strict)![0].name)
-- A bool is only `true` or `false`.
t.eq(error.Type, csv.decode(Item, 'name,count,ok\na,3,TRUE\n', strict, &&diag).unwrap_error())
t.eq('ok', diag.column)
t.eq('`TRUE` is not a `bool`.', diag.msg)
t.eq(error.Type, csv.decode(Item, 'name,count,ok\na,3,1\n', strict).unwrap_error())
-- In an optional too, and an empty cell is still `none`.
t.eq(error.Type, csv.decode(Item, 'name,count,ok,color\na,3,true, red\n', strict).unwrap_error())
t.eq(true, csv.decode(Item, 'name,count,ok,color\na,3,true,\n', strict)![0].color == none)
t.eq(Color.blue, csv.decode(Item, 'name,count,ok,color\na,3,true,blue\n', strict)![0].color.?)

-- `ignore_unknown: false`: a column that no field names is `error.UnknownField` at the header.
t.eq(error.UnknownField, csv.decode(Item, 'name,count,ok,note\na,3,true,x\n', closed, &&diag).unwrap_error())
t.eq(1, diag.line)
t.eq('note', diag.column)
t.eq('No field of `Item` takes the column.', diag.msg)
-- It comes before a missing column.
t.eq(error.UnknownField, csv.decode(Item, 'name,cuont,ok\na,3,true\n', closed, &&diag).unwrap_error())
t.eq('cuont', diag.column)
t.eq(error.MissingField, csv.decode(Item, 'name,cuont,ok\na,3,true\n').unwrap_error())
-- An optional column may be missing.
t.eq(2, csv.decode(Item, 'name,count,ok\na,3,true\nb,4,false\n', both)!.len())

-- A cell that is long or has a control byte stays out of the message.
t.eq(error.Type, csv.decode(Item, 'name,count,ok\na,"1\n2",true\n', &&diag).unwrap_error())
t.eq('The cell is not a `int`.', diag.msg)
t.eq(error.Type, csv.decode(Item, 'name,count,ok\na,' + '9'.repeat(65) + ',true\n', &&diag).unwrap_error())
t.eq('The cell is not a `int`.', diag.msg)

--cytest: pass
