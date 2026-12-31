use meta

--| Reads and writes CSV (RFC 4180): rows of fields split by `,`. A field is put in `"` when it holds a `,`, a `"`
--| (written `""`) or a line break.
--| - `parse` reads a text into rows of strings, and `format` writes them. `parse_rows` also gives the line where each
--|   row starts.
--| - `decode` reads the rows into records of a struct by the names of the header row, and `encode` writes records with
--|   their header.
--|
--| ```cy
--| use csv
--|
--| rows := csv.parse('name,note\nAda,"likes ""tea"", math"\n')!
--| print(rows[1][1])                  --> likes "tea", math
--| print(csv.format(rows))            -- the same text back
--|
--| type City:
--|     name       str
--|     population int
--|     area       ?float
--|
--| cities := csv.decode(City, 'name,population,area\nSeoul,9411000,605.2\nBusan,3329000,\n')!
--| print(cities[1].area)              --> none
--| ```
--| Similar modules are Python's `csv`, Go's `encoding/csv` and Rust's `csv` crate.

--| The errors of `parse` and `decode`. `Diag` tells where and why.
type Error error:
    --| A quoted field that does not end, or text after the `"` that ends a field.
    case Syntax
    --| `decode`: a row with another number of fields than the header.
    case FieldCount
    --| `decode`: the header has no column for a required field, one that has no default value and is not an optional.
    case MissingField
    --| `decode`: a field that does not convert to the type of its struct field.
    case Type
    --| `decode` with `Options.ignore_unknown` off: a column of the header that no field names.
    case UnknownField

--| Where and why `parse` or `decode` failed.
type Diag:
    msg    str = ''
    --| The line, from 1, where the error is.
    line   int = 0
    --| The name of the column, for `decode`. For `error.UnknownField` it is the name from the header, or `''` when it
    --| is empty, longer than 64 bytes or has a control byte or a backtick; `msg` tells its place.
    column str = ''

--| How a CSV text is read and written.
type Options:
    --| The byte between fields: `';'` for many European spreadsheets, `'\t'` for TSV.
    sep     byte = ','
    --| The byte around a field that holds the separator, a quote or a line break.
    quote   byte = '"'
    --| A line that starts with this byte is skipped, as with Go's `Comment`.
    comment ?byte = none
    --| When reading, drops the spaces and tabs around a field, but keeps those inside quotes. When writing, quotes a
    --| field that starts or ends with a space or a tab, so that it reads back whole.
    trim    bool = false
    --| When writing, ends lines with `\r\n` instead of `\n`, as RFC 4180 and Python's `csv` do.
    crlf    bool = false
    --| When reading, a blank line is a row of one empty field (`{''}`) instead of being skipped. In a table of one
    --| column, a blank line is an empty cell.
    keep_blank bool = false
    --| `decode`: a bool is only `true` or `false`, and a cell of another type than `str` has no spaces around it
    --| (`trim` drops them first, but not inside quotes). A field's name twice in the header is `error.Syntax`.
    strict bool = false
    --| `decode`: skips a column of the header that no field names. Off, such a column is `error.UnknownField`.
    ignore_unknown bool = true

--| A row of `parse_rows` and the line, from 1, where it starts. A field with a line break makes the next row start
--| more than one line later, and a skipped blank or comment line counts too, so `line` is where an editor shows it.
type Row:
    line   int
    fields []str

--| Returns the rows of `text`. The rows can have different numbers of fields.
--| - Lines end with `\n`, `\r\n` or `\r`.
--| - A blank line is skipped.
--| - A `"` inside a field that does not start with a `"` is plain text.
--| - A UTF-8 byte order mark at the start is dropped.
fn parse(text str) -> Error![][]str:
    var diag Diag = {}
    return parse(text, {}, &&diag)

--| Returns the rows of `text`. On failure, `diag` tells where and why.
fn parse(text str, diag &&Diag) -> Error![][]str:
    return parse(text, {}, diag)

--| Returns the rows of `text`, read with `opts`.
fn parse(text str, opts Options) -> Error![][]str:
    var diag Diag = {}
    return parse(text, opts, &&diag)

--| Returns the rows of `text`, read with `opts`. On failure, `diag` tells where and why.
fn parse(text str, opts Options, diag &&Diag) -> Error![][]str:
    var lines []int = {}
    return read_rows(text, &opts, diag, &&lines)

