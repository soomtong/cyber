-- Converts whole numbers from binary to decimal and back. Name the base of the numbers you give, `bin` or `dec`, and
-- each number comes out in the other base. The numbers come from the command line, or a line at a time from a
-- terminal (an empty line stops) or a pipe:
--   cyber examples/binary.cy bin 1011 -110
--   cyber examples/binary.cy dec 11 255
--   cyber examples/binary.cy
--   printf '1011\n110\n' | cyber examples/binary.cy bin
use os

-- The base of the numbers given and its name in messages.
type Base enum:
    case bin
    case dec

fn (Base) name() -> str:
    return switch self:
        case .bin => 'binary'
        case .dec => 'decimal'

fn (Base) format() -> NumberFormat:
    return switch self:
        case .bin => .bin
        case .dec => .dec

fn (Base) other() -> Base:
    return switch self:
        case .bin => .dec
        case .dec => .bin

fn parse_base(text str) -> ?Base:
    switch text.trim():
        case 'bin':
            return .bin
        case 'dec':
            return .dec
        else:
            eprint('Choose the base of the numbers, `bin` or `dec`, found `%{text.trim()}`.')
            return none

-- Prints the number in `text`, which is written in `base`, in the other base. Returns whether `text` was a number, and
-- says what is wrong with it when it was not.
fn convert(text str, base Base) -> bool:
    digits := text.trim()
    n := int.parse(digits, base.format()) !else |err|:
        if err == error.Overflow:
            eprint('`%{digits}` is outside the range of a 64-bit int.')
        else:
            eprint('`%{digits}` is not a %{base.name()} number.')
        return false
    print('%{digits} = %{n.fmt(base.other().format())}')
    return true

-- The base from the command line, or asked for until the answer is good at a terminal.
fn read_base(args []str) -> !?Base:
    if args.len() > 0:
        return parse_base(args[0])
    while os.input('Convert numbers from binary or decimal? (bin/dec) ')! |line|:
        if parse_base(line) |base|:
            return base
        if !os.stdin().is_terminal():
            return none
    return none

fn main() -> !void:
    args := os.args()[1..]
    base := read_base(args)! ?else os.exit(1)
    all_ok := true
    if args.len() > 1:
        for args[1..] |text|:
            all_ok = convert(text, base) and all_ok
    else:
        while os.input('%{base.name()} number: ')! |line|:
            if line.trim().len() == 0:
                break
            all_ok = convert(line, base) and all_ok
    if !all_ok:
        os.exit(1)
