# 참조 계수 쌍을 호출 너머로 지울 조건 (2026-12-26)

상태: [결정] 2를 골랐다(2026-12-26). 성능 계획 2단계 3번(`docs/specs/2026-12-25-perf-next-plan.md`)이다. 2의 앞 두
단계(지역 목록의 루프와 borrow 인자 기록, 지역 변수 · 매개변수를 거친 쓰기 검사)를 마쳤고 N-56을 닫았다
(`project_alias_exclusivity.md` '지역 목록의 루프 · 인자 기록' 절). 루프 원소 사본의 `retain` · `drop` 지우기는 다음 일이다.

## 물음

2단계 2번(`src/mir_pair.zig`)은 `str`의 `copy_str` · `dtor_str` 쌍을 지운다. 3번은 같은 일을 `^T` · `^Dyn[T]` · 함수
값의 `retain` · `drop`으로 넓힌다. 문제는 그 쌍이 대부분 호출을 사이에 둔다는 것이다.

`retain`이 많이 실행되는 두 벤치의 쌍은 이 모양이다(`call/closure`, `trait/shapes`의 `run`).

```
_17 = copy _18.*        -- 목록 원소를 포인터 너머에서 읽는다
retain _17
_2 = call union(copy _34)(copy _2)   -- 그 클로저를 부른다(shapes는 trait 호출)
drop _30                -- 사슬 끝의 사본을 소멸시킨다
```

2번의 규칙 C(힙 읽기)는 범위 안에 호출이 있으면 지우지 않는다. 이 `retain`은 하는 일이 있기 때문이다. 불린 코드가 목록을
다른 이름으로 바꾸면 원소가 해제되는데, 그 원소가 지금 실행 중인 클로저나 메서드의 객체일 수 있다.

## 언어가 보장하는 것

매뉴얼 "Changing a borrowed place through another name."의 규칙이다.

- borrow 인자와 `for` 루프의 자리는 runtime이 기록한다. 그동안 겹치는 자리를 다른 이름으로 바꾸거나 배타로 빌리면
  panic한다(Swift의 exclusivity 검사). 기록의 단위는 이름이 아니라 메모리다("which shares its memory").
- 값 캡처 루프(`for G |x|`)도 기록한다. 루프 안의 `G[0] = 'z'`는 panic이다.
- 지역 변수는 borrow 검사기가 같은 일을 한다. 지역 목록을 도는 루프 안의 `xs[0] = 'z'`는 컴파일 오류다.

이 보장만 있으면 루프나 borrow 매개변수가 붙든 목록의 원소는 그동안 해제되지 않는다. 그러면 원소 사본의 `retain`이
필요 없다.

## 구멍: 버퍼를 나눠 쓰는 지역 목록 (N-56)

`[]T` 복사는 Go처럼 버퍼를 나눠 쓴다(`project_slice_append_aliasing.md` 결정 4). 지역 목록은 runtime이 기록하지 않고,
지역 변수나 매개변수를 거친 원소 쓰기도 검사하지 않는다. 그래서 다른 이름으로 쓰면 보장이 깨진다. 등록부 '빌림의 열린
구멍'의 N-56(`go(&xs[0][0], xs)`)이 이 꼴이다.

지금은 값 캡처가 `retain`하므로 이 구멍이 borrow에서만 열린다. 다음은 지금 바르게 동작한다(18, 100을 찍는다).

```cy
global G []Func[fn(int) -> int] = {}

fn run(steps &[]Func[fn(int) -> int]) -> int:
    x := 0
    for steps |step|:
        x = step(x)       -- G[0]의 클로저가 G[0]을 바꾼다
    return x

-- main2에서: G에 클로저 둘을 넣고, ys := G, run(&ys)
```

`steps`는 지역 변수 `ys`를 빌렸으므로 기록되지 않는다. `ys`는 `G`와 버퍼를 나눠 쓰므로 `G[0] = ...`이 그 원소를
해제한다. `step`의 `retain`을 지우면 실행 중인 클로저가 해제된다. 같은 루프를 borrow 캡처(`|&step|`)로 쓰면 이미
'Cannot change `G[0]` while a call or a loop up the stack borrows `steps`, ...'로 panic한다. 값 캡처만 이 경우를
`retain`으로 견딘다.

정리하면 호출 너머의 힙 원소 쌍을 지우는 것은 지금 언어에서 건전하지 않다. N-56을 값 캡처까지 넓히게 된다.

## 잰 것

벤치에서 실행된 `retain`과 그 자리다(Trace 빌드 `-stats`와 위치별 계수, 2026-12-26).

