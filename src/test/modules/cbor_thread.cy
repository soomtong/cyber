use cbor
use t 'test'

-- A value that a thread read.
fn read(data []byte) -> cbor.Value:
    return cbor.parse(data) !else cbor.Value.null

v := cbor.map({
    {key: cbor.Value.int(2), value: cbor.tag(1, cbor.Value.int(1700000000))},
    {key: cbor.Value.str('raw'), value: cbor.Value.bytes({1, 2})},
})
t.eq(true, (spawn read(cbor.encode(v)!)).await().eq(v))

--cytest: pass
