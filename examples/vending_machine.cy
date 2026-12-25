-- A vending machine: coins go in, a code picks an item, and the change comes back in coins from the cash box. The
-- box holds a few coins of each kind, so the machine refuses a sale that it cannot give change for. Money is in
-- cents. The commands come from the command line, one per argument, or a line at a time from a terminal or a pipe:
--   cyber examples/vending_machine.cy 'insert 100 25' 'select B1' 'insert 25' 'select A1' refund
--   cyber examples/vending_machine.cy
-- Commands: `list`, `insert <coin>...`, `select <code>`, `refund`, `restock <code> <count>`, `quit`.
use os

-- The coins the machine takes and gives, the largest first.
const Coins = [_]int{100, 25, 10, 5}

type CoinError error:
    case BadCoin

type SaleError error:
    case UnknownCode
    case SoldOut
    case NotEnough
    case NoChange

type Item:
    name  str
    price int
    stock int

type Machine:
    items  Map[str, Item]
    -- The count of each coin of `Coins` in the cash box.
    box    [Coins.len()]int
    credit int

fn money(cents int) -> str:
    return '$%{cents / 100}.%{(cents % 100).fmt(.dec, {pad: '0', width: 2})}'

fn coins_text(coins []int) -> str:
    if coins.len() == 0:
        return 'nothing'
    parts := []str{}
    for coins |c|:
        parts += if (c >= 100) money(c) else '%{c}c'
    return parts.join(' ')

fn (&&Machine) insert(coin int) -> CoinError!void:
    i := Coins.index(coin) ?else return .BadCoin
    self.box[i] += 1
    self.credit += coin

-- The coins for `amount` from the box, or none when the box cannot make it. The box is not changed.
fn (&Machine) change_for(amount int) -> ?[]int:
    return self.pay(amount, 0)

-- The coins that pay `amount`, from `Coins[i]` down, or none when the box cannot make it. It tries as many of the
-- largest coin as fit, then one fewer each time. Always taking the largest coin that fits is not enough when a kind
-- runs out: with 25c and 10c coins but no 5c, 40c is 4 x 10c.
fn (&Machine) pay(amount int, i int) -> ?[]int:
    if amount == 0:
        return []int{}
    if i == Coins.len():
        return none
    n := min(amount / Coins[i], self.box[i])
    while n >= 0:
        if self.pay(amount - n * Coins[i], i + 1) |rest|:
            res := []int(n, Coins[i])
            res += rest
            return res
        n -= 1
    return none

fn (&&Machine) take(coins []int):
    for coins |c|:
        self.box[Coins.index(c).?] -= 1

-- Sells the item of `code` for the credit and returns the change. The credit stays when the sale fails.
fn (&&Machine) select(code str) -> SaleError![]int:
    item := self.items.get(code) ?else return .UnknownCode
    if item.stock == 0:
        return .SoldOut
    if self.credit < item.price:
        return .NotEnough
    change := self.change_for(self.credit - item.price) ?else return .NoChange
    self.take(change)
    self.items[code].stock -= 1
    self.credit = 0
    return change

-- The coins of the credit are still in the box, so the box can always give it back.
fn (&&Machine) refund() -> []int:
    coins := self.change_for(self.credit).?
    self.take(coins)
    self.credit = 0
    return coins

fn (&Machine) list():
    codes := self.items.keys()
    codes.sort()
    for codes |code|:
        item := self.items[code]
        stock := if (item.stock > 0) '%{item.stock} left' else 'sold out'
        print('  %{code}  %{item.name.pad_right(14)} %{money(item.price).pad_left(6)}  %{stock}')
    print('  credit %{money(self.credit)}')

fn (&Machine) why(err SaleError, code str) -> str:
    item := self.items.get(code) ?else return 'There is no item `%{code}`.'
    return switch err:
        case .UnknownCode => 'There is no item `%{code}`.'
        case .SoldOut => '%{item.name} is sold out.'
        case .NotEnough => '%{item.name} costs %{money(item.price)}, the credit is %{money(self.credit)}.'
        case .NoChange => 'Exact change only: the box can not give %{money(self.credit - item.price)} back.'

type Command enum:
    case list
    case insert
    case select
    case refund
    case restock
    case quit

-- Runs one command and returns whether to go on.
fn (&&Machine) run(line str) -> bool:
    words := line.split()
    if words.len() == 0:
        return true
    cmd := Command.from_name(words[0].lower()) ?else:
        print('Commands: list, insert <coin>..., select <code>, refund, restock <code> <count>, quit')
        return true
    switch cmd:
        case .list:
            self.list()
        case .insert:
            for words[1..] |w|:
                self.insert(int.parse(w) !else 0) !else:
                    print('`%{w}` is not a coin: the machine takes %{Coins.join(', ')}.')
                    continue
            print('credit %{money(self.credit)}')
        case .select:
            if words.len() != 2:
                print('select <code>')
                return true
            code := words[1].upper()
            change := self.select(code) !else |err|:
                print(self.why(err, code))
                return true
            print('%{self.items[code].name}, change %{coins_text(change)}')
        case .refund:
            print('refund %{coins_text(self.refund())}')
        case .restock:
            if words.len() != 3:
                print('restock <code> <count>')
                return true
            code := words[1].upper()
            n := int.parse(words[2]) !else 0
            if n <= 0 or !self.items.contains(code):
                print('restock <code> <count>: a code of the list and a count above 0')
                return true
            self.items[code].stock += n
            print('%{self.items[code].name}, %{self.items[code].stock} left')
        case .quit:
            return false
    return true

fn main() -> !void:
    m := Machine{
        items: Map[str, Item]{
            A1: {name: 'Water', price: 100, stock: 5},
            A2: {name: 'Cola', price: 125, stock: 3},
            B1: {name: 'Chips', price: 85, stock: 1},
            B2: {name: 'Chocolate', price: 140, stock: 0},
        },
        box: {4, 4, 4, 0},
        credit: 0,
    }
    args := os.args()[1..]
    for args |cmd|:
        print('> %{cmd}')
        if !m.run(cmd):
            break
    if args.len() > 0:
        return
    terminal := os.stdin().is_terminal()
    if terminal:
        m.list()
    while os.input(if (terminal) '> ' else '')! |line|:
        if !m.run(line):
            break