| 벤치 | `retain` | 자리 | 지울 수 있나 |
| --- | --- | --- | --- |
| `call/closure` | 4,000,005 | `run`의 루프 원소(클로저) | 호출 너머. 구멍 때문에 안 됨 |
| `trait/shapes` | 3,002,011 | `run`의 루프 원소(`^Dyn`) | 같음 |
| `json/roundtrip` | 667,135 | `@copy[?^RawBuffer]`(slice 복사), `Slice.clone_copy` | 복사는 필요함. `clone_copy`의 5만 |
| `text/lines` | 200,198 | `Slice.clone_copy` | 지역 변수 `buf`를 옮기면 됨 |
| `fiber/fiber` | 200,000 | `Array.next`, `Array.append` | 돌려주는 값과 넣는 값이라 필요함 |
| `regex/log` | 150,065 | `@copy[?^RawBuffer]`, `Slice.@init` | 필요함 |

`call/closure`에서 `retain` · `release`는 실행 명령의 9.5%, `trait/shapes`에서 7.4%다. 나머지 벤치의 몫은 1% 아래다.

따로 본 것:

- borrow 캡처는 기록 덕에 `retain`이 없지만 더 느리다. `call/closure`를 `|&step|`과 `step.*(x)`로 고치면 4.53에서
  5.96 ms다. `load_64` · `mov`가 늘었다. 원인은 보지 않았다.
- `&^Dyn[Shape]` 캡처로는 메서드를 부를 수 없다('Cannot find the symbol `area` in `&^Dyn[Shape]`.'). 자동 deref의 틈이다.

## 고를 것

1. 건전한 부분만 한다. 지역 변수가 출처인 쌍(2번의 읽기 · 옮기기 규칙)과, 호출이 없는 범위의 힙 읽기를 `^T` · 함수
   값으로 넓힌다. 출처가 지역 변수면 호출이 끼어도 된다. 호출은 주소를 받지 않은 지역 변수를 바꾸지 못한다.
   - 얻는 것: `Slice.clone_copy`의 쌍(`text/lines`의 20만, `json`의 5만). 두 벤치에서 명령의 0.5% 아래다.
   - 일: `retain`이 문장이고 소멸이 `drop` 종료자라 끝을 찾는 자리가 다르다. 값으로 넘기는 호출 인자는 +1이므로 넘김으로
     세어야 한다. 2번보다 경우가 많다.
2. N-56을 루프에서 먼저 닫고, 루프 원소의 쌍을 지운다.
   - 지역 목록을 도는 루프와 지역 목록을 빌린 borrow 인자도 runtime에 기록한다.
   - 지역 변수 · 매개변수를 거친 관리형 원소 쓰기와 크기 변경도 기록과 견준다. 기록이 하나도 없으면 분기 하나로 넘긴다.
   - 그 뒤 루프 몸체 안에서 옮기지도 저장하지도 않는 원소 사본의 `retain` · `drop`을 지운다.
   - 얻는 것: `call/closure` · `trait/shapes`의 명령 7 ~ 10%. 메모리 안전 구멍 하나가 루프에서 닫힌다.
   - 잃는 것: 동작이 바뀐다. 위의 `G` 예제처럼 버퍼를 나눠 쓰는 다른 이름으로 도는 중인 목록을 바꾸는 프로그램은 panic한다.
     지금은 값 캡처라서 동작한다. 원소 쓰기마다 분기가 하나 는다.
3. 3번을 미루고 4번(평가 순서 때문에 만드는 숨은 복사)으로 간다.

권하는 것은 2다. 1의 이득은 재는 오차에 가깝고, 2는 남은 큰 쌍을 지우면서 열린 구멍 하나를 함께 닫는다. 다만 2는 runtime
검사와 동작을 바꾸므로 사용자가 정한다. 2를 고르면 N-56의 다른 꼴(호출 인자 `go(&xs[0][0], xs)`)도 같은 검사로 닫히는지
먼저 본다.

## 결과 (2026-12-26)

- `G` 예제는 이제 'Cannot change `G[0]` while a call or a loop up the stack borrows `steps`, which shares its memory,
  ...'로 panic한다. 값 캡처가 원소를 붙잡지 않아도 건전하다.
- 호출 인자 꼴(`go(&xs[0][0], xs)`)도 같은 기록으로 닫혔다. 인자가 빌린 원소를 호출 동안 표시하고, 쓰기가 그 표시와
  견준다. 등록부 '빌림의 열린 구멍'의 N-56 재현 여섯이 모두 panic한다.
- 원소 쓰기가 많은 벤치(`sort/records`, `heap/heap`)는 느려지지 않았다. 숫자는 `project_alias_exclusivity.md`의 같은 절.