--| Returns the rows of `text` with the line where each starts, for messages that point into the file
--| (`data.csv:12: ...`). Reads as `parse` does.
fn parse_rows(text str) -> Error![]Row:
    var diag Diag = {}
    return parse_rows(text, {}, &&diag)

--| Returns the rows of `text` with their lines. On failure, `diag` tells where and why.
fn parse_rows(text str, diag &&Diag) -> Error![]Row:
    return parse_rows(text, {}, diag)

--| Returns the rows of `text` with their lines, read with `opts`.
fn parse_rows(text str, opts Options) -> Error![]Row:
    var diag Diag = {}
    return parse_rows(text, opts, &&diag)

--| Returns the rows of `text` with their lines, read with `opts`. On failure, `diag` tells where and why.
fn parse_rows(text str, opts Options, diag &&Diag) -> Error![]Row:
    var lines []int = {}
    rows := read_rows(text, &opts, diag, &&lines)!
    var res []Row = {}
    res.ensure_cap(rows.len())
    for 0..rows.len() |i|:
        res += Row{line: lines[i], fields: rows[i]}
    return res

-- Returns the rows of `text`, and adds the line where each row starts to `lines`.
-fn read_rows(text str, opts &Options, diag &&Diag, lines &&[]int) -> Error![][]str:
    check_options(opts)
    diag.* = {}
    var rows [][]str = {}
    sep, quote := opts.sep, opts.quote
    var stops [3]byte = {sep, '\n', '\r'}
    n := text.len()
    i := if (text.starts_with('\xef\xbb\xbf')) 3 else 0
    line := 1
    while i < n:
        b := text[i]
        if b == '\n' or b == '\r':
            if opts.keep_blank:
                rows += []str{''}
                lines.* += line
            i = line_end(text, i)
            line += 1
            continue
        if opts.comment |c|:
            if b == c:
                nl := text[i..].index_newline() ?else n - i
                i = line_end(text, i + nl)
                line += 1
                continue
        var row []str = {}
        lines.* += line
        while:
            if opts.trim:
                while i < n and is_space(text[i]) and text[i] != sep:
                    i += 1
            if i < n and text[i] == quote:
                -- A quoted field, which can hold line breaks; `""` is one `"`.
                start_line := line
                i += 1
                -- The parts of the field between its `""`. They are joined once, at the end.
                var parts []str = {}
                seg := i
                while:
                    if i >= n:
                        diag.line = start_line
                        diag.msg = 'The quoted field that starts on line %{start_line} does not end.'
                        return error.Syntax
                    c := text[i]
                    if c == quote:
                        if i + 1 < n and text[i + 1] == quote:
                            parts += text[seg..i + 1]
                            i += 2
                            seg = i
                            continue
                        parts += text[seg..i]
                        i += 1
                        break
                    if c == '\n' or (c == '\r' and (i + 1 >= n or text[i + 1] != '\n')):
                        line += 1
                    i += 1
                if opts.trim:
                    while i < n and is_space(text[i]) and text[i] != sep:
                        i += 1
                if i < n and text[i] != sep and text[i] != '\n' and text[i] != '\r':
                    diag.line = line
                    diag.msg = 'Expected `%{sep}` or the end of the line after a quoted field.'
                    return error.Syntax
                row += if (parts.len() == 1) parts[0] else parts.join('')
            else:
                start := i
                i += text[i..].index_any(stops[..]) ?else n - i
                field := text[start..i]
                row += if (opts.trim) field.trim({' ', '\t'}) else field
            if i < n and text[i] == sep:
                i += 1
                continue
            if i < n:
                i = line_end(text, i)
                line += 1
            break
        rows += row
    return rows

-- Returns the index after the line break at `i`. `\r\n` is one line break.
-fn line_end(text str, i int) -> int:
    if i >= text.len():
        return i
    if text[i] == '\r' and i + 1 < text.len() and text[i + 1] == '\n':
        return i + 2
    return i + 1

--| Returns the text of `rows`, each line ending with `\n`. A field is quoted when it holds a `,`, a `"` or a line
--| break. A row of one empty field is written as `""`, so that it is not a blank line.
fn format(rows [&][]str) -> str:
    return format(rows, {})

--| Returns the text of `rows`, written with `opts`.
fn format(rows [&][]str, opts Options) -> str:
    end := if (opts.crlf) '\r\n' else '\n'
    var lines []str = {}
    for rows |row|:
        lines += format_row(row, opts)
        lines += end
    return lines.join('')

