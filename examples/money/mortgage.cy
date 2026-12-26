-- Works out the monthly payment of a fixed rate mortgage, or how long a monthly payment takes to pay one back. The
-- domain version of `examples/mortgage.cy`: the schedule and the reasons it cannot be made are values, and the words
-- for them are made apart from the sums.
--   cyber examples/money/mortgage.cy payment 300000 6.5 30     (loan, yearly interest in %, years)
--   cyber examples/money/mortgage.cy payoff 300000 6.5 2500    (loan, yearly interest in %, monthly payment)
--   cyber examples/money/mortgage.cy
use math
use os

-- Domain

-- Money is kept in cents, so each month's interest rounds to a cent like a bank statement.
type Cents(int):
    with Ops[`+`, `-`, `<`, `<=`, `>`]

fn Cents::of(money float) -> Cents:
    return Cents{int(math.round(money * 100))}

type Months(int):
    with Ops[`<`]

-- A part of a month counts as a whole one, so 0.01 years is 1 month.
fn Months::of_years(years float) -> Months:
    return Months{int(math.ceil(years * 12))}

const MaxYears = 50
const MaxTerm = Months{MaxYears * 12}

type Mortgage:
    amount Cents
    -- The interest of a month as a share: 0.005 for 6% a year.
    rate float

fn Mortgage::at_yearly(amount Cents, percent float) -> Mortgage:
    return {amount: amount, rate: percent / 100 / 12}

-- The payments that pay a loan back.
type Schedule:
    loan Cents
    payment Cents
    months Months
    -- The last payment can be smaller than the others.
    last Cents
    interest Cents

type PayoffError error:
    -- The payment is not more than the interest of the first month, so the loan never shrinks.
    case NeverShrinks
    case TooLong

-- The interest of a month on `balance`, to the cent.
fn (&Mortgage) interest(balance Cents) -> Cents:
    return Cents{int(math.round(balance.0 * self.rate))}

-- The payment that pays the loan back in `term`, rounded up to a cent so that the last payment is not larger.
fn (&Mortgage) payment_for(term Months) -> Cents:
    if self.rate == 0:
        return Cents{(self.amount.0 + term.0 - 1) / term.0}
    growth := (1 + self.rate) ** float(term.0)
    return Cents{int(math.ceil(self.amount.0 * self.rate * growth / (growth - 1)))}

-- How `payment` pays the loan back.
fn (&Mortgage) pay_off(payment Cents) -> PayoffError!Schedule:
    if payment <= self.interest(self.amount):
        return .NeverShrinks
    return self.repay(payment)!

-- Pays `payment` each month until nothing is owed. A payment that `payment_for` gives needs no check first. For a tiny
-- loan at a high interest it can still be `TooLong`: in whole cents it is no more than the interest.
fn (&Mortgage) repay(payment Cents) -> PayoffError!Schedule:
    balance, months, last, total := self.amount, Months{0}, Cents{0}, Cents{0}
    while balance > Cents{0}:
        if !(months < MaxTerm):
            return .TooLong
        interest := self.interest(balance)
        total = total + interest
        balance = balance + interest
        last = min(payment, balance)
        balance = balance - last
        months = Months{months.0 + 1}
    return Schedule{loan: self.amount, payment: payment, months: months, last: last, interest: total}

-- Reading

type Mode enum:
    -- The monthly payment that pays the loan back in a number of years.
    case payment
    -- How long a monthly payment takes to pay the loan back.
    case payoff

-- A number that the program asks for. Only the interest rate can be 0.
type Field:
    name str
    max float
    zero_ok bool = false

const MaxMoney = 1_000_000_000.0
const Loan = Field{name: 'Loan amount', max: MaxMoney}
const Interest = Field{name: 'Yearly interest (%)', max: 100.0, zero_ok: true}
const Years = Field{name: 'Years', max: float(MaxYears)}
const Payment = Field{name: 'Monthly payment', max: MaxMoney}

fn (Mode) fields() -> [3]Field:
    return switch self:
        case .payment => {Loan, Interest, Years}
        case .payoff => {Loan, Interest, Payment}

type InputError error:
    case NotANumber
    case OutOfRange

type ModeError error:
    case NotAMode

