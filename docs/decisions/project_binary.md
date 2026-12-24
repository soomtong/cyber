# binary 모듈

2026-12-07. API 빈틈 검토 2순위의 `bytes`(바이너리 읽기 · 쓰기)다. 이름은 사용자 결정으로 `binary`다. `bytes`는 지역
변수와 겹친다. core 메서드로 두면 표면이 늘고 커서 타입이 어색하다.

## 비교

| | 읽기 | 쓰기 | 커서 |
| --- | --- | --- | --- |
| Go `encoding/binary` | `binary.BigEndian.Uint32(b)` | `PutUint32` · `AppendUint32` | `binary.Read(r, order, &x)` |
| Python `struct` | `unpack_from('>I', b, off)` | `pack_into` · `pack` | 없음(형식 문자열) |
| Node `Buffer` | `readUInt32LE(off)` | `writeUInt32LE(v, off)` | 없음 |
| Rust | `u32::from_le_bytes` | `to_le_bytes` | `byteorder`의 `ReadBytesExt` |
| Zig | `std.mem.readInt(u32, b, .big)` | `writeInt` | `std.Io.Reader.takeInt` |

## 결정

- 타입을 첫 인자로 받는 한 함수로 둔다(`read(T, ...)`, Zig와 같다). 형식 문자열(Python)은 오타가 실행 때 드러나고,
  타입마다 이름을 둔 함수(Go, Node)는 스무 개가 된다.
- 끝(endian)은 늘 적는다(Go). 한 바이트 타입은 생략할 수 있고, 여러 바이트 타입에 빠지면 컴파일 오류다.
- 자유 함수에서 범위를 벗어나면 panic한다(색인과 같다). `Reader`는 `error.EndOfData`를 돌려준다. 파일 끝은 입력 오류라
  다뤄야 하기 때문이다.
- 정렬 없는 C 구조체 꼴(Python `struct`의 `'<IHH'`)은 두지 않는다. `Reader`로 차례로 읽는다.
