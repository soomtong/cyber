use os
use t 'test'

-- parse_env: the syntax of a `.env` file.
text := '''# settings
A=1
export B = two words  # a comment
C="x\\ny\\t\\"q\\" \\\\ \\z"
D='raw \\n # not a comment'
E=a#b
F=
G="multi
line" # after
H=`back tick`
  I.x-y	=	tabbed
A=again
'''
vars := os.parse_env(text)!
t.eq(9, vars.size())
t.eq('again', vars['A'])
t.eq('two words', vars['B'])
t.eq('x\ny\t"q" \\ \\z', vars['C'])
t.eq('raw \\n # not a comment', vars['D'])
t.eq('a#b', vars['E'])
t.eq('', vars['F'])
t.eq('multi\nline', vars['G'])
t.eq('back tick', vars['H'])
t.eq('tabbed', vars['I.x-y'])

-- `\r\n` line breaks, a byte order mark, no break at the end.
crlf := os.parse_env('\xef\xbb\xbfA=1\r\nB="two\r\nlines"\r\n\r\nC=3')!
t.eq('1', crlf['A'])
t.eq('two\nlines', crlf['B'])
t.eq('3', crlf['C'])
t.eq(0, os.parse_env('')!.size())
t.eq(0, os.parse_env('\n  \n# only\n')!.size())

-- Lone `\r` breaks. A value that is only a comment is empty, a `#` without a space before it is text.
cr := os.parse_env('A=1\rB= # note\rC=#x\rD="q" # c')!
t.eq('1', cr['A'])
t.eq('', cr['B'])
t.eq('#x', cr['C'])
t.eq('q', cr['D'])

-- `${NAME}` stays as it is.
t.eq('${HOME}/x', os.parse_env('P=${HOME}/x')!['P'])

-- Errors tell the line.
fn syntax(text str) -> os.EnvDiag:
    var diag os.EnvDiag = {}
    err := os.parse_env(text, &&diag).unwrap_error()
    t.eq(error.Syntax, err)
    return diag

var d os.EnvDiag = syntax('A=1\nsk-secret-value\n')
t.eq(2, d.line)
t.eq('Expected `=` after the name on line 2.', d.msg)
d = syntax('1A=x')
t.eq('Expected a variable name on line 1.', d.msg)
d = syntax('=x')
t.eq('Expected a variable name on line 1.', d.msg)
d = syntax('A=1\nB="open\nC=2\n')
t.eq(2, d.line)
t.eq('The quoted value of `B` that starts on line 2 does not end.', d.msg)
d = syntax('A="x" y')
t.eq('Expected the end of the line after the quoted value of `A` on line 1.', d.msg)
d = syntax('A="a\nb"\nB\n')
t.eq(3, d.line)
d = syntax('A=1\rB=2\rC\r')
t.eq(3, d.line)
d = syntax('A="x" # c\nB\n')
t.eq(2, d.line)
-- No NUL byte in a value, and no long name in a message.
d = syntax('A=1\nSECRET=abc\x00def\n')
t.eq('The value of `SECRET` on line 2 has a NUL byte, which no environment variable can hold.', d.msg)
d = syntax('%{'K'.repeat(65)}="open')
t.eq('The quoted value of a variable that starts on line 1 does not end.', d.msg)

-- load_env_file: the environment wins unless `override`.
tmp := os.temp_dir() + '/cy-os-env-%{os.pid()}.env'
os.write_file(tmp, 'CY_ENV_NEW=new value\nCY_ENV_SET=from file\n')!
os.set_env('CY_ENV_SET', 'kept')!
os.load_env_file(tmp)!
t.eq('new value', os.get_env('CY_ENV_NEW').?)
t.eq('kept', os.get_env('CY_ENV_SET').?)
os.load_env_file(tmp, {override: true})!
t.eq('from file', os.get_env('CY_ENV_SET').?)

-- A file with an error sets nothing.
os.write_file(tmp, 'CY_ENV_PART=1\nbroken\n')!
var diag os.EnvDiag = {}
t.eq(error.Syntax, os.load_env_file(tmp, {}, &&diag).unwrap_error())
t.eq(2, diag.line)
t.eq(true, os.get_env('CY_ENV_PART') == none)
t.eq(error.NotFound, os.load_env_file(tmp + '.none').unwrap_error())
os.remove_file(tmp)!
os.unset_env('CY_ENV_NEW')!
os.unset_env('CY_ENV_SET')!

--cytest: pass
