-- A vending machine: coins go in, a code picks an item, and the change comes back in coins from the cash box. The
-- domain version of `examples/vending_machine.cy`. A command is read into a value first, the machine answers with a
-- value or a refusal, and only the program prints:
--   cyber examples/money/vending_machine.cy 'insert 100 25' 'select B1' 'insert 25' 'select A1' refund
--   cyber examples/money/vending_machine.cy
-- Commands: `list`, `insert <coin>...`, `select <code>`, `refund`, `restock <code> <count>`, `quit`.
use os

-- Domain

type Cents(int):
    with Ops[`+`, `-`, `<`]

-- The coins the machine takes and gives.
type Coin enum:
    case dollar
    case quarter
    case dime
    case nickel

-- The largest first.
const Coins = [_]Coin{.dollar, .quarter, .dime, .nickel}

fn (Coin) cents() -> int:
    return switch self:
        case .dollar => 100
        case .quarter => 25
        case .dime => 10
        case .nickel => 5

fn Coin::of(cents int) -> ?Coin:
    for Coins |coin|:
        if coin.cents() == cents:
            return coin
    return none

-- The coins in the machine, a count for each kind in the order of `Coins`.
type CashBox:
    counts [Coins.len()]int

fn (&&CashBox) put(coin Coin):
    self.counts[Coins.index(coin).?] += 1

fn (&&CashBox) take(coins []Coin):
    for coins |coin|:
        self.counts[Coins.index(coin).?] -= 1

-- The coins that make `amount`, or none when the box cannot make it. The box is not changed.
fn (&CashBox) coins_for(amount Cents) -> ?[]Coin:
    return self.pay(amount.0, 0)

-- The coins that pay `cents`, from `Coins[kind]` down. It tries as many of the largest coin as fit, then one fewer
-- each time. Always taking the largest coin that fits is not enough when a kind runs out: with 25c and 10c coins but
-- no 5c, 40c is 4 x 10c.
fn (&CashBox) pay(cents int, kind int) -> ?[]Coin:
    if cents == 0:
        return []Coin{}
    if kind == Coins.len():
        return none
    value := Coins[kind].cents()
    n := min(cents / value, self.counts[kind])
    while n >= 0:
        if self.pay(cents - n * value, kind + 1) |rest|:
            return []Coin(n, Coins[kind]) + rest
        n -= 1
    return none

type Item:
    name str
    price Cents
    stock int

type Machine:
    items Map[str, Item]
    box CashBox
    -- What the customer has put in. Its coins are in the box, so the box can always give it back.
    credit Cents

type SaleError error:
    case UnknownCode
    case SoldOut
    case NotEnough
    case NoChange

type Sale:
    item str
    change []Coin

fn (&&Machine) insert(coin Coin):
    self.box.put(coin)
    self.credit = self.credit + Cents{coin.cents()}

-- Sells the item of `code` for the credit. A refused sale leaves the machine and the credit as they were.
fn (&&Machine) sell(code str) -> SaleError!Sale:
    item := self.items.get(code) ?else return .UnknownCode
    if item.stock == 0:
        return .SoldOut
    if self.credit < item.price:
        return .NotEnough
    change := self.box.coins_for(self.credit - item.price) ?else return .NoChange
    self.box.take(change)
    self.items[code].stock -= 1
    self.credit = Cents{0}
    return Sale{item: item.name, change: change}

fn (&&Machine) refund() -> []Coin:
    coins := self.box.coins_for(self.credit).?
    self.box.take(coins)
    self.credit = Cents{0}
    return coins

type RestockError error:
    -- A code that the machine does not have, or a count that is not above 0.
    case BadDelivery

-- Adds `count` of the item and returns it.
fn (&&Machine) restock(code str, count int) -> RestockError!Item:
    if count <= 0 or !self.items.contains(code):
        return .BadDelivery
    self.items[code].stock += count
    return self.items[code]

-- Reading

type Command enum:
    case list
    case insert []Inserted
    case select str
    case refund
    case restock Delivery
    case quit

type Delivery(code str, count int)

-- What the customer puts into the slot.
type Inserted enum:
    case coin Coin
    -- Something else: the machine does not take it.
    case slug str

fn Inserted::parse(word str) -> Inserted:
    coin := Coin.of(int.parse(word) !else 0) ?else return Inserted.slug(word)
    return Inserted.coin(coin)

type CommandError error:
    case Unknown
    case SelectUsage
    case RestockUsage

