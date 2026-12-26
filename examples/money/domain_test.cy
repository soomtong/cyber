-- Tests of the domain rules of this directory. No input, no output, no files.
use account './account.cy'
use card_check './card_check.cy'
use change './change.cy'
use mortgage './mortgage.cy'
use tax './tax.cy'
use test
use vending './vending_machine.cy'

-- The result `res` must be the error `exp`.
fn eq_err(exp error, res %E!%T):
    _ = res !else |err|:
        var got error = err
        test.eq(exp, got)
        return
    test.fail('expected %{exp}, found a value')

-- An account is never overdrawn, and a refused withdrawal has no next account.
savings := account.Account.open('Savings').deposit(account.Cents{500})!
test.eq('Left, Savings, 2.0', savings.withdraw(account.Cents{300})!.statement('Left'))
eq_err(error.InsufficientFunds, savings.withdraw(account.Cents{501}))
eq_err(error.NotPositive, savings.deposit(account.Cents{0}))

-- A thing can cost nothing, but nobody pays with nothing.
test.eq(change.Cents{0}, change.Amount.cost.parse('0')!)
eq_err(error.OutOfRange, change.Amount.given.parse('0'))
eq_err(error.TooPrecise, change.Amount.cost.parse('1.234'))
stacks := change.hand_out(change.Cents{8041})
total := 0
for stacks |s|:
    total += s.count * s.piece.cents.0
test.eq(8041, total)
test.eq(7, stacks.len())

-- The check digit of a wrong number makes it valid.
fn card(text str) -> card_check.CardNumber:
    return switch card_check.CardNumber.parse(text):
        case .card |c| => c
        case .misprint => panic('not a card number')

test.eq(true, card('4111-1111-1111-1111').is_valid())
test.eq(false, card('4111111111111112').is_valid())
test.eq(1, card('4111111111111112').check_digit())
test.eq('Visa', card('4111111111111111').network().?)

-- Half a cent of tax is rounded up.
half := tax.Region{name: 'Half', rate: tax.Rate{50_000}}
test.eq(tax.Cents{1}, half.bill(tax.Cents{1}).tax)
test.eq(tax.Cents{0}, half.bill(tax.Cents{0}).total())
eq_err(error.NotARate, tax.Region.parse('100.001%'))

-- The payments pay back the loan and its interest, to the cent.
loan := mortgage.Mortgage.at_yearly(mortgage.Cents{300_000_00}, 6.5)
payment := loan.payment_for(mortgage.Months{360})
paid := loan.pay_off(payment)!
test.eq(mortgage.Months{360}, paid.months)
test.eq(loan.amount.0 + paid.interest.0, payment.0 * 359 + paid.last.0)
test.eq(paid.interest, loan.repay(payment)!.interest)
eq_err(error.NeverShrinks, loan.pay_off(loan.interest(loan.amount)))

-- The machine pays 40c as four dimes when it has no nickels, and a refused sale changes nothing.
box := vending.CashBox{counts: {0, 1, 4, 0}}
test.eq(4, box.coins_for(vending.Cents{40}).?.len())
test.eq(true, box.coins_for(vending.Cents{5}) == none)

m := vending.Machine{
    items: Map[str, vending.Item]{A1: {name: 'Tea', price: vending.Cents{95}, stock: 1}},
    box: {counts: {0, 0, 0, 0}},
    credit: vending.Cents{0},
}
m.insert(.dollar)
eq_err(error.NoChange, m.sell('A1'))
test.eq(vending.Cents{100}, m.credit)
test.eq(1, m.items['A1'].stock)
m.box.put(.nickel)
test.eq(1, m.sell('A1')!.change.len())
test.eq(vending.Cents{0}, m.credit)
m.insert(.dollar)
eq_err(error.SoldOut, m.sell('A1'))
test.eq(1, m.refund().len())
eq_err(error.BadDelivery, m.restock('A1', -1))
eq_err(error.BadDelivery, m.restock('Z9', 1))
