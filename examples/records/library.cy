-- Keeps the loans of a small library from a log of what happened each day. The domain version of
-- `examples/library.cy`: a log line is read into a `Request`, the library answers with a `Receipt` or a `LoanError`,
-- and printing happens only in `main`.
-- A loan is due in 14 days, a renewal adds 14 days to a loan that is not late, and a book back late costs 25 cents a
-- day. A member has at most 3 books. The log comes from a file, or is a built-in sample, and the end shows what is out
-- on the day of the last line, or on `-today=YYYY-MM-DD`:
--   cyber examples/records/library.cy
--   cyber examples/records/library.cy -today=2026-04-01 log.txt
-- A log line is `<date> <member> borrow|return|renew <book>`.
use os
use time

-- Domain

type Cents(int):
    with Ops[`+`, `>`]

type MemberId(str)
type BookId(str)

const LoanDays = 14
const FinePerDay = 25
const MaxLoans = 3

type Book:
    title str
    copies int

type Loan:
    member MemberId
    book BookId
    due time.Date
    renewed bool

type Library:
    books Map[BookId, Book]
    loans []Loan
    -- What each member owes.
    fines Map[MemberId, Cents]

type LoanError error:
    case NoSuchBook
    case NoCopyLeft
    case AlreadyHas
    case TooMany
    case NotBorrowed
    case Late
    case RenewedOnce

type Action enum:
    case borrow
    -- A keyword is a case name in backticks.
    case `return`
    case renew

-- What a member asks for on a day.
type Request:
    day time.Date
    member MemberId
    action Action
    book BookId

-- What came of a request. The dates are when the book is due, and the number is how many days it was late.
type Receipt enum:
    case borrowed time.Date
    case returned int
    case renewed time.Date

fn fine(days_late int) -> Cents:
    return Cents{days_late * FinePerDay}

fn (&Loan) days_late(day time.Date) -> int:
    return max(0, day - self.due)

fn due_after(day time.Date) -> time.Date:
    return day.add_days(LoanDays) !else panic('A date past the range of `time.Date`.')

fn (&Library) copies_out(book BookId) -> int:
    return self.loans.count(|l| l.book == book)

fn (&Library) held_by(member MemberId) -> int:
    return self.loans.count(|l| l.member == member)

fn (&Library) find(member MemberId, book BookId) -> ?int:
    for self.loans |i, l|:
        if l.member == member and l.book == book:
            return i
    return none

fn (&&Library) borrow(day time.Date, member MemberId, book BookId) -> LoanError!time.Date:
    b := self.books.get(book) ?else return .NoSuchBook
    if self.find(member, book) != none:
        return .AlreadyHas
    if self.copies_out(book) >= b.copies:
        return .NoCopyLeft
    if self.held_by(member) >= MaxLoans:
        return .TooMany
    due := due_after(day)
    self.loans += Loan{member: member, book: book, due: due, renewed: false}
    return due

-- Ends the loan, fines the member for a late book and returns the days it was late.
fn (&&Library) give_back(day time.Date, member MemberId, book BookId) -> LoanError!int:
    i := self.find(member, book) ?else return .NotBorrowed
    late := self.loans[i].days_late(day)
    self.loans.remove(i)
    if late > 0:
        owed := self.fines.get(member) ?else Cents{0}
        self.fines[member] = owed + fine(late)
    return late

fn (&&Library) renew(day time.Date, member MemberId, book BookId) -> LoanError!time.Date:
    i := self.find(member, book) ?else return .NotBorrowed
    loan := &&self.loans[i]
    if loan.days_late(day) > 0:
        return .Late
    if loan.renewed:
        return .RenewedOnce
    loan.due = due_after(loan.due)
    loan.renewed = true
    return loan.due

fn (&&Library) handle(r Request) -> LoanError!Receipt:
    switch r.action:
        case .borrow: return Receipt.borrowed(self.borrow(r.day, r.member, r.book)!)
        case .`return`: return Receipt.returned(self.give_back(r.day, r.member, r.book)!)
        case .renew: return Receipt.renewed(self.renew(r.day, r.member, r.book)!)

