-- A bank account as a value: a deposit or a withdrawal takes an account and gives the next one, and the rule that an
-- account is never overdrawn lives in one place. The domain version of `examples/account.cy`:
--   cyber examples/money/account.cy

-- Domain

-- Money in cents, so that sums are exact.
type Cents(int):
    with Ops[`+`, `-`, `<`, `>`]

type AccountError error:
    case InsufficientFunds
    case NotPositive

type Account:
    name str
    -- Private: only `open`, `deposit` and `withdraw` make an account, so none is overdrawn.
    -balance Cents

fn Account::open(name str) -> Account:
    return {name: name, balance: Cents{0}}

fn (&Account) deposit(amount Cents) -> AccountError!Account:
    if !(amount > Cents{0}):
        return .NotPositive
    return Account{name: self.name, balance: self.balance + amount}

fn (&Account) withdraw(amount Cents) -> AccountError!Account:
    if !(amount > Cents{0}):
        return .NotPositive
    if amount > self.balance:
        return .InsufficientFunds
    return Account{name: self.name, balance: self.balance - amount}

-- Words

fn (&Account) statement(title str) -> str:
    return '%{title}, %{self.name}, %{self.balance.0 / 100.0}'

-- Program

fn main() -> !void:
    opened := Account.open('Savings')
    print(opened.statement('Initial'))
    paid_in := opened.deposit(Cents{1000_00})!
    print(paid_in.statement('After deposit'))
    -- `paid_in.withdraw(Cents{2000_00})!` fails with `error.InsufficientFunds`.
    print(paid_in.withdraw(Cents{100_00})!.statement('After withdraw'))
