type R:
    with NoCopy
    id int
fn (&&R) @deinit():
    panic('deinit %{self.id}')
fn run():
    r := R{id: 7}
    suspend
f := fiber run()
_ = f.resume()
_ = f.cancel()