fn (&Field) parse(text str) -> InputError!float:
    x := float.parse(text.trim()) !else return .NotANumber
    low_ok := if (self.zero_ok) x >= 0 else x > 0
    -- Written so that NaN, which passes no comparison, is turned away too.
    if !(low_ok and x <= self.max):
        return .OutOfRange
    return x

fn Mode::parse(text str) -> ModeError!Mode:
    return switch text.trim():
        case 'payment' => .payment
        case 'payoff' => .payoff
        else => return .NotAMode

-- Words

-- Money with the digits in groups of three: 1,896.21.
fn (Cents) text() -> str:
    return (self.0 / 100.0).fmt({places: 2, sep: ','})

-- `n` of `word`: 1 year, 2 years.
fn count(n int, word str) -> str:
    return if (n == 1) '1 %{word}' else '%{n} %{word}s'

-- 24 years and 9 months.
fn (Months) text() -> str:
    years, rest := self.0 / 12, self.0 % 12
    parts := []str{}
    if years > 0:
        parts += count(years, 'year')
    if rest > 0:
        parts += count(rest, 'month')
    return parts.join(' and ')

-- What the payments come to, and the last one when it is smaller.
fn (&Schedule) totals() -> str:
    lines := []str{}
    if self.last < self.payment:
        lines += 'The last payment:  %{self.last.text()}'
    lines += 'Total interest:    %{self.interest.text()}'
    lines += 'Total paid:        %{(self.loan + self.interest).text()}'
    return lines.join('\n')

fn (&Mortgage) explain(err PayoffError, payment Cents) -> str:
    return switch err:
        case .NeverShrinks => 'A payment of %{payment.text()} does not cover the first month\'s interest of %{self.interest(self.amount).text()}.'
        case .TooLong => 'A payment of %{payment.text()} takes more than %{MaxYears} years.'

fn (&Field) explain(err InputError, text str) -> str:
    bound := if (self.zero_ok) 'at least 0' else 'above 0'
    return switch err:
        case .NotANumber => '`%{text.trim()}` is not a number.'
        case .OutOfRange => '%{self.name} must be %{bound} and at most %{self.max.fmt({places: 0, sep: ','})}.'

fn explain_mode(err ModeError, text str) -> str:
    return switch err:
        case .NotAMode => 'Choose `payment` or `payoff`, found `%{text.trim()}`.'

-- Program

-- What `parse` makes of `arg`, or of the input when there is none: at a terminal it asks until the answer is good,
-- and from a pipe the next line decides.
fn read(arg ?str, prompt str, parse Func[fn(str) -> %E!%T], explain Func[fn(E, str) -> str]) -> !?T:
    while:
        text := arg ?else (os.input(prompt)! ?else return none)
        x := parse(text) !else |err|:
            eprint(explain(err, text))
            if arg != none or !os.stdin().is_terminal():
                return none
            continue
        return x

fn read_field(field Field, arg ?str) -> !?float:
    return read(arg, '%{field.name}: ', |text| field.parse(text), |err, text| field.explain(err, text))!

fn main() -> !void:
    args := os.args()[1..]
    mode := read(args.get(0), 'Find the monthly payment or the payoff time? (payment/payoff) ', Mode.parse, explain_mode)! ?else os.exit(1)
    fields := mode.fields()
    if args.len() > 1 and args.len() != 1 + fields.len():
        eprint('Expected %{fields.len()} numbers: %{fields[0].name}, %{fields[1].name}, %{fields[2].name}. Give none to be asked for them.')
        os.exit(1)
    amount := read_field(fields[0], args.get(1))! ?else os.exit(1)
    percent := read_field(fields[1], args.get(2))! ?else os.exit(1)
    answer := read_field(fields[2], args.get(3))! ?else os.exit(1)

    loan := Mortgage.at_yearly(Cents.of(amount), percent)
    term := Months.of_years(answer)
    payment := if (mode == .payment) loan.payment_for(term) else Cents.of(answer)
    schedule := (if (mode == .payment) loan.repay(payment) else loan.pay_off(payment)) !else |err|:
        eprint(loan.explain(err, payment))
        os.exit(1)
    switch mode:
        case .payment:
            print('Monthly payment:   %{payment.text()} for %{term.text()}')
        case .payoff:
            print('Paid off in:       %{schedule.months.text()}, %{count(schedule.months.0, 'payment')}')
    print(schedule.totals())