-- Reading

-- The request in a log line, or none for a line that is not one.
fn Request::parse(line str) -> ?Request:
    words := line.split()
    if words.len() != 4:
        return none
    day := time.parse_date(words[0]) !else return none
    action := Action.from_name(words[2]) ?else return none
    return Request{day: day, member: MemberId{words[1]}, action: action, book: BookId{words[3]}}

-- Words

fn (Cents) text() -> str:
    return '$%{self.0 / 100}.%{(self.0 % 100).fmt(.dec, {pad: '0', width: 2})}'

fn days(n int) -> str:
    return if (n == 1) '1 day' else '%{n} days'

-- The title of the book, or the code of one that the library does not have.
fn (&Library) title(book BookId) -> str:
    return self.books.get(book)?.title ?else book.0

fn (&Request) head() -> str:
    return '%{self.day} %{self.member.0.pad_right(4)}'

fn (&Library) receipt_text(r Request, receipt Receipt) -> str:
    title := self.title(r.book)
    return switch receipt:
        case .borrowed |due| => '%{r.head()} borrows %{title}, due %{due}'
        case .renewed |due| => '%{r.head()} renews %{title}, due %{due}'
        case .returned |late| => if (late == 0) '%{r.head()} returns %{title}' else '%{r.head()} returns %{title}, %{days(late)} late: %{fine(late).text()}'

fn (&Library) refusal_text(r Request, err LoanError) -> str:
    title, member := self.title(r.book), r.member.0
    why := switch err:
        case .NoSuchBook => 'there is no book `%{r.book.0}`'
        case .NoCopyLeft => 'every copy of %{title} is out'
        case .AlreadyHas => '%{member} has %{title} already'
        case .TooMany => '%{member} has %{MaxLoans} books already'
        case .NotBorrowed => '%{member} does not have %{title}'
        case .Late => '%{title} is late and must come back first'
        case .RenewedOnce => '%{title} was renewed once already'
    return '%{r.head()} can not %{r.action.name()} %{r.book.0}: %{why}'

fn (&Library) report(today time.Date) -> str:
    lines := []str{'\nOn %{today}:'}
    if self.loans.len() == 0:
        lines += '  No book is out.'
    for self.loans |l|:
        late := l.days_late(today)
        state := if (late > 0) '%{days(late)} late, %{fine(late).text()} so far' else 'due %{l.due}'
        lines += '  %{l.member.0.pad_right(4)} %{self.title(l.book).pad_right(26)} %{state}'
    members := self.fines.keys()
    members.sort(|a, b| a.0 < b.0)
    for members |m|:
        lines += '  %{m.0} owes %{self.fines[m].text()}'
    return lines.join('\n')

-- Program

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

fn sample_library() -> Library:
    return Library{
        books: Map[BookId, Book]{
            (BookId{'B1'}): {title: 'The Hobbit', copies: 2},
            (BookId{'B2'}): {title: 'Dune', copies: 1},
            (BookId{'B3'}): {title: 'Beloved', copies: 1},
            (BookId{'B4'}): {title: 'The Left Hand of Darkness', copies: 1},
        },
        loans: {},
        fines: Map[MemberId, Cents]{},
    }

fn main() -> !void:
    log := SampleLog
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
    lib := sample_library()
    var last ?time.Date = none
    for log.lines() |i, raw|:
        line := raw.trim()
        if line.len() == 0 or line.starts_with('#'):
            continue
        request := Request.parse(line) ?else:
            eprint('Line %{i + 1}: expected `<date> <member> borrow|return|renew <book>`, found `%{line}`.')
            os.exit(1)
        last = request.day
        receipt := lib.handle(request) !else |err|:
            print(lib.refusal_text(request, err))
            continue
        print(lib.receipt_text(request, receipt))
    print(lib.report(today ?else last ?else return))