--| Returns one line of CSV without its line break. Use it to write rows one by one, such as to a file that is too big
--| to build in memory.
fn format_row(fields [&const]str) -> str:
    return format_row(fields, {})

--| Returns one line of CSV without its line break, written with `opts`.
fn format_row(fields [&const]str, opts Options) -> str:
    check_options(&opts)
    if fields.len() == 1 and fields[0].len() == 0:
        q := str(opts.quote)
        return q + q
    var parts []str = {}
    for 0..fields.len() |i|:
        parts += quote_field(fields[i], &opts, i == 0)
    return parts.join(str(opts.sep))

-fn quote_field(f str, opts &Options, first bool) -> str:
    needs := false
    for 0..f.len() |i|:
        b := f[i]
        if b == opts.sep or b == opts.quote or b == '\n' or b == '\r':
            needs = true
            break
    if !needs and f.len() > 0:
        -- Without quotes, U+FEFF at the start of the text would be read as a byte order mark and dropped.
        if first and f.starts_with('\xef\xbb\xbf'):
            needs = true
        if opts.trim:
            needs = needs or is_space(f[0]) or is_space(f[f.len() - 1])
        if first:
            if opts.comment |c|:
                needs = needs or f[0] == c
    if !needs:
        return f
    q := str(opts.quote)
    return q + f.replace(q, q + q) + q

-fn is_space(b byte) -> bool:
    return b == ' ' or b == '\t'

-- Panics unless the separator, the quote and the comment are ASCII, are not line breaks and differ from each other.
-fn check_options(opts &Options):
    sep, quote := opts.sep, opts.quote
    if sep >= 0x80 or quote >= 0x80 or sep == '\n' or sep == '\r' or quote == '\n' or quote == '\r' or sep == quote:
        panic('`csv.Options` needs an ASCII `sep` and `quote` that differ and are not line breaks.')
    if opts.comment |c|:
        if c >= 0x80 or c == '\n' or c == '\r' or c == sep or c == quote:
            panic('`csv.Options` needs an ASCII `comment` that is not a line break, `sep` or `quote`.')

--| Returns the records of `text` as values of `T`, a struct. The first row is the header, and each field of `T` reads
--| the column of its name. When two columns have that name, it reads the first one (`error.Syntax` with `strict`).
--| A column that no field names is skipped (`error.UnknownField` with `ignore_unknown` off).
--|
--| A field can be a `str`, a `bool` (`true`, `false`, `1`, `0`, in any case; only `true` and `false` with `strict`),
--| an integer, a float, an enum (the name of a case) or an optional of those. An empty cell gives the default value
--| for a field that has one (`count int = 0`), and `none` for an optional without one.
--|
--| The errors are:
--| - `error.Syntax`: as for `parse`, and with `strict` a field's name twice in the header.
--| - `error.UnknownField`: with `ignore_unknown` off, a column that no field names.
--| - `error.MissingField`: a field has no column, no default value and is not an optional.
--| - `error.FieldCount`: a row has another number of fields than the header. With `keep_blank`, a blank line is a
--|   row of one field, so it is this error in a table of more than one column.
--| - `error.Type`: a cell does not convert.
fn decode(%T type, text str) -> Error![]T:
    var diag Diag = {}
    return decode(T, text, {}, &&diag)

--| Returns the records of `text` as values of `T`. On failure, `diag` tells where and why.
fn decode(%T type, text str, diag &&Diag) -> Error![]T:
    return decode(T, text, {}, diag)

--| Returns the records of `text` as values of `T`, read with `opts`.
fn decode(%T type, text str, opts Options) -> Error![]T:
    var diag Diag = {}
    return decode(T, text, opts, &&diag)

