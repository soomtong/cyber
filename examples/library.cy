-- Keeps the loans of a small library from a log of what happened each day: a member borrows, returns or renews a
-- book. A loan is due in 14 days, a renewal adds 14 days to a loan that is not late, and a book back late costs
-- 25 cents a day. A member has at most 3 books. The log comes from a file or a pipe, or is a built-in sample
-- without them, and the end shows what is out on the day of the last line, or on `-today=YYYY-MM-DD`:
--   cyber examples/library.cy
--   cyber examples/library.cy -today=2026-04-01 log.txt
-- A log line is `<date> <member> borrow|return|renew <book>`.
use os
use time

const Catalog = '''B1 | The Hobbit | J. R. R. Tolkien | 2
B2 | Dune | Frank Herbert | 1
B3 | Beloved | Toni Morrison | 1
B4 | The Left Hand of Darkness | Ursula K. Le Guin | 1
'''

const SampleLog = '''2026-03-02 ann borrow B1
2026-03-02 ann borrow B2
2026-03-03 ben borrow B2
2026-03-03 ben borrow B1
2026-03-05 cy borrow B1
2026-03-10 ann renew B2
2026-03-12 ann return B1
2026-03-12 cy borrow B1
2026-03-20 ben renew B1
2026-03-25 ben return B1
2026-03-25 ann borrow B3
2026-03-25 ann borrow B4
2026-03-26 ann borrow B1
2026-03-31 ann return B2
'''

const LoanDays = 14
const FinePerDay = 25
const MaxLoans = 3

type Book:
    title  str
    author str
    copies int

type Loan:
    member  str
    book    str
    due     time.Date
    renewed bool

type Action enum:
    case borrow
    case give_back
    case renew

type LoanError error:
    case NoSuchBook
    case NoCopyLeft
    case TooMany
    case NotBorrowed
    case Late
    case RenewedOnce

type Library:
    books Map[str, Book]
    loans []Loan
    -- The fines that each member owes, in cents.
    fines Map[str, int]

fn money(cents int) -> str:
    return '$%{cents / 100}.%{(cents % 100).fmt(.dec, {pad='0', width=2})}'

fn days(n int) -> str:
    return if (n == 1) '1 day' else '%{n} days'

fn parse_action(word str) -> ?Action:
    return switch word:
        case 'borrow' => .borrow
        case 'return' => .give_back
        case 'renew' => .renew
        else => none

fn (&Library) out(book str) -> int:
    n := 0
    for self.loans |l|:
        if l.book == book:
            n += 1
    return n

fn (&Library) find(member str, book str) -> ?int:
    for self.loans |i, l|:
        if l.member == member and l.book == book:
            return i
    return none

fn (&&Library) borrow(day time.Date, member str, book str) -> LoanError!time.Date:
    b := self.books.get(book) ?else return .NoSuchBook
    if self.out(book) >= b.copies:
        return .NoCopyLeft
    held := 0
    for self.loans |l|:
        if l.member == member:
            held += 1
    if held >= MaxLoans:
        return .TooMany
    due := day.add_days(LoanDays) !else panic('A date past the range of `time.Date`.')
    self.loans += Loan{member=member, book=book, due=due, renewed=false}
    return due

-- Ends the loan and returns the fine for the days it is late, 0 when it is not.
fn (&&Library) give_back(day time.Date, member str, book str) -> LoanError!int:
    i := self.find(member, book) ?else return .NotBorrowed
    late := max(0, day - self.loans[i].due)
    self.loans.remove(i)
    fine := late * FinePerDay
    if fine > 0:
        self.fines.get_or_put(member, 0).* += fine
    return fine

fn (&&Library) renew(day time.Date, member str, book str) -> LoanError!time.Date:
    i := self.find(member, book) ?else return .NotBorrowed
    if day > self.loans[i].due:
        return .Late
    if self.loans[i].renewed:
        return .RenewedOnce
    self.loans[i].due = self.loans[i].due.add_days(LoanDays) !else panic('A date past the range of `time.Date`.')
    self.loans[i].renewed = true
    return self.loans[i].due

fn (&Library) why(err LoanError, member str, book str) -> str:
    title := self.books.get(book)?.title ?else book
    return switch err:
        case .NoSuchBook => 'there is no book `%{book}`'
        case .NoCopyLeft => 'every copy of %{title} is out'
        case .TooMany => '%{member} has %{MaxLoans} books already'
        case .NotBorrowed => '%{member} does not have %{title}'
        case .Late => '%{title} is late and must come back first'
        case .RenewedOnce => '%{title} was renewed once already'

-- Runs one line of the log. Returns its date, or none for a line that is not a log line.
fn (&&Library) run(line str) -> ?time.Date:
    words := line.split()
    if words.len() != 4:
        return none
    day := time.parse_date(words[0]) !else return none
    action := parse_action(words[2]) ?else return none
    member, book := words[1], words[3]
    title := self.books.get(book)?.title ?else book
    head := '%{day.format()} %{member.pad_right(4)}'
    try:
        switch action:
            case .borrow:
                due := self.borrow(day, member, book)!
                print('%{head} borrows %{title}, due %{due.format()}')
            case .give_back:
                fine := self.give_back(day, member, book)!
                late := if (fine > 0) ', %{days(fine / FinePerDay)} late: %{money(fine)}' else ''
                print('%{head} returns %{title}%{late}')
            case .renew:
                due := self.renew(day, member, book)!
                print('%{head} renews %{title}, due %{due.format()}')
    else |err|:
        print('%{head} can not %{words[2]} %{book}: %{self.why(err, member, book)}')
    return day

fn parse_catalog(text str) -> Map[str, Book]:
    res := Map[str, Book]{}
    for text.split('\n') |line|:
        parts := line.split('|')
        if parts.len() != 4:
            continue
        copies := int.parse(parts[3].trim()) !else 1
        res[parts[0].trim()] = Book{title=parts[1].trim(), author=parts[2].trim(), copies=copies}
    return res

fn (&Library) report(today time.Date):
    print('\nOn %{today.format()}:')
    if self.loans.len() == 0:
        print('  No book is out.')
    for self.loans |l|:
        late := today - l.due
        state := if (late > 0) '%{days(late)} late, %{money(late * FinePerDay)} so far' else 'due %{l.due.format()}'
        print('  %{l.member.pad_right(4)} %{self.books[l.book].title.pad_right(26)} %{state}')
    members := []str{}
    for self.fines |e|:
        members += e.key
    members.sort()
    for members |m|:
        print('  %{m} owes %{money(self.fines[m])}')

fn main() -> !void:
    var log str = SampleLog
    var today ?time.Date = none
    for os.args()[1..] |arg|:
        if arg.starts_with('-today='):
            today = time.parse_date(arg[7..]) !else:
                eprint('`%{arg}` needs a date, such as `-today=2026-04-01`.')
                os.exit(1)
        else:
            log = os.read_file(arg) !else |err|:
                eprint('%{arg}: %{err}')
                os.exit(1)
    lib := Library{books=parse_catalog(Catalog), loans={}, fines=Map[str, int]{}}
    var last ?time.Date = none
    for log.split('\n') |i, line|:
        if line.trim().len() == 0 or line.starts_with('#'):
            continue
        last = lib.run(line) ?else:
            eprint('Line %{i + 1}: expected `<date> <member> borrow|return|renew <book>`, found `%{line}`.')
            os.exit(1)
    lib.report(today ?else last ?else return)