-- The command in the words of a line. There is at least one word.
fn Command::parse(words []str) -> CommandError!Command:
    switch words[0].lower():
        case 'list': return .list
        case 'insert':
            inserted := []Inserted{}
            for words[1..] |word|:
                inserted += Inserted.parse(word)
            return Command.insert(inserted)
        case 'refund': return .refund
        case 'quit': return .quit
        case 'select':
            if words.len() != 2:
                return .SelectUsage
            return Command.select(words[1].upper())
        case 'restock':
            if words.len() != 3:
                return .RestockUsage
            return Command.restock({words[1].upper(), int.parse(words[2]) !else 0})
        else: return .Unknown

-- Words

fn (Cents) text() -> str:
    return '$%{self.0 / 100}.%{(self.0 % 100).fmt(.dec, {pad: '0', width: 2})}'

fn (Coin) text() -> str:
    return if (self == .dollar) Cents{100}.text() else '%{self.cents()}c'

fn coins_text(coins []Coin) -> str:
    if coins.len() == 0:
        return 'nothing'
    parts := []str{}
    for coins |coin|:
        parts += coin.text()
    return parts.join(' ')

fn coin_values() -> str:
    values := []int{}
    for Coins |coin|:
        values += coin.cents()
    return values.join(', ')

fn (&Machine) shelf() -> str:
    codes := self.items.keys()
    codes.sort()
    lines := []str{}
    for codes |code|:
        item := self.items[code]
        stock := if (item.stock > 0) '%{item.stock} left' else 'sold out'
        lines += '  %{code}  %{item.name.pad_right(14)} %{item.price.text().pad_left(6)}  %{stock}'
    lines += '  credit %{self.credit.text()}'
    return lines.join('\n')

fn (&Machine) explain(err SaleError, code str) -> str:
    item := self.items.get(code) ?else return 'There is no item `%{code}`.'
    return switch err:
        case .UnknownCode => 'There is no item `%{code}`.'
        case .SoldOut => '%{item.name} is sold out.'
        case .NotEnough => '%{item.name} costs %{item.price.text()}, the credit is %{self.credit.text()}.'
        case .NoChange => 'Exact change only: the box can not give %{(self.credit - item.price).text()} back.'

fn usage(err CommandError) -> str:
    return switch err:
        case .Unknown => 'Commands: list, insert <coin>..., select <code>, refund, restock <code> <count>, quit'
        case .SelectUsage => 'select <code>'
        case .RestockUsage => 'restock <code> <count>'

-- Program

-- Runs one command, prints what comes of it and returns whether to go on.
fn serve(m &&Machine, line str) -> bool:
    words := line.split()
    if words.len() == 0:
        return true
    command := Command.parse(words) !else |err|:
        print(usage(err))
        return true
    switch command:
        case .list:
            print(m.shelf())
        case .insert |inserted|:
            for inserted |thing|:
                switch thing:
                    case .coin |coin|: m.insert(coin)
                    case .slug |word|: print('`%{word}` is not a coin: the machine takes %{coin_values()}.')
            print('credit %{m.credit.text()}')
        case .select |code|:
            sale := m.sell(code) !else |err|:
                print(m.explain(err, code))
                return true
            print('%{sale.item}, change %{coins_text(sale.change)}')
        case .refund:
            print('refund %{coins_text(m.refund())}')
        case .restock |delivery|:
            item := m.restock(delivery.code, delivery.count) !else:
                print('restock <code> <count>: a code of the list and a count above 0')
                return true
            print('%{item.name}, %{item.stock} left')
        case .quit:
            return false
    return true

fn stocked() -> Machine:
    return Machine{
        items: Map[str, Item]{
            A1: {name: 'Water', price: Cents{100}, stock: 5},
            A2: {name: 'Cola', price: Cents{125}, stock: 3},
            B1: {name: 'Chips', price: Cents{85}, stock: 1},
            B2: {name: 'Chocolate', price: Cents{140}, stock: 0},
        },
        box: {counts: {4, 4, 4, 0}},
        credit: Cents{0},
    }

fn main() -> !void:
    m := stocked()
    args := os.args()[1..]
    for args |command|:
        print('> %{command}')
        if !serve(&&m, command):
            break
    if args.len() > 0:
        return
    terminal := os.stdin().is_terminal()
    if terminal:
        print(m.shelf())
    while os.input(if (terminal) '> ' else '')! |line|:
        if !serve(&&m, line):
            break