--| Returns the records of `text` as values of `T`, read with `opts`. On failure, `diag` tells where and why.
fn decode(%T type, text str, opts Options, diag &&Diag) -> Error![]T:
    #switch type.info(T):
        #case .struct:
            pass
        #else:
            meta.error('`csv.decode` reads records of a struct, not `' + type.name(T) + '`.')
    #info := type.info(T).!struct
    var lines []int = {}
    rows := read_rows(text, &opts, diag, &&lines)!
    var res []T = {}
    if rows.len() == 0:
        return res
    header := rows[0]
    -- Only a field's name: two columns that no field reads, such as two empty ones, are not in the way.
    if opts.strict:
        #for 0..info.fields.len() |i|:
            begin:
                #name := info.fields[i].name
                seen := false
                for header |&h|:
                    if h.* == #{name}:
                        if seen:
                            diag.line = lines[0]
                            diag.column = #{name}
                            diag.msg = 'The header has the column `%{#{name}}` twice.'
                            return error.Syntax
                        seen = true
    if !opts.ignore_unknown:
        for 0..header.len() |c|:
            name := header[c]
            known := false
            #for 0..info.fields.len() |i|:
                if name == #{info.fields[i].name}:
                    known = true
            if !known:
                diag.line = lines[0]
                -- The name comes from the input.
                diag.column = if (shows(name)) name else ''
                diag.msg = 'No field of `%{#{type.name(T)}}` takes column %{c + 1} of the header.'
                return error.UnknownField
    -- The column of each field, -1 for none.
    var cols []int = {}
    #for 0..info.fields.len() |i|:
        begin:
            #field := info.fields[i]
            col := header.index(#{field.name}) ?else -1
            if col < 0:
                #if !meta.has_field_default(T, field.name):
                    #switch type.info(field.type):
                        #case .option:
                            pass
                        #else:
                            diag.line = lines[0]
                            diag.column = #{field.name}
                            diag.msg = 'The header has no column `%{#{field.name}}`.'
                            return error.MissingField
            cols += col
    for 1..rows.len() |r|:
        row := rows[r]
        if row.len() != header.len():
            diag.line = lines[r]
            diag.msg = 'The row has %{row.len()} fields, but the header has %{header.len()}.'
            return error.FieldCount
        res += record(T, &row, cols, lines[r], opts.strict, diag)!
    return res

-fn record(%T type, row &[]str, cols [&]int, line int, strict bool, diag &&Diag) -> Error!T:
    #info := type.info(T).!struct
    -- Fields are initialized one by one. When one fails, it and the rest get zero values so that `res` is whole
    -- and is destructed as usual.
    var res T = undef
    #for 0..info.fields.len() |i|:
        begin:
            #field := info.fields[i]
            #has_default := meta.has_field_default(T, field.name)
            col := cols[#{i}]
            if col < 0 or (#{has_default} and row[col].len() == 0):
                #if has_default:
                    @ptr_init(*meta.access(res, field.name), meta.field_default(T, field.name))
                #else:
                    @ptr_init(*meta.access(res, field.name), zero(field.type))
            else:
                elem := cell(field.type, row[col], strict, diag) !else |err|:
                    #for i..info.fields.len() |j|:
                        #rest := info.fields[j]
                        @ptr_init(*meta.access(res, rest.name), zero(rest.type))
                    diag.line = line
                    diag.column = #{field.name}
                    return err
                @ptr_init(*meta.access(res, field.name), elem)
    return res

-fn cell(%T type, s str, strict bool, diag &&Diag) -> Error!T:
    #if T == str:
        return s
    #else:
        #switch type.info(T):
            #case .option |info|:
                if s.len() == 0:
                    return none
                payload := cell(info.child, s, strict, diag)!
                return payload
            #else:
                if strict and s.len() > 0 and (is_space(s[0]) or is_space(s[s.len() - 1])):
                    diag.msg = 'A cell for `%{#{type.name(T)}}` has spaces around it.'
                    return error.Type
                return cell_plain(T, s, strict, diag)

-fn cell_plain(%T type, s str, strict bool, diag &&Diag) -> Error!T:
    #if T == bool:
        if strict:
            switch s:
                case 'true': return true
                case 'false': return false
                else: return mismatch(diag, s, #{type.name(T)})
        switch s.trim({' ', '\t'}).lower():
            case 'true', '1':
                return true
            case 'false', '0':
                return false
            else:
                return mismatch(diag, s, #{type.name(T)})
    #else T == float:
        x := float.parse(s.trim({' ', '\t'})) !else return mismatch(diag, s, 'float')
        -- A finite number too large for the type is not read as `inf`. `json` does not do so either.
        if (x > float_max or x < -float_max) and !s.lower().contains('inf'):
            return mismatch(diag, s, 'float')
        return x
    #else T == f32:
        x := float.parse(s.trim({' ', '\t'})) !else return mismatch(diag, s, 'f32')
        if (x > f32_max or x < -f32_max) and !s.lower().contains('inf'):
            return mismatch(diag, s, 'f32')
        return f32(x)
    #else:
        #switch type.info(T):
            #case .int |info|:
                x := int.parse(s.trim({' ', '\t'})) !else return mismatch(diag, s, #{type.name(T)})
                #if info.bits < 64:
                    if x < -(1 << (info.bits - 1)) or x >= (1 << (info.bits - 1)):
                        return mismatch(diag, s, #{type.name(T)})
                return T(x)
            #case .raw |info|:
                x := parse_unsigned(s.trim({' ', '\t'})) ?else return mismatch(diag, s, #{type.name(T)})
                #if info.bits < 64:
                    if x >= (r64(1) << r64(info.bits)):
                        return mismatch(diag, s, #{type.name(T)})
                    return @bitTrunc(T, x)
                #else:
                    return x
            #case .enum:
                name := s.trim({' ', '\t'})
                #for 0..meta.enum_values(T).len() |i|:
                    begin:
                        #Case := meta.enum_values(T)[i]
                        if name == #{meta.enum_case(Case).name}:
                            return Case
                return mismatch(diag, s, #{type.name(T)})
            #else:
                meta.error('`csv.decode` does not support a field of `' + type.name(T) + '`.')

-- Decimal digits as an `r64`, up to 2^64 - 1.
-fn parse_unsigned(s str) -> ?r64:
    if s.len() == 0:
        return none
    v := r64(0)
    for 0..s.len() |i|:
        b := s[i]
        if b < '0' or b > '9':
            return none
        d := r64(b - '0')
        -- v * 10 + d must stay below 2^64.
        if v > (r64(0xffffffffffffffff) - d) / 10:
            return none
        v = v * 10 + d
    return v

-const float_max = 1.7976931348623157e308
-const f32_max = 3.4028234663852886e38

-- The cell is in the message when it `shows`, as it comes from the input.
-fn mismatch(diag &&Diag, s str, type_name str) -> Error:
    diag.msg = if (shows(s)) '`%{s}` is not a `%{type_name}`.' else 'The cell is not a `%{type_name}`.'
    return error.Type

-- Whether text from the input can go in a message: at most 64 bytes of UTF-8 with no control byte (C0, DEL or C1) and
-- no backtick.
-fn shows(s str) -> bool:
    if s.len() > 64 or !str.is_utf8(s.span()):
        return false
    for 0..s.len() |i|:
        c := s[i]
        if c < 0x20 or c == 0x7f or c == '`':
            return false
        -- U+0080 to U+009F are 0xc2 0x80 to 0xc2 0x9f.
        if c == 0xc2 and i + 1 < s.len() and s[i + 1] < 0xa0:
            return false
    return true

-fn zero(%T type) -> T:
    #if T == str:
        return ''
    #else T == bool:
        return false
    #else T == float:
        return 0.0
    #else T == f32:
        return f32(0.0)
    #else:
        #switch type.info(T):
            #case .int:
                return T(0)
            #case .raw:
                return T(0)
            #case .option:
                return none
            #case .enum:
                return #{meta.enum_values(T)[0]}
            #else:
                meta.error('`csv.decode` does not support a field of `' + type.name(T) + '`.')

--| Returns the text of `records`, the reverse of `decode`. The records are structs, and their field names make the
--| header row. `none` is written as an empty field, and an enum as its case name.
fn encode(records [&const]%T) -> str:
    return encode(records, {})

--| Returns the text of `records`, written with `opts`.
fn encode(records [&const]%T, opts Options) -> str:
    #switch type.info(T):
        #case .struct:
            pass
        #else:
            meta.error('`csv.encode` writes records of a struct, not `' + type.name(T) + '`.')
    #info := type.info(T).!struct
    end := if (opts.crlf) '\r\n' else '\n'
    var header []str = {}
    #for 0..info.fields.len() |i|:
        header += #{info.fields[i].name}
    var lines []str = {format_row(header, opts), end}
    for 0..records.len() |r|:
        var fields []str = {}
        #for 0..info.fields.len() |i|:
            begin:
                #field := info.fields[i]
                fields += cell_text(&meta.access(records[r], field.name))
        lines += format_row(fields, opts)
        lines += end
    return lines.join('')

-fn cell_text(x &%T) -> str:
    #if T == str:
        return x.*
    #else T == bool or T == float or T == f32:
        return str(x.*)
    #else:
        #switch type.info(T):
            #case .int:
                return str(x.*)
            #case .raw:
                return x.fmt(.dec)
            #case .option:
                if meta.is_none(x):
                    return ''
                payload := meta.access_option_payload(x.*)
                return cell_text(&payload)
            #case .enum:
                return meta.enum_name(x.*)
            #else:
                meta.error('`csv.encode` does not support a field of `' + type.name(T) + '`.')
