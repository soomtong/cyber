# 코루틴: 옛 fiber API의 제거 경위와 현재 상태

2026-10-31에 `src/test/bench/fiber/fiber.cy`를 포팅하면서 조사한 내용이다. 이 fork가 바꾼 것은 없고 upstream의 결정을
기록한다.

## 사실

아래 기록의 `#[generator]`는 적을 당시의 문법이다. 2026-11-11부터 선언은 `generator fn f(...)`이고 `#[generator]` 속성은
없어졌다(아래 "선언 모양 변경과 구현" 절).

- upstream 커밋 `b751ca6c`(2025-11-21, "[all] some updates")에서 tokenizer의 `coinit` · `coresume` · `coyield` 키워드가
  삭제되고 `yield`가 추가됐다. 옛 테스트 `test/concurrency/fibers.cy`와 `test/functions/call_fiber_param.cy`도 같이
  지워졌다. 정적 타입 전환을 포함한 대규모 재설계 커밋이라 fiber만의 이유는 적혀 있지 않다.
- 옛 fiber는 동적 타입에 묶여 있었다. fiber 함수는 `dyn`을 반환했고, 인자는 `List[dyn]`이었고, `coresume`은 아무 값이나
  돌려줬다.
- 지금 동작하는 코루틴은 `#[generator]` 함수뿐이다. 호출하면 `Generator[Fn]`이 돌아온다. `next()`는
  `?(type.fn_ret(Fn))`을, `status()`는 `paused` · `running` · `done`을 준다. 스택리스라 프레임 하나만
  저장한다(`src/builtins/core.cy`의 `type Generator`). 테스트는 `src/test/concurrency/generator.cy`다.
- 스택형 `Fiber` 타입은 `docs/docs.md`의 "Fibers." 절에 설계만 있다(`Fiber(fn, args)` · `f.resume()` · `Fiber.yield()`).
  본문에 TODO 표시가 있고 소스 어디에도 `type Fiber` 선언이 없다. 옛 VM용 `src/fiber.zig`는 지웠다. (2026-11-11에
  `Fiber`를 구현했다. 아래 "Fiber 구현" 절)
- 2026-11-02에 `examples/fiber.cy`를 generator로 다시 썼다. 옛 fiber API는 deprecated로 본다. 예제는 `#[generator]`
  함수와 `gen.next()` · `gen.status()`로 같은 흐름(`start` 출력 후 0..99를 한 번에 하나씩)을 보여 준다.
- generator 10만 개를 만들어 두 번씩 resume하는 벤치는 ReleaseSafe CLI에서 28 ms다(`fiber.cy`, 결과 200000).

## 제거 이유에 대한 해석

- 정적 타입 전환과 맞지 않았다. 반환 타입이 정해지지 않는 `coinit` · `coresume`을 두기 어려웠고, 새 설계는 generator의
  결과 타입을 함수 시그니처에서 유도한다.
- 역할을 둘로 나눴다. "값을 조금씩 내놓는 코루틴"은 스택리스 generator로 보냈다. "독립 실행 컨텍스트"는 자체 힙과 성장형
  스택이 있는 Thread와, Future · await로 보냈다. Generator 주석도 "격리된 실행 컨텍스트가 필요하면 threads를 쓰라"고
  적는다.
- 비용을 정리했다. 옛 fiber는 각자 스택을 가진 stackful 코루틴이었다. 가벼운 쪽은 stackless로, 무거운 쪽은 Thread로
  정리했다.
- 키워드 세 개 대신 `yield` 하나만 남긴 것은 같은 커밋이 문법을 줄인 흐름과 맞는다.
- 따라서 현재는 "제거"라기보다 "교체 도중"이다. upstream은 2025-11 이후 사실상 멈춰 있어 교체가 끝나지 않았다.

## `#[generator]` 표기에 대한 평가

- `#[...]` 속성은 언어 안에 이미 자리 잡았고, Rust와 같은 모양이다. `src/parser.zig`의 `attributes` 고정 목록으로
  검사한다. 지금은 `bind` · `extern` · `reserve` · `call` · `cond` · `unsafe` · `consteval` · `inline` 여덟 개다(`jit`는
  2026-11-06, `generator`는 2026-11-11 삭제).
- 다만 다른 속성은 선언의 메타데이터인데, `#[generator]`는 호출 결과 타입을 `int`에서 `Generator[fn() -> int]`로 바꾼다.
  시그니처의 `-> int`만 보면 반환 타입을 오해할 수 있다. JS는 `function*`로 선언에 표시하고 Python은 `yield`로 추론한다.
  의미로 보면 `gen fn` 같은 선언 키워드나 `yield` 기반 추론이 더 가깝다.

## 결정

- 당장은 upstream 문법을 그대로 따른다. 벤치 · 예제 · 임베딩 코드는 `#[generator]`를 쓴다.
- upstream이 비활성이므로 비어 있는 부분(스택형 `Fiber`, generator reset, 속성 문법 정리)은 필요해지면 이 fork가 직접
  설계하고 구현한다. 에이전트 루프(`docs/decisions/project_embedding_agent_loop.md`)에서 실행을 중단하고 재개할 일이
  생기면 스택형 Fiber 또는 VM 체크 포인트가 첫 후보다. 그때 이 문서의 해석을 출발점으로 삼고, 결정은 여기에 덧붙인다.

## 제너레이터 프레임 보존 수정 (2026-11-04)

`docs/study/07-coroutines-concurrency.md` 2.4의 "본문 지역 변수가 `yield`를 넘어 보존되지 않는다"를 고쳤다. 같은
경로에서 드러난 결함도 함께 고쳤다(2~8번).

1. 프레임을 저장하는 범위가 모자랐다. `ret_gen`은 내보낼 때의 `reg_end`(매개변수 끝)까지만 힙에 복제했다. 본문 지역
   변수, 루프 상태, 임시값은 소비자 스택에만 살아 있었다. 그래서 `next()` 사이에 호출이 있거나 다른 호출 지점에서
   `next()`하면 값이 바뀌었다(관리 타입이면 segfault). 이제 `genFuncBlock`이 `chk_stk`처럼 본문 생성 뒤 최대 레지스터
   수로 `ret_gen`의 끝을 되채운다(`Proc.ret_gen_pc`).
2. 복원만 있고 저장이 없었다. `GEN_NEXT` · `GEN_END`는 힙 → 스택 복사만 했다. 이제 `RET_Y`가 멈출 때마다 프레임을 힙으로
   되돌려 쓴다. 비용은 `yield`마다 프레임 크기만큼의 복사다.
3. 재개할 때 스택을 검사하지 않았다. 재개는 generator의 `CHK_STK`를 건너뛰므로 프레임을 소비자 스택 끝 너머에 쓸 수
   있었다. 이제 `GEN_NEXT` · `GEN_END`가 자리를 확인하고 `RES_STACK_OVERFLOW`를 돌려준다. `growStackPrecise`는 `chk_stk`
   외에 이 두 명령에서 멈춘 경우도 받는다(`fp`를 되돌리지 않음). 소비자 프레임의 스택 포인터를 고치도록 두 명령 지점에도
   포인터 레이아웃을 남긴다.
4. 실행 중인 generator 프레임을 지나는 스택 성장이 틀렸다. 복사 경로가 프레임 `base[2]`를 ret fp로 읽었는데, generator
   프레임에서는 그 자리가 `Generator*`다. 그래서 generator 본문에서 깊은 호출을 하면 `integer overflow`로
   죽었다(master에서 재현). 이제 `Generator.prev_fp`를 따라가고, 그것을 새 스택으로 고친다.
5. `yield`와 generator의 `return`이 값을 복사하지 않았다. 살아 있는 관리 지역 변수를 비트 복사로 넘겨서(`yield s`),
   소비자가 해제한 버퍼를 generator가 다시 읽고 다시 해제했다. 이제 일반 `return`처럼 `semaOwn`을 거친다.
6. `?T`가 넓은 generator 호출은 컴파일에 실패했다. `beginCall`의 `reg_end - ret_reg_size`가 언더플로해서, safe
   빌드에서는 `-> str` generator를 지역 변수에 받는 코드가 컴파일 중 panic했다. ReleaseFast에서는 값이 감싸져 우연히
   동작했다.
7. `mainBlock`이 `popProc` 뒤에 `getMaxUsedRegisters()`를 읽었다. Debug · ReleaseSafe에서는 지워진 슬롯(0xAA)을 읽어
   main 스택이 항상 43690 슬롯으로 시작했다. 그 때문에 safe 빌드에서는 얕은 스택 성장 경로가 테스트되지 않았다. 순서를
   바꿨다.
8. 프레임 버퍼가 샜다. 프레임 버퍼를 `heap.alloc.dupe`로 따로 잡았고 `Generator.deinit`만 이것을 풀었다. panic과
   `single_run`의 힙 스윕은 소멸자를 건너뛰므로 매개변수 있는 generator의 버퍼가 샜다(1번 뒤로는 모든 generator). lib
   "single_run frees big heap objects at deinit."이 누수 10건으로 잡았다. 이제 `heap.new_byte_buffer`로 잡아
   `freeAllBuffers`가 스윕 때 함께 푼다. 레지스트리가 주소를 키로 쓰므로 빈 프레임도 한 슬롯을 잡는다.

테스트:
- `src/test/concurrency/generator.cy`: 지역 변수, 루프 상태, 호출 지점, 관리 지역 변수의 복사, 버림, 깊은 재개, 중첩
  generator 성장. 넓은 프레임을 깊이마다 재개해 `next()`가 스택 끝에 닿게 하는 경우도 있다.
- lib "Generator frames keep locals across yields and free them."(누수 검사 allocator).
- 수정 전 master에서 behavior 테스트는 `Expected 12, found 11`로 실패한다. 4번 수정을 빼면 중첩 generator와 깊이 sweep이
  실패한다.

남은 것:
- 프레임은 `next()`마다 다른 위치로 옮겨 다닌다. 그래서 generator 자기 프레임 안을 가리키는 borrow(`&local`)는 `yield`
  너머로 들고 갈 수 없다. sema가 컴파일 오류로 막는다(`src/sema_stmt.zig` `checkNoBorrowAcrossYield`, 학습 문서 실습 8).
  자세한 것은 `project_generator_borrow_params.md`에 있다.
- `unwindStack`의 `.gen` 분기는 ret 슬롯 1개를 가정한다(학습 문서 2.5 (1)). 이번 수정 범위 밖이다.

## 제너레이터 프레임을 지나는 언와인드 · 스택 트레이스 수정 (2026-11-04)

`docs/study/07-coroutines-concurrency.md` 2.5의 세 결함을 고쳤다. 다른 프레임은 `base[2]`에 호출자 fp를 둔다. 실행 중인
generator 프레임(`GEN_NEXT` · `GEN_END`)은 그 자리에 `Generator*`를 두고, 호출자 fp는 `Generator.prev_fp`에 있다. 이
프레임을 이해하는 코드가 흩어져 있었다.

1. `unwindStack`의 `.gen` 분기가 `fp+1..fp+3`을 하드코딩해 ret 슬롯 1개를 가정했다. 그래서 `?int`(2슬롯) · `?str`
   generator 안의 panic이 `incorrect alignment`로 호스트를 abort시켰다(master에서 재현). fuel · interrupt 중단도 같은
   경로라 같이 죽었다.
2. `gen_next` · `gen_end`에 debug sym이 없어 릴리스 빌드가 `unexpected 4`만 냈다. 이것은 프레임 보존 수정(위)에서
   `pushFCode`로 바꾸면서 이미 고쳐져 있었다.
3. `recordCurFrames`(`meta.stack_trace()`)에는 `.gen` 분기가 없었다. `Generator*`를 fp로 읽고 `integer overflow`로
   abort했다.

결정: 이전 fp를 읽는 곳을 `FrameInfo.prev_context()` 하나로 모았다. `prev_fp_slot()`이 프레임 종류에 따라 `base[2]` 또는
`Generator.prev_fp`를 돌려준다. `unwindStack`과 `recordCurFrames`는 generator 프레임을 VM 프레임처럼 기록한다.
`growStackPrecise`는 같은 슬롯을 새 스택으로 고친다. generator는 힙에 있으므로 제자리에서 고친다.

같이 고친 것: `meta.stack_trace()`(F-31)가 자기 프레임을 지운다며 `pop()`을 두 번 불러 가장 바깥 프레임 둘(main과 그
호출)을 지웠다. 바이트코드 인라인으로 프레임이 합쳐지면 빈 문자열이 됐다. 이제 기록 전에 버퍼를 비우고 가장 안쪽 호스트
프레임(`stack_trace` 자신)만 뺀다. 프레임 이름과 `toOwnedSlice` 결과가 매번 새던 것도 `StackTrace.deinit`과
`buf.written()`으로 고쳤다.

테스트(lib, 누수 검사 allocator):
- "Panics inside generators unwind through the generator frame.": `?int` 본문의 panic, `?str` generator가 부른 함수의
  panic, 본문 안 fuel 중단, 이후 VM 재사용.
- "stack_trace() lists the frames from the caller to main.": 인라인된 호출, generator 안.

기대 트레이스에 `core.cy` 줄 번호가 들어가지 않도록 behavior 테스트 대신 프레임 이름의 순서를 본다. `thread.zig` 수정을
빼면 두 테스트가 abort하고, `meta.zig` 수정을 빼면 두 번째가 실패한다.

남은 것: F-31의 다른 절반은 손대지 않았다. `dump_frame`이 `chk_stk`의 `stack_size`를 `+3`에서 읽는 문제다. 2026-11-06에
`+2`로 고쳤다(`debug.zig` `get_pc_func_metadata`).

## 일반 함수 안의 `yield` (2026-11-04)

`#[generator]`가 아닌 함수나 main 블록에 `yield`를 쓰면 sema가 반환 타입을 `^Generator[...]`로 그냥 캐스트해 컴파일을
통과시켰고, 실행하면 segfault했다. REPL에서 `#[generator]` 줄이 따로 제출돼 속성 없는 `fn gen(): yield 1`이 만들어지면서
발견했다. 이제 sema가 "`yield` is only allowed in a `#[generator]` function."으로 거절한다. 테스트는
`src/test/concurrency/yield_outside_generator_error.cy`다.

REPL에서는 속성 줄이 `:`로 끝나지 않아 블록으로 묶이지 않는다. 그래서 generator 선언은 파일로 넣어야 한다(남은 과제).

## 제너레이터의 `for` 순회 (2026-11-04)

`for g() |v|:`는 `^Generator[...]`에 `iterator`가 없어 컴파일 오류였다(REPL 속성 줄 작업 중 발견). `for`의 순회 규약은
`iterator()`가 상태 값을 돌려주고 `next(idx &state) -> ?T`가 다음 값을 주는 것이다. 그래서 `Generator`에
`iterator() -> int`와 `next(idx &int)` overload를 더했다. 위치는 generator 자신이 들고 있으므로 `iterator()`는 항상 0을
준다. 소진된 뒤 `status()`는 `done`이다. 이미 `next()`로 일부 진행한 generator는 멈춘 곳부터 이어서 돈다.

같이 드러난 sema 버그가 있다. `for_iter_stmt`가 ref pointer(`^T`) iterable을 숨은 지역 변수 `_iterable`에 넣을 때
`semaOwn`을 거치지 않았다. 그래서 기존 지역 변수를 돌리면(`for gen |v|`) 루프 끝에서 숨은 지역 변수와 원래 지역 변수가
둘 다 해제해 이중 해제가 났다. 소진 뒤 `status()`는 해제된 메모리를 읽어 `paused`를 주었고, 다음 `next()`는
segfault였다. 지금까지 `^T` 중 `iterator`를 가진 타입이 없어 드러나지 않았다. ref pointer면 `semaOwn`(retain)하도록
고쳤다(`sema_stmt.zig` `.for_iter_stmt`). 임시값(`for g() |v|`)은 이미 owned라 복사가 없다.

`^ArrayStore`도 같은 이유로 `for`가 되지 않았다. `iterator()` · `next(idx &int)`를 더해 돌게 했다(테스트
`core/ArrayStore.cy`). 이 절의 테스트는 `concurrency/generator.cy` 끝의 `for` 절 5개다.

## 설계 결정 (2026-11-07)

`docs/specs/2026-11-03-generator-and-fiber-coexistence.md`를 검토해 다음을 결정했다. 스펙 문서 5절의 코드가 결정된
문법이다. 2번의 generator 선언은 2026-11-11에 모양을 `generator fn f(...)`로 바꿔 구현했다(아래 "선언 모양 변경과 구현"
절). `fiber` · `suspend`와 3번의 enum 개명도 같은 날 구현했다("Fiber 구현" 절).

1. 공존 방식은 역할 분리 병존이다. generator는 값을 내고, fiber는 기다린다. 둘 다 언어 내장 타입(`Generator`,
   `Fiber`)이다.
2. 새 키워드는 `generator` · `fiber` · `suspend` 세 개다. upstream이 0.3의 `coinit` · `coresume` · `coyield`를 지운
   자리에 역할이 분명한 셋이 들어간다. 저장소에서 셋을 식별자로 쓰는 곳은 모두 0건이다.
   - `generator f(...) -> T:`가 `#[generator]` 속성을 대체한다. 속성은 키워드 도입과 함께 제거한다(테스트 · 예제 · 문서
     24곳). `iter` · `gen`은 변수명으로 이미 쓰여(13건) 기각했다. (2026-11-11: 모양을 `generator fn f(...) -> T:`로
     바꿨다.)
   - `fiber f(args)`가 `Fiber(f, {args})` 생성자를 대체한다. Go의 `go f(x)`와 같은 "키워드 + 호출식"이다. 인자는 지금
     평가하고 호출은 첫 `resume()`에서 한다. 블록이 필요하면 `fiber:` 뒤에 본문을 둔다(트레일링 블록 람다와 같은 파싱과
     캡처 규칙).
   - `suspend`가 `Fiber.yield()`를 대체한다. 값을 싣지 않는 문장이다. 원칙은 이렇다. 수신자가 있는 조작은
     메서드(`f.resume()`, `g.next()`)이고, 현재 실행 맥락을 멈추는 조작은 키워드(`return` · `yield` · `suspend`)다.
     `pause`는 식별자와 충돌할 수 있어서, 값 없는 `yield`는 generator 본문 안에서 혼동을 주어서 기각했다.
3. 상태 enum의 `.paused`를 `.suspended`로 바꾼다. `GeneratorStatus`와 새 `FiberStatus` 모두 `.suspended` · `.running` ·
   `.done`이다. `suspend` → `.suspended` → `resume()`이 한 어휘가 된다(Lua의 `suspended` · `running` · `dead`와 같은
   꼴).
4. `f.resume()`은 `FiberStatus`(`.suspended` 또는 `.done`)를 돌려준다. 끝난 fiber의 `resume()`은 panic 없이 `.done`이다.
   fiber 진입 함수는 `void`만 반환한다. 결과는 `^T` · Future · 채널로 전달한다.
5. 위임 문법(`yield*`)은 두지 않는다. `for inner() |v|: yield v` 두 줄을 이디엄으로 삼는다. 필요해지면 `yield from`을
   검토한다.
6. Future를 공통 대기 인터페이스로 삼는다. `await()`의 정의는 "완료될 때까지 현재 실행 맥락을 멈춘다" 하나이고, 멈추는
   방법(fiber 양보 · 루트 spin · 호스트 `CL_AWAIT`)만 런타임이 고른다. 완료된 Future의 빠른 경로는 지금 비용과 같아야
   한다. fiber를 멈출 때 힙 할당이 없어야 한다.
7. `spawn(fn, {args})`는 이번에 바꾸지 않는다. fiber를 구현하면서 호출식을 함수와 인자로 분해하는 코드가 생기면,
   `spawn f(args)`로 맞추는 일을 후속 작업으로 둔다.

순서는 스펙 6절의 로드맵을 따른다. 단계 1.5(키워드 치환과 enum 개명)는 런타임 변경이 없어 먼저 할 수 있다.

## 선언 모양 변경과 구현 (2026-11-11)

2026-11-07 결정의 `generator f(...) -> T:`를 `generator fn f(...) -> T:`로 바꾸고 구현했다. 키워드 선택(`generator` ·
`fiber` · `suspend`)은 그대로다.

`fn`을 남긴 이유.

1. `fn`이 없으면 fiber와 모양이 겹친다. `fiber f(args)`는 선언이 아니라 호출식인데, `generator count(n int) -> int:`와
   `fiber count(3)`이 둘 다 "키워드 + 이름 + 괄호"가 된다. `fn`이 있으면 선언, 없으면 표현식으로 갈린다.
2. 메서드 선언이 호출처럼 보인다. 수신자가 이름 앞에 오므로 `fn`이 없으면 `generator (^Bag) items() -> int:`가
   `generator`라는 함수의 호출처럼 보인다.
3. 예약어가 필요 없다. `generator`는 바로 뒤에 `fn`이 올 때만 수식어다. `generator := 3`, `fn generator()`는 그대로
   된다.
4. 함수 선언에는 항상 `fn`이 있다는 규칙이 남는다. `-fn`(숨김), `#[...]` 속성, `with` 선언, `cyber fmt`, 검색이 기존
   경로를 탄다.
5. generator의 타입이 `Generator[fn() -> int]`로 함수 타입 위에 있어서, "수식어가 붙은 함수"라는 모델이 구현과 맞는다.

Nim처럼 `iterator`를 `proc`과 다른 선언 종류로 두는 길(`generator f()`)은 짧지만 위 1 · 2 때문에 택하지 않았다.

구현.

- 파서(`src/parser.zig`): `isGeneratorFn(n)`이 "ident `generator` 다음에 `fn`"을 본다. 문장 머리, `-` 뒤, `#[...]` 뒤,
  `with [...]` 뒤 네 곳에서 확인하고 `parseFuncDecl`에 `generator = true`를 넘긴다. 토크나이저에는 키워드를 더하지
  않았다.
- AST: `FuncDecl.generator: bool`을 두었다(`src/ast.zig`, `cy` 모듈의 `FuncDecl`도 같은 자리).
  `AttributeType.generator`와 `cy` 모듈의 `AttributeKind.generator`는 지웠다. sema는 속성 대신 `decl.generator`를 본다.
- `#[generator]`를 쓰면 'ParseError: The `#[generator]` attribute was replaced by `generator fn`.'이 난다.
- 오류 문구: '`yield` is only allowed in a `generator fn`.', 'A `generator fn` can not take the borrow type ...'
- tree-sitter: `generator_fn`은 `generator`와 `fn`을 묶은 한 토큰이다. 낱말 `generator`를 키워드로 두면 식별자로 쓸 수
  없게 되기 때문이다. vim 구문 파일에는 `generator`를 키워드로 더했다(식별자로 써도 강조된다).
- 치환: 테스트 · 예제 · lib 테스트 · 퍼즈 프로브의 `#[generator]` 선언을 전부 바꿨다. REPL의 속성 줄 묶기
  테스트(`src/test/modules/cy.cy`)와 문서 예는 `#[inline]`으로 바꿨다.

확인하면서 본 것(이 변경과 무관하고, 변경 전 빌드에서도 같다).

- 메서드 generator가 실행 중 죽는다. `generator fn (^Bag) items() -> int:`에서 `yield self.a`를 하고
  `for b.items() |v|:`로 돌리면 `Segmentation fault at address 0xaaaaaaaaaaaaaaaa`(ReleaseSafe)다. 2026-11-11에
  수정했다. `semaMethodBody2`가 `ret_gen`을 내지 않아 본문이 일반 호출 프레임에서 바로 돌았고, 첫 `RET_Y`가 호출자 fp
  자리를 `Generator*`로 읽은 것이 원인이었다. 프롤로그를 `semaGeneratorPrologue`로 뽑아 함수와 메서드가 같이 쓴다.
- 템플릿 generator `generator fn rep[T Any](x T, n int) -> T:`를 호출하면
  `Unsupported call from symbol: func_template`이 난다. 이 오류는 generator와 무관하다. `[T]` 템플릿은 일반 함수도
  인자로 추론하지 않는다(`rep[int](1, 3)`으로 확장하거나 `%T`를 쓴다).
  - 사용자 결정(2026-11-11): `[T]`는 명시적 확장 전용이고 추론은 `%T`라는 구분을 유지한다. `[T]`에 추론을 넣지 않는다.
  - 실제 결함은 그 다음에 있었다. 인스턴스가 `resolveUserFuncVariant`로 해석돼 generator 설정을 건너뛰었고,
    `rep[int](1, 3)` · `%T` 형태가 'Can not find the symbol `iterator` for `int`.'였다. 같은 날 시그니처 변환을
    `resolveGeneratorSig`로 뽑아 인스턴스에도 적용했다. 테스트는 `concurrency/generator_method.cy`다.
  - 2026-11-29에는 `f[T]` 템플릿을 인자로 부르는 오류 문구를 '`f` is a function template, so a call does not infer its
    template parameters. Give them, `f[int](...)`, or declare them in the parameter types with `%`, `fn f(x %T)`.'로
    바꿨다.
- 함수 본문 안의 `generator fn`은 일반 `fn`과 같이 '`fn` declarations are not allowed here.' 오류다.

남은 것은 `.paused` → `.suspended` 개명(단계 1.5의 나머지)과 `fiber` · `suspend`(단계 2)다. 둘 다 같은 날 아래 절에서
했다.

## Fiber 구현 (2026-11-11)

단계 1.5의 나머지(`GeneratorStatus.paused` → `.suspended`)와 단계 2(`fiber f(args)` · `fiber:` · `suspend` · `Fiber`)를
구현했다. 단계 1(루트 맥락의 `CL_AWAIT` 탈출과 호스트 Future C API)은 건너뛰었다. fiber의 스택 교체는 그 코드에 기대지
않는다.

모델.

- fiber마다 자기 스택을 둔다(`vmc.Fiber`, `thread.newFiber`). `resume`은 `Thread`의 `stack_ptr` · `stack_len` ·
  `stack_end`와 `pc` · `fp`를 fiber의 것으로 바꾼다. `suspend`와 진입 함수의 반환은 resume한 쪽으로 되돌린다. 복사가
  없고 힙 할당도 없다.
- 전환은 호스트 함수가 아니라 VM 명령이다(`FIBER_RESUME dst, fiber` · `SUSPEND` · `FIBER_END`). C 스택이 끼지 않아 호출
  깊이 어디서든 멈출 수 있다.
- 진입 프레임은 fiber 스택의 오프셋 0에 둔다. `getFrame`이 오프셋 0을 `.init`(main 프레임)으로 본다. 그래서 스택
  성장(`growStackPrecise`의 포인터 패치), `recordCurFrames`, `unwindStack`이 고치지 않고도 fiber 스택 안에서 멈춘다.
- 진입 프레임의 반환 주소는 정적 명령 하나(`fiber_end_code`, `FIBER_END`)다. 진입 함수가 `RET_0`로 돌아오면 그 명령이
  fiber를 `done`으로 두고 resume한 쪽으로 넘어간다.
- resume한 쪽 프레임에는 포인터 레이아웃이 필요 없다. fiber가 도는 동안 그 스택은 자라지 않는다.
- `fiber f(a, b)`는 sema에서 core의 `@new_fiber(f, {a, b})` 호출로 바꾼다. `spawn`과 같은 꼴이다(`FnTuple[Sig]`,
  `@fiber_entry[Sig]`가 `@call(func, &args)`). `fiber:`는 본문을 `lambda_multi`로 파싱해 `@new_fiber_block(클로저)`로
  바꾼다. AST에는 `fiber_expr` · `suspend_stmt` 노드가 그대로 남는다(`cyber fmt`는 토큰 기반이라 영향 없음).
- `Fiber`는 `NoCopy` 구조체이고, 필드는 호스트가 만든 상태의 포인터 하나다. 상태와 스택은 `Thread.alloc`으로 잡고
  스레드의 fiber 목록(`ThreadC.fibers`)에 건다. panic과 `single_run`의 스윕은 `@deinit`을 부르지 않으므로
  `freeHeapPages`가 목록을 따라 해제한다.
- panic이 나면 `allocContextTrace`가 fiber 스택을 다 걷고, `Fiber.prev_*`로 resume 지점의 스택으로 넘어가 트레이스를
  이어 붙인다. 그 뒤 `exitFibers`가 스레드를 루트 스택으로 돌려놓는다. `prepEval`도 같은 일을 한다.
- `Thread.host_depth`는 `callFunc2`가 바이트코드를 도는 동안 1 늘어난다. resume 때의 값과 다른 깊이에서 `suspend`하면
  'Cannot suspend across a host call.' panic이다. 지금은 스크립트에서 닿는 경로가 없다. 호스트가 VM으로 되부르는 곳은
  spawn 스레드 진입뿐이고(AOT는 2026-11-23 C 백엔드와 함께 삭제), C API에는 스크립트 함수 호출이 없다. 그런 API가 생길
  때를 위한 가드다.

검사.

- sema(`semaFiberExpr`): 진입점이 식별자이거나 경로(`T.method` · `mod.func`, 2026-11-12부터)이면 시그니처를 먼저 본다.
  generator, 비-void 반환, borrow 매개변수를 `fiber` 식의 위치에서 보고한다. 그 밖의 꼴은 `@new_fiber` 안의
  `meta.error`가 잡는다(위치가 core.cy가 된다).
- 파서: `suspend` 뒤에 값이 오면 오류다. `fiber` 뒤가 호출이 아니어도 오류이고, 이름 있는 인자도 오류다.

스펙과 달라진 점 · 제약.

1. `a.resume()`만 쓰면 컴파일 오류다. 반환값을 버릴 수 없는 언어 규칙 때문에 `_ = a.resume()`으로 쓴다. 스펙 5절 예제를
   고쳤다.
2. 인자는 첫 resume에서 `@call`이 복사해 넘긴다(`spawn`의 `@thread_entry`와 같다). `NoCopy` 매개변수는 컴파일 오류다.
   `@deinit`이 있는 복사 가능한 구조체는 사본과 원본이 각각 deinit된다.
3. 끝나지 않은 fiber의 소멸은 panic이다. 한 번도 resume하지 않은 fiber는 2026-11-12부터 소멸할 수 있다.
   - `Fiber.@deinit`이 `@fiber_cancel`로 `vmc.Fiber.cancelled`를 켜고 한 번 resume한다. 그러면 `@fiber_entry`가
     `@fiber_cancelled()`를 보고 호출 없이 반환한다. 인자는 진입 프레임의 매개변수라 그 반환에서 해제된다.
   - `Sig`를 아는 해제 함수를 `Fiber`에 따로 둘 필요가 없다. 대가는 fiber 시작마다 호스트 함수 호출 한 번이다.
   - 인자의 `@deinit`이 `suspend`하면 fiber가 끝나지 않아 'The fiber is still in progress.' panic이 된다.
4. 진입점은 함수 이름이다. `fiber obj.work()`는 수신자를 묶지 못한다. 메서드는 `fiber Job.work(job, 2)`로 쓴다(원래 되던
   형태다). 값에 대한 메서드 호출 꼴은 2026-11-12부터 이 표기를 알려 주는 컴파일 오류다. 수신자가 식별자일 때만 보고, 그
   밖의 수신자 식은 이전의 필드 오류 그대로다. `obj.work()` 꼴을 받아들일지는 정하지 않았다.
5. `fiber:` 본문은 람다의 캡처 규칙을 그대로 따른다. `^T`는 공유하고, `&T`는 빌리고, 그 밖의 지역 변수는 fiber를 만들
   때의 값을 복사한다(`project_closure_copy_capture.md`, 테스트 `concurrency/fiber_block_capture_copy.cy`). `&T` 캡처를
   fiber에서 막는 규칙은 넣지 않았다.
6. `Future.await()`는 fiber 안에서도 spin했다(spawn의 Future). 2026-11-12 단계 3부터 fiber를 멈춘다(아래 "단계 3 구현"
   절).
7. 루트 맥락의 `suspend`는 no-op이다. 임베딩의 `CL_YIELD`는 없다.
8. AOT(`cgen.zig`)는 지원하지 않는다. 2026-11-23에 C 백엔드를 지워 해당 없다.

테스트:
- behavior `concurrency/fiber.cy`(성장 · 중첩 · generator 소비 · 블록 형태 포함)와 오류 6개 · panic 3개.
- lib 테스트 3개(누수 검사 할당자): 정상 종료, 중첩 fiber 안 panic 뒤 재사용, `single_run`에서 진행 중인 fiber.
- tree-sitter `fiber_expression` · `suspend_statement`.

남은 것은 단계 4(취소, 구조적 동시성)다. 4의 `obj.work()` 꼴은 넣지 않기로 했다(2026-11-12 사용자 결정). 단계
1(`CL_AWAIT`)은 2026-11-12에 구현했다(아래 절).

## 단계 1 구현 (2026-11-12)

tars-agent(이 언어를 code-act 주 언어로 내장할 에이전트)의 요청으로 구현했다. 능력 함수가 사용자 승인을 호스트 함수
안에서 동기적으로 기다리면 문제가 둘 생긴다. 벽시계 상한이 사용자가 고민하는 시간까지 세고, 취소해도 VM을 끊을 수
없다(F-42). 해법은 호스트 함수가 미완료 Future를 바로 돌려주고 VM 밖에서 기다리게 하는 것이다.

동작.

- main 스레드의 `Future.await()`가 미완료이고 `shared_state`가 없는 Future를 만나면 eval이 `CL_AWAIT`로 돌아온다. 호스트
  Future와 완료 전의 `FutureResolver`가 그런 Future다. 스택, 지역 변수, `persist_main` 상태, 연료, 현재 fiber는 그대로
  남는다.
- `cl_vm_resume`이 같은 `AWAIT` 명령을 다시 실행한다. 완료됐으면 이어 가고, 아니면 다시 `CL_AWAIT`다. 그래서 "완료하지
  않고 resume"을 다루는 코드가 따로 없다.
- 호출 깊이에 제약이 없다. generator의 `next`와 fiber 전환이 모두 같은 루프 안의 VM 명령이고 실행 상태가 전부
  `ThreadC`에 있어서, 루프를 나갔다 들어와도 된다.

결정(사용자 동의 2026-11-12).

1. fiber 안의 await도 eval을 탈출한다(요청 8번). 재개는 그 fiber 안에서 이어진다. 단계 3(다른 fiber에 양보)은 아니다.
2. spawn한 스레드 안에서는 panic이다(요청 9번). 문구는 'Cannot wait in a spawned thread for a future that the host or
   another context completes.'이고, 이전의 'Local future will never complete.' 자리다.
3. Future 완료는 eval을 돌리는 스레드에서만 한다(요청 12번). 완료는 힙 값을 쓰는 일이고 힙은 스레드 소유다. 원자 연산을
   넣지 않았다.
4. 완료하지 않고 `cl_vm_resume`을 부르면 다시 `CL_AWAIT`다.
   - `cl_vm_resume`은 멈춘 동안 들어온 interrupt 요청을 지운다(새 eval의 시작과 같은 규칙, 사용자 결정 2026-11-12).
     처음에는 남겨 두었다. 그러면 승인 대기 중에 발동한 벽시계 타이머가 resume 직후 스크립트를 끊는다. 요청서의 첫 번째
     문제가 그대로 남는 것이다. 호스트가 `CL_AWAIT`를 받고 타이머를 멈추기 전의 틈도 막을 수 없다. 플래그를 내리는 API도
     없다.
   - 멈춘 eval을 끊는 수단은 `cl_vm_abandon`이다.
   - 연료는 다시 채우지 않는다(스크립트가 한 일의 양이다).
5. 스크립트가 만든 미완료 Future(`FutureResolver`)도 같은 경로로 `CL_AWAIT`가 된다. 호스트 Future와 구조가 같아 구분하지
   않는다. 호스트는 모르는 Future면 버린다. CLI(`main.zig` `reportAbandonedAwait`)와 `cy.eval`(자식 VM)은 버리고
   panic으로 보고한다.
6. 켜는 옵션은 두지 않았다. `CL_AWAIT`를 모르는 호스트는 이전의 panic 대신 `CL_AWAIT`를 받는다.
7. 호스트 함수가 스크립트를 다시 부른 안쪽(`host_depth != 0`)에서는 C 프레임이 끼어 있어 'Cannot await across a host
   call.' panic이다.

C API(`cyber.h`의 "Suspended evals and host futures" 절).

~~~c
CLFuture* cl_future_new(CLThread* t, CLType* future_t, uint64_t tag);
uint64_t cl_future_tag(CLFuture* future);
size_t cl_vm_pending_futures(CLVM* vm, CLFuture** out, size_t cap);
bool cl_future_complete(CLVM* vm, CLFuture* future, const void* value);
bool cl_future_complete_error(CLVM* vm, CLFuture* future, int64_t err);
CLFuture* cl_vm_pending_future(CLVM* vm);
CLResultCode cl_vm_resume(CLVM* vm, CLEvalResult* res);
void cl_vm_abandon(CLVM* vm);
// 새 결과 코드: CL_ERROR_SUSPENDED
~~~

- `CLFuture`는 `FutureValue[T]` 힙 객체다. `Future[T]`는 그 포인터 하나짜리 구조체라 반환 슬롯(`CLValue`, 모든 타깃에서
  8바이트)에 포인터 값을 쓴다. 32비트 타깃(wasm32)에서 포인터 크기로 쓰면 위쪽 4바이트가 채워지지 않는다.
- `cl_future_new`의 `future_t`는 `cl_find_type(vm, "Future[!void]")`로 얻는다. 이미 확장된 인스턴스만 찾으므로,
  스크립트(호스트 함수의 선언)가 그 타입을 이름 지은 뒤여야 한다. 타입 포인터는 `cl_vm_reset` 뒤에 무효다.
- 값은 복사되고 Future가 소유한다(반환 슬롯과 같은 규칙). `Future[!U]`는 `U`를 받아 `Result`로 감싼다. 크기 없는 타입은
  `value`를 읽지 않는다.
- 호스트가 포인터를 보관하면 만들 때 `cl_thread_retain`으로 잡는다(규칙, tars-agent 피드백 2026-11-12).
  - 처음에는 "비교만 하면 잡지 않아도 된다"고 적었는데 틀렸다. 스크립트가 await하지 않고 버린 미완료 Future는 바로
    해제되고, 그 주소가 다음 `cl_future_new`에 다시 쓰인다. `for 0..8 |i|: _ = host.ask(i)`로 재현하면 Future 8개가 전부
    같은 주소였다. 포인터로 요청을 찾는 호스트의 표에 같은 포인터가 여럿 남는다.
  - 잡아 둔 Future는 주소를 혼자 쓰고, 스크립트가 버린 뒤에도 완료시킬 수 있다.
  - 놓는 때는 완료시킨 뒤, 또는 eval이 `CL_SUCCESS`로 끝났을 때다. panic · interrupt · `cl_vm_abandon` · `cl_vm_reset`
    뒤에는 놓지 않고 잊는다. 그 eval의 힙이 통째로 해제됐으므로(`freeHeapPages`는 참조 계수를 보지 않는다) 놓으면 해제된
    메모리를 건드린다.
  - lib 테스트 `A host that keeps the pointers of its futures retains them.`
- 태그(사용자 결정 2026-11-12, 0.4.8 전에 넣음): `cl_future_new(t, future_t, tag)` · `cl_future_tag(f)`. 위 규칙은
  경우가 셋이라 호스트가 틀리기 쉽다. 그래서 포인터를 보관할 필요 자체를 없앴다.
  - 호스트는 요청 번호를 태그로 주고, `cl_vm_pending_future(s)`가 준 Future의 태그로 요청을 찾는다. 그 Future들은 멈춘
    eval이 쥐고 있어 살아 있다.
  - `FutureValue`에 `tag int` 필드를 더했다(40 → 48바이트, `core.cy`와 `heap.zig`의 미러). 호스트가 만들지 않은 Future는
    0이다.
  - retain 규칙은 지금 기다리지 않는 Future를 완료시키려고 포인터를 보관하는 호스트에만 남는다. 예제 `host_await.c`는
    태그만 쓰고 포인터를 보관하지 않는다.
  - lib 테스트 `cl_future_tag identifies the request of a pending future.`

구현.

- `vm.zig` `zAwait`: 미완료 로컬 Future를 만나면 `Compiler.await_future`에 기록하고 `RES_AWAIT`를 돌려준다. `vm.c`의
  `AWAIT`는 pc를 그 명령으로 되돌려 저장한다.
- `VM.eval`의 뒤처리를 `finishExec`(성공) · `failExec`(실패)로 떼어 `resumeEval`과 공유한다. `failExec`는
  `error.Await`면 아무것도 버리지 않는다. `resumeEval`은 `prepEval` · `resetStop`을 부르지 않는다. 둘은 fiber와 연료를
  초기화하기 때문이다. interrupt 플래그만 직접 지운다.
- `abandonEval`: `ret_panic` 뒤 `handleInterrupt`로 되감고 `failExec(error.Interrupted)`를 부른다. fiber 안이면
  `exitFibers` 경로를 탄다. `VM.deinit`(reset 포함)이 멈춘 eval을 먼저 버리고 panic 메시지를 지운다. 지우지 않으면 다음
  `prepEval`이 이중 해제한다.
- 상태는 `Compiler.await_future` 하나다. `VM` 구조체는 `vm.h` padding 때문에 늘리지 못한다.
- `lib.zig` `futureSlot`: 객체의 타입에서 `data ?T`의 레이아웃을 읽는다(`zero_union`이면 태그 없음, 아니면 태그 8바이트
  뒤).

조사 중 찾은 것이 둘 있다. `yield` 식의 임시 값이 샜고(F-97, 수정), 임시 수신자의 평가 순서가 틀렸다(F-98, 당시 미수정.
0.4.8의 `18dde37c`에서 고침).

테스트: lib `src/lib_test/await.zig`(누수 검사 할당자).
- 기본 · 연속 await, 깊은 호출 · generator 본문 · fiber
- 값 · 오류 완료와 `!else`, 완료된 Future의 빠른 경로, await하지 않은 · 미완료 Future
- `persist_main` 지역 변수의 이월과 결과
- 버리기 뒤 재사용 · 멈춘 동안의 거부 · fiber 안에서 버리기 · reset · deinit
- resume 뒤 연료 · interrupt · 메모리 상한 · panic
- 스크립트 Future와 spawn 스레드

예제는 `examples/libcyber/host_await.c`다(`lib-standalone-test`에 등록).

남은 것: 단계 3(fiber 안 await를 양보로) · 단계 4의 취소, `CL_YIELD`, AOT(2026-11-23 C 백엔드 삭제로 해당 없음). 호스트
함수가 부른 스크립트 안의 await는 panic이다.

## `Future.wait_any` (2026-11-12)

단계 4의 일부다. 사용자 지시로 단계 1에 이어 구현했다. 도구 여러 개를 먼저 시작해 두고 먼저 끝난 것부터 받는 스크립트를
쓸 수 있다.

- `fn Future::wait_any(futures [&]Future[%T]) -> int`는 먼저 끝난 Future의 인덱스를 준다. 여럿이면 목록에서 앞선
  것이다. 같은 `T`만 섞는다.
- 목록에 spawn Future가 하나라도 있으면 `await`처럼 VM 안에서 기다린다(큐의 스레드 작업을 돌리며 spin). 이때 호스트
  Future만 기다리는 탈출은 하지 않는다. 호스트가 완료시키지 않고 resume하면 호스트 쪽 busy loop가 되기 때문이다.
- 목록이 전부 로컬 Future이고 아무것도 끝나지 않았으면 eval이 `CL_AWAIT`로 나간다.
  `cl_vm_pending_futures(vm, out, cap)`가 목록 전체를 돌려준다. 호스트는 그중 아무것이나, 여러 개여도 완료시킨 뒤
  resume한다. `cl_vm_pending_future`는 목록의 첫 번째다.
- 구현: builtin `@await_any(ptr, len)`(`core.zig` `await_any`)가 `RET_AWAIT`(2, `vm.h`)를 돌려주면 `CALL_HOST`가 pc를 그
  호출에 둔 채 `RES_AWAIT`로 나간다. resume은 같은 호출을 다시 실행한다(인자가 레지스터에 남아 있다). 새 opcode는 없다.
  목록은 `Compiler.await_any`가 가리킨다(스크립트가 넘긴 span의 메모리, 멈춘 동안 움직이지 않는다).
- interrupt: spin 중에 요청이 오면 builtin이 -1을 돌려주고 `wait_any`의 루프가 검사점에서 멈춘다.
- 테스트: lib `Future.wait_any suspends the eval until the host completes one of the futures.`, behavior
  `concurrency/future_wait_any.cy` · `future_wait_any_empty_panic.cy`, `spawn.cy`의 한 절.

`await` 하나씩으로도 동시 실행은 된다. 요청을 먼저 다 보낸 뒤 순서대로 await하면, 호스트는 자기가 만든 Future를 전부
알고 있어 한꺼번에 처리할 수 있다. `wait_any`가 더하는 것은 "먼저 끝난 것부터"다.

## 단계 3 구현 (2026-11-12)

사용자 지시("이번 시즌에 fiber 관련 동시성 동작을 모두 완성해 0.5를 낸다")로 구현했다. 스펙 4절의 정의 그대로다.
`await()`는 "완료될 때까지 현재 실행 맥락을 멈춘다"이고, fiber 안에서는 그 fiber를 멈춘다.

동작.

- `AWAIT` 명령이 fiber 안에서 미완료 Future를 만나면 `Fiber.await_single`에 Future를 적고 `FIBER_SWITCH_OUT`으로
  resume한 쪽에 `.suspended`를 돌려준다. `Fiber.pc`는 그 `AWAIT` 명령 자신이라 다음 resume이 같은 명령을 다시 실행한다.
  아직 미완료면 다시 멈춘다. 그래서 "대기 중인 fiber의 resume은 본문에 들어가지 않는다"를 위한 코드가 따로 없다. 힙
  할당도 없다.
- `Future.wait_any`(builtin `@await_any`)는 fiber 안에서 `RET_FIBER_AWAIT`(3)를 돌려주고 `CALL_HOST`가 fiber를 멈춘다.
  resume 때 같은 호출이 다시 실행된다.
  - 기다리는 목록은 `Fiber.await_ptr` · `await_len`이고, fiber가 소유한 사본이다(`await_owned`, Future마다 참조 하나).
    다시 실행된 호출도 인자가 아니라 사본을 본다. 사본은 호출이 값을 돌려줄 때 반납한다.
  - 사본을 두는 까닭은 호출이 받은 `[&]Future`가 빌린 것이기 때문이다. fiber가 멈춘 동안 다른 맥락이 목록을 바꾸거나
    해제할 수 있고, `wait_ready` · `waiting`은 fiber 밖에서 그 Future들을 읽는다. 커밋 뒤 자동 보안 리뷰가 지적해
    고쳤다.
- `FIBER_RESUME`이 대기 기록을 지운다. 멈춘 명령이 다시 실행되며 필요하면 다시 적는다.
- fiber 안의 await는 대기 큐의 스레드 작업을 직접 실행하지 않는다(루트의 await는 한다). 처음에는 멈추기 전에 하나
  실행하게 했는데, 그 작업이 fiber 안에서 끝까지 돌아 다른 fiber가 시작도 못 했다(Release 빌드의 테스트가 순서로
  잡았다). 큐의 작업은 `wait_ready`가 루트에서 실행한다. 그래서 워커가 없는 풀(cpu 1개)에서는 `wait_ready`를 부르지 않는
  루프가 끝나지 않는다.
- `Fiber.wait_ready()`(builtin `@fibers_wait`)는 스레드의 fiber 목록에서 `SUSPENDED`이고 대기 기록이 있는 것을 훑는다.
  하나라도 끝났으면 `true`, 기다리는 fiber가 없으면 `false`다. 둘 다 아니면 기다린다.
  - spawn의 Future가 섞여 있으면 VM 안에서 기다린다. 호스트 Future뿐이면 `Compiler.await_buf`에 전부 모아 `CL_AWAIT`로
    나간다(`cl_vm_pending_futures`가 그 목록을 돌려준다).
  - fiber 안에서 부르면 `Fiber.await_fibers`를 켜고 그 fiber를 멈춘다(중첩 스케줄러용).
- `Fiber.waiting()`은 대기 기록이 있고 아직 끝난 Future가 없는지를 돌려준다.

결정.

1. 런타임 스케줄러를 두지 않았다. 누가 다음에 도는지는 스크립트의 resume 루프가 정한다. 다음 단계의 범위 객체(구조적
   동시성)가 자식들을 돌리는 자리이고, 전역 큐는 그와 겹친다. 런타임이 주는 것은 "모두가 대기 중일 때 쉬는
   법"(`wait_ready`) 하나다.
2. `resume`의 반환값은 `.suspended` · `.done` 그대로다. 네 번째 상태(`.waiting`)를 넣지 않고 `waiting()`으로 묻는다.
   그래서 `FiberStatus`가 `GeneratorStatus`와 같은 모양으로 남는다.
3. 0.4.8의 "fiber 안 await도 eval을 탈출한다"(tars-agent 요청 8번)를 바꿨다. fiber를 쓰면서 호스트 Future를 기다리는
   스크립트는 루트에서 `Fiber.wait_ready()`를 불러야 한다. 부르지 않는 루프는 호스트에 돌아가지 않고 상한까지 돈다.
   tars-agent에 알릴 것.
4. 루트 맥락의 await는 그대로다(spawn Future는 spin, 호스트 Future는 `CL_AWAIT`). spawn한 스레드의 루트가 호스트
   Future를 기다리면 여전히 panic이다. 그 스레드 안의 fiber는 멈출 수 있지만 `wait_ready`가 같은 panic을 낸다.

테스트: behavior `concurrency/fiber_await.cy`(spawn Future 교차 실행, `FutureResolver`, `wait_any`, 중첩 fiber,
generator 본문), lib `Fibers that await host futures run interleaved, and the host sees all of their futures.`와
기존 fiber · abandon 테스트 갱신.

남은 것: 취소(멈춘 fiber의 스택 풀기) · 범위 문법 · 오류 전파(구조적 동시성), `CL_YIELD`, AOT(2026-11-23 C 백엔드 삭제로
해당 없음).

## 구조적 동시성 (2026-11-12 시작)

목표는 0.5다. 사용자 결정(2026-11-12)은 다음과 같다.

- 범위는 블록 문법(`scope |s|:`)으로 쓴다.
- 실패 정책의 기본값은 "하나 실패하면 나머지 취소"다.
- 취소는 강제 풀기다. 프레임의 값은 해제하되 사용자 코드는 더 실행하지 않는다. `await`의 타입은 그대로다.
- 진행 중인 fiber의 소멸은 panic 대신 취소다.

순서.

1. `Scope` 타입과 합류(2026-11-12 구현). `core.cy`의 `Scope` · `ScopeState`, `@scope_entry[Sig]`, `@start_scope_fiber`를
   두었다. `@start_scope_fiber`는 `@start_fiber`와 같은 호스트 함수이고, 상태 참조가 복사되는 인자의 첫 칸이다.
2. 자식의 `!void` 반환과 오류 전파(같이 구현). `@scope_entry`가 `try`로 받아 `ScopeState.err`에 첫 오류를 둔다.
3. 취소(2026-11-12 구현). 아래 "취소 구현".
4. `scope` 블록 문법, 범위 안 borrow 허용(2026-11-12 구현). 아래 "`scope` 블록 구현" · "범위 안 빌림 구현".

취소 구현(2026-11-12).

- sema `semaCancelPad`가 IR 노드마다 정리 블록(cancel pad)을 붙인다. 대상은 호출(`.call` · `.call_ptr` · `.call_union` ·
  `.call_trait`, `@call`), `suspend_`, `await_` 노드다.
  - 정리 블록은 `semaDestructBlock2(procBlock)` + `.ret`이다. `return`과 같은 해제 루틴이라 사용자 `@deinit`이 불린다.
  - 노드 주소 → 블록 맵은 `Chunk.cancel_pads`다. 살아 있는 지역 변수의 해시가 같은 연속 지점은 블록을
    공유한다(`Proc.cancel_pad_sig`).
  - 메인 블록과 generator proc에는 만들지 않는다. 패드 안의 소멸자 호출에는 패드를 붙이지 않는다.
- 식 중간의 값: 호출 IR을 만들기 직전, 소유한 관리 값이 대기 중(`seq_pending`)이면 `semaCancelHoist`가 `seqFlush`로 지역
  변수에 올린다. 호출 자신의 인자는 그 전에 `seqPop`으로 소유가 넘어가 있어 패드에 들지 않는다(피호출자의 패드가
  매개변수를 해제). `seq_pending`이 덮지 않는 식 모양(인덱스 식, 캐스트 인자 등)의 임시 값은 취소 때 누수된다(이중
  해제는 아니다).
- bc_gen: 지점에서 `push_cancel_site`가 `bc_local_map` 사본, `reg_end`, 인라인 사슬(지점의 패드 + 바깥 인라인 호출들의
  패드)을 적어 둔다. 함수 본문 뒤에 `gen_cancel_pads`가 그 상태로 패드를 생성한다(인라인 금지, 포인터 레이아웃 기록
  없음). 패드의 `.ret`는 사슬의 마지막에서만 실제 반환이 된다. 표는 `ByteCodeBuffer.cancel_table`(지점 pc → 패드
  pc)이다. 정상 실행 경로에는 명령이 늘지 않는다. ReleaseFast에서 `fib(32)`와 문자열 연결 30만 회의 시간이 변경 전과
  같았다(0.08초).
- 지점 pc: 호출은 호출 명령의 pc(`FrameInfo.prev_context`가 돌려주는 값)다. `SUSPEND`는 다음 명령(`Fiber.pc`)이다.
  `AWAIT`와 `CALL_HOST`(`@await_any` · `@fibers_wait`)는 명령 자신이다.
- 런타임: `Thread.unwindFiber`가 멈춘 fiber의 프레임을 위에서부터 걸어 전부 패드가 있는지 확인한다. 그 뒤 `Fiber.pc`와
  각 프레임의 반환 주소(`base[1]`)를 패드로 바꾼다.
  - 패드가 없는 프레임이 있으면 아무것도 바꾸지 않고 false다. 패드 안에서 부른 소멸자가 그런 프레임이다. generator
    본문도 그랬지만 아래 "제너레이터 본문 프레임의 취소"에서 풀렸다.
  - `Fiber.cancel()`(core.cy)이 그 뒤 한 번 resume하면 패드들이 차례로 돌아 `FIBER_END`에 닿는다. 그 resume이 `.done`이
    아니면(소멸자가 suspend) panic이다.
- `Fiber.@deinit`은 `cancel()`을 먼저 부른다. 취소하지 못한 fiber는 이전처럼 'The fiber is still in progress.'
  panic이다.
- `Scope.run`은 오류 뒤 남은 자식을 `cancel()`한다. 취소하지 못한 자식은 끝까지 돌린다.

`scope` 블록 구현(2026-11-12).

- 파서: 문장 머리의 `scope` 뒤가 `|`이면 `parseScopeBlock`으로 간다(AST `.scope_stmt{name, stmts}`, 노드 수 123). 그
  밖의 자리의 `scope`는 타입의 lifetime 수식어 그대로다. tree-sitter에 `scope_statement`(코퍼스 19/19), `cy` 모듈 미러에
  케이스를 추가했다.
- sema `sema_scope_stmt`: `try` 블록과 같은 방식으로 본문의 `!`를 가로챈다(`Proc.try_ctx`). 낮춘 모양은 함수 주석에
  있다. 본문이 실패하면 `@scope_abort(&s)`(남은 fiber 취소) 뒤 오류를 `semaPropagateError`로 내보낸다. 끝에 닿으면
  `@scope_join(&s)`의 결과를 `!`처럼 처리한다. `semaPropagateError`는 `.unwrap_res`의 오류 분기를 뽑아낸 것이다.
- 출구 구분: 오류 탈출은 취소이고, `return` · `break` · `continue`는 `Scope.@deinit`의 합류다. Kotlin의
  `coroutineScope`와 같은 선택이다(Trio도 예외만 취소한다).
- 함수 안의 `scope` 블록은 `!T` · `error` 반환이나 바깥 `try`를 요구한다(전용 컴파일 오류). 오류가 나갈 길이 필요하기
  때문이다. `void` 자식만 쓰는 블록에도 요구한다. 규칙을 하나로 두려고 그렇게 했다.

남은 것은 `seq_pending` 밖의 임시 값이다. 2026-11-14 탐침(식 모양 35가지, `@deinit` 횟수와 Debug 누수 보고)에서 새는
것은 `move x`뿐이었다. move는 지역 변수를 바로 `.dead`로 두는데, IR은 지역 변수 읽기라 `seqOrderFree`가 대기 목록에서
뺐다.

- 고침: move 결과를 `ExprResult.initOwned`(값, 자리 아님)로 돌려주고, 그 지역 변수를 읽는 IR에 `ir.Local.moved`를
  세운다(`sema_move.zig`). `seqPush`는 소유한 값이 `moved`가 선 지역 변수 읽기이면 `seqOrderFree`와 상관없이 대기 목록에
  넣는다.
- 덤으로 `take(move a)`(`^T`)의 정상 경로 누수도 사라졌다. 전에는 `.value_local`이라 `ownOrManageArg`가 관리하지 않았다.
- 테스트 `concurrency/fiber_cancel_move.cy`.

제너레이터 본문 프레임의 취소(2026-11-12).

- `sema_call.cancelPadApplies`가 generator proc을 더는 빼지 않는다. generator proc의 패드는 `.ret` 대신
  `.yield{deinit_head: null, end: true}`로 끝난다(`yield`의 정리 블록과 같은 모양). `RET_Y`의 end 경로가 `gen->done`을
  세우고, `base[1]`의 주소로, `gen->prev_fp`의 프레임으로 돌아간다.
- 소비자 쪽 지점은 `GEN_NEXT`다. `core.zig`의 `gen_next` builtin이 `semaCancelHoist` · `semaCancelPad`를 부르고
  `bc_gen.gen_gen_next`가 `push_cancel_site`를 단다. `.gen` 프레임의 `prev_context`는 `base[1] - 4`(`GEN_NEXT` 명령)라
  표의 키와 맞는다. `GEN_NEXT`는 보통 core의 `Generator.next` 안에 있고 그 함수의 패드는 반환뿐이다. 소비자의 패드가
  generator 참조를 해제하면 `Generator.@deinit` → `GEN_END`는 `done`을 보고 지나간다.
- `Thread.unwindFiber`의 첫 패스가 `.gen` 프레임을 받아들인다. 둘째 패스는 그대로다. 반환 주소가 `.vm` 프레임과 같은
  칸(`base[1]`)에 있기 때문이다.
- 남은 취소 불가가 둘 있다. 둘 다 소멸은 'panic: Fiber is still in progress.'이다. 2026-11-14에 이 둘을 풀고 필드
  미해제도 고쳤다("`@deinit` 안의 취소" 절).
  - (1) `^T` 참조의 해제(`release` 문)가 부른 `@deinit` 안에서 멈춘 fiber. `release`는 호출 IR이 아니라 패드가 없다.
  - (2) `GEN_END`가 돌리는 `yield` 정리 블록의 `@deinit` 안에서 멈춘 fiber. `Generator.end`의 `GEN_END` 지점에 패드를
    달지 않았다.
- 같이 고친 것(F-106): 블록 끝에서 차례로 소멸할 때, 소멸자 호출 지점의 패드가 이미 해제된 지역 변수와 해제 중인 지역
  변수를 다시 해제했다. 이제 `semaDestructBlock3`이 해제 중인 지역 변수의 번호(`Chunk.cancel_pad_var_end`, proc 깊이와
  함께)를 두고, `semaCancelPad`가 그 아래만 넣는다. `g2` 꼴(정상 경로의 `@deinit`이 매번 suspend)은 전에는 'A fiber was
  suspended while it was cancelled.' panic이었고 이제 취소된다.

범위 안 빌림 구현(2026-11-12).

- 시작 상태: `Scope.start`는 borrow 인자를 그냥 받고 있었다(F-105). `FnTuple[Sig]`는 `meta.new_struct` →
  `reifyStructType`으로 만들어져 `borrow_only`가 서지 않는다. 이 표시를 세우는 쪽은 택하지 않았다. `spawn` ·
  `@new_fiber` · `@call`이 같은 타입을 쓰므로 영향 범위가 넓다. 대신 `Scope.start` 호출 자리에서 필드를 본다.
- 거부: `sema_func.matchFuncSym2`가 `Scope.start`(`Sema.scope_start_sym`)로 풀린 호출마다
  `sema_hint.checkScopeStartCall`을 부른다. 인자 튜플에 borrow 필드가 있고 그 호출이 `Chunk.scope_start_call`이 아니면
  오류다. 템플릿 인스턴스는 `Sig`마다 한 번만 만들어지므로 검사를 `start` 본문(`meta.error`)에 둘 수 없다.
- 허용: `semaCallExpr`의 메서드 호출 경로가, 수신자가 `scope` 블록의 이름(`Local.scope_block`)이고 둘째 인자가
  리터럴이면 `sema_stmt.semaScopeStart`로 간다.
  - `semaTupleInit`이 그 리터럴의 borrow 원소마다 소유한 지역 변수(`borrowOwner`)를 `Chunk.scope_start_borrows`에 적고,
    호출 뒤에 검사한다.
  - 임시 값이면 오류다. 소유한 지역 변수가 `scope` 블록의 이름 변수보다 뒤에 선언됐어도 오류다(`varStack` 번호 비교).
  - 그 밖에는 `checkSharedBorrow` · `checkExclusiveBorrow`를 거쳐 소유한 지역 변수의 `active_borrows` ·
    `active_ex_borrows`를 올린다. 올린 것은 `Chunk.scope_borrows`에 두었다가 `sema_scope_stmt`가 끝날 때 내린다.
  - 소유한 지역 변수가 없는 borrow(전역 변수)는 그대로 통과한다.
- "블록보다 먼저 선언"으로 정한 이유: 본문 블록의 지역 변수는 본문이 끝날 때 해제되고 합류는 그 뒤다. `return` ·
  `break`로 나갈 때의 합류는 `Scope.@deinit`인데, `s`보다 먼저 선언된 지역 변수는 어느 출구에서든 `s`보다 늦게 해제된다.
  본문 안의 지역 변수를 허용하려면 합류를 본문 블록 안으로 옮겨야 하고, 조기 출구마다 따로 다뤄야 한다.
- 스택 이동: `thread.patch_frame_ptrs`가 "어느 스택의 프레임을, 어느 옛 범위에서 어느 새 주소로"를 인자로 받는다.
  - `growStackPrecise`는 자기 프레임을 고친 뒤 `Thread.patchFiberPtrs`를 부른다. 이 함수는 스레드의 모든 멈춘
    fiber(`ThreadC.fibers`의 `FIBER_SUSPENDED`)의 프레임을 걸어, 옮겨진 범위를 가리키는 표시된 레지스터를 고친다.
  - 실행 중인 사슬(자기를 resume한 쪽들)은 걷지 않는다. borrow를 가진 fiber는 빌린 프레임의 `Scope`를 통해서만
    resume된다. 그래서 빌려준 스택이 실행 중일 때 빌린 fiber는 멈춰 있다.
  - 2026-12-23(finding N-144): 스택을 가리키는 borrow는 그 스택에서 시작한 fiber의 인자로만(그 fiber가 다시 시작한 것
    포함) 밖에 나간다. 그래서 fiber를 시작한 적이 없는 스택(`Fiber.has_started`, 루트는 `Thread.root_has_started`)이
    옮겨지면 걷지 않는다. 자는 fiber N개가 각자 스택을 키우던 N²이 없어진다.
- `CALL_HOST`의 `RET_FIBER_AWAIT`는 호출 지점이라 이미 있었다. 레이아웃 지점 추가(`bc_emit.push_site_ptr_layout`): 다음
  세 곳이다.
  - 함수 진입(`CHK_STK`, 매개변수만). 시작 전 fiber의 `Fiber.pc`가 여기다.
  - `SUSPEND` 다음 명령. `Fiber.pc`가 가리키는 곳이다. 바로 뒤가 호출 명령이면 같은 pc라 표의 마지막 항목을 덮는다.
  - `AWAIT`.
- 실제로 일어나는 경우: 블록 본문이 도는 동안 자식은 시작 전이거나 끝났다(자식은 합류 안에서만 돈다). 그래서 흔한 경우는
  "시작 전 fiber + 본문의 깊은 호출"이고 테스트가 이것을 덮는다(보정을 뺀 ReleaseSafe 빌드는 `scope_block_borrow.cy`의
  첫 절에서 `Expected 12, found 0`). 시작한 뒤 멈춘 자식이 있는 동안 부모 스택이 옮겨지는 것은 `Scope.run` 자신의
  호출(`cancel` · `Fiber.wait_ready`)에서 스택이 모자랄 때뿐이라 테스트로 재현하지 못했다. `SUSPEND` · `AWAIT` 지점의
  레이아웃은 그 경우를 위한 것이고, 실행으로 확인한 것은 진입 지점 경로다.
- 남은 한계: 인자를 변수에 담은 `FnTuple`로는 borrow를 넘기지 못한다(리터럴만). choice · result payload 안의 스택
  포인터는 여전히 표시되지 않는다(F-104 남은 것).
  - 이 표시는 2026-11-14에 고쳤다. `mark_stack_ptr_regs`에 result(payload `reg + 1`) · choice(모든 경우의 payload)
    분기를 두었다. 같은 칸을 여러 경우가 표시하므로 새로 켠 칸만 센다(`gen_pop_locals`가 칸 수로 뺀다). 테스트
    `functions/payload_borrow_stack_grow.cy`.

전체 리뷰(2026-11-12, 0.4.9 태그 전).

- 방법: 기능마다 탐침 스크립트를 Debug와 ReleaseSafe로 돌렸다. 성능은 ReleaseFast로 쟀다. 탐침이 다룬 것은 취소 지점별,
  중첩 fiber, `wait_any`, 클로저 진입, 식 중간의 임시 값, 깊은 재귀 뒤 취소, 미시작 fiber의 인자 해제, generator를 가진
  프레임, `scope` 블록의 출구 경로와 `spawn`, generator 안의 블록, fiber 2만 개다.
- 찾아 고친 것: F-107(다른 청크에서 인라인된 지점의 패드), F-108(취소되는 fiber의 `Scope`), F-109(`Scope.run`의 제곱
  시간), F-110(조기 출구 뒤 fiber 오류의 panic), F-111(중첩 그룹의 `wait_ready`가 양보하지 않음).
- F-110의 수정으로 "출구 구분"이 바뀌었다. `return` · `break` · `continue`는 여전히 취소가 아니라 합류지만, 합류는
  `Scope.@deinit`이 아니라 출구 문장 앞의 `s.join()!`이 한다. 오류는 블록의 `try_ctx`를 거쳐 `abort` 뒤 바깥으로 간다.
  `return expr`의 식은 합류 뒤에 분석하고 실행한다. `Scope.@deinit`의 합류는 블록 밖에서 직접 쓴 `Scope`에만 남는다.
- `Scope.run`은 실패 여부를 라운드 시작이 아니라 fiber마다 본다. 전에는 실패한 fiber 뒤의 형제가 같은 라운드에서 한 번
  더 돌았고, 시작 전이던 형제는 그 한 번에 끝까지 갈 수 있었다(테스트 `scope_block.cy`의 `check_first_fails`).
- 중첩 그룹의 양보(F-111): fiber 안의 `@fibers_wait`는 끝난 Future가 있어도 반환하지 않고 한 번 양보한다. 끝난 Future의
  주인이 자기 하위 fiber인지 `fibers_wait`는 알 수 없고(스레드의 fiber 목록은 평평하다), 바깥의 것이면 반환해도 진행이
  없다. 양보한 호출은 resume 때 다시 실행되므로 `Fiber.await_yielded`로 "이미 양보했다"를 기억해 1을 돌려준다. 비용은
  자기 하위의 Future가 이미 끝나 있던 경우의 왕복 한 번이다.
- 교훈: `out.* += fut.await()`는 await 전에 `out.*`를 읽는다(F-98의 평가 순서). 여러 fiber가 같은 값에 더하는 테스트는
  `v := fut.await()` 뒤에 더한다. 탐침 하나가 이것 때문에 틀린 합을 냈다.
- F-107 수정의 후속: 다른 청크의 패드를 재생성할 때 `nop_label`은 그 청크의 IR 버퍼를 가리키므로
  건너뛴다(`gen_nop_label`의 `cancel_replay` 조건). Debug 빌드의 `modules/core.cy`가 범위 밖 인덱스로 잡았다.
- `Scope`의 새 구조: 끝나지 않은 fiber만 시작 순서로 들고(2026-11-26부터 host의 `ScopeQueue`, 아래 "Scope 준비 큐"),
  `ScopeState.running`을 둔다. `Fiber.cancel`의 본체는 `fiber_cancel(state)`로 빼서 `Scope`가 `Fiber` 값 없이 쓴다.
  `Array[Fiber]`를 유지하지 않은 이유는 `NoCopy` 원소를 배열 밖으로 옮기는 연산이 없어 끝난 것만 골라 버릴 수 없기
  때문이다.
- 고치지 않은 관찰:
  - (1) 루트의 `await`와 `Fiber.wait_ready`는 워커 스레드를 기다릴 때 spin한다. 큐에 남은 작업은 직접 돌린다. 이번 시즌
    이전부터의 설계다. 오래 걸리는 작업을 워커가 잡고 있으면 코어 하나를 쓴다. 이것은 2026-11-14에 고쳤다.
    - 기다리는 쪽은 `worker.zig`의 프로세스 전역 세대 값 `progress`에서 `waitProgress`로 잠든다. 이 값은 작업 큐 추가 ·
      작업 끝 · 워커 유휴 · `cl_vm_interrupt`에서 올리고 futex로 깨운다. 기다리는 쪽은 상태를 보기 전에 세대를 읽어
      놓으므로 그 사이의 사건을 놓치지 않는다.
    - 10ms 시간 제한은 알림이 없는 연료 소진과 spawn한 스레드의 interrupt 표시를 위한 것이다.
    - `Pool` 필드가 아닌 이유는 `vm.h`가 `VM`의 배치를 미러하기 때문이다.
    - lib 테스트 `A thread that awaits a spawned thread sleeps instead of spinning.`(이전 코드에서 실패).
  - (2) `Fiber.waiting()`은 `wait_ready`로 멈춘 fiber에 대해 스레드의 모든 fiber를 훑는다. 중첩 그룹이 많으면 라운드당
    그룹 수 × fiber 수다.
  - (3) 양보만 하는 fiber와 Future를 기다리는 fiber가 섞이면 `Scope.run`은 쉬지 않고 돈다(설계대로).
- 측정(ReleaseFast, M 계열): fiber 100개 × 2만 번 양보 0.12초, fiber 하나짜리 `scope` 블록 20만 번 0.09초, `resume`
  200만 번 0.05초.

(구현 전의 조사 기록) 지금의 한계는 오류 뒤에 시작하지 않은 fiber만 버린다는 것이다(`@fiber_cancel`). 진행 중인 fiber는
끝까지 돈다. 위 순서의 3(취소)이 들어가면 정책 A가 완성된다. `Scope.@deinit`은 합류한 뒤 남은 오류를
`panic_unwrap_error`로 올린다.

취소의 구현 방법(조사 결과, 미구현).

- 끝나지 않은 generator의 소멸이 같은 문제를 한 프레임에 대해 풀고 있다. sema가 `yield`마다 정리
  블록(`semaDestructBlock2(procBlock)` + 끝 표시)을 만들고, `RET_Y`가 `Generator.deinit_pc`에 그 주소를 둔다.
  `GEN_END`가 거기로 뛴다.
- fiber는 호출 깊이 어디서든 멈추므로 멈춘 스택의 모든 프레임이 "호출 도중"이다. 그래서 호출 지점마다 정리 블록(또는
  살아 있는 소유 레지스터의 표)이 필요하다. 반환 주소 → 정리 블록 표를 두고, 취소가 각 프레임의 반환 주소를 정리
  블록으로 바꾼다. 그 뒤 fiber를 한 번 resume하면 위에서부터 차례로 정리하고 `FIBER_END`에 닿는다. 평소 실행 비용은
  없다.
- 어려운 점:
  - (1) 식 중간의 임시 값(`foo(a(), b())`에서 `b()` 안에서 멈추면 `a()`의 결과). `seq_pending` · `seqFlush`(F-98)를 모든
    호출 앞에서 강제해 지역 변수로 올려야 sema가 살아 있는 값을 전부 안다.
  - (2) bc_gen의 임시 레지스터.
  - (3) fiber 스택 위에서 도는 generator 본문 프레임.
  - (4) panic 경로는 힙을 통째로 버려 프레임별 해제가 없으니 재사용할 수 없다.
  - (5) 호스트 쪽 `destructValueAt`은 사용자 `@deinit`을 부르지 않으므로, 표 + 호스트 해제 방식은 정리의 의미가
    달라진다.


## `@deinit` 안의 취소 (2026-11-14)

사용자 지시(0.4.11 전에 고칠 것)로 0.4.9의 알려진 문제 중 셋을 고쳤다. `release`가 부른 `@deinit` 안의 fiber와
`Generator.end`가 부른 `@deinit` 안의 fiber는 취소할 수 없었다. 취소로 끊긴 `@deinit`의 값은 필드가 해제되지 않았다.

- keep 지점: 소멸 루틴 안의 지점은 패드 대신 `sema_call.CancelPad.keep`을 받는다. 소멸 루틴은 builtin 모듈의 `@destruct`
  · `@partial_destruct` · `@deinitObject` · `@destructBox` 인스턴스와, builtin 모듈에 선언된
  `@deinit`이다(`sema_call.isCancelKeepFunc`).
  - bc_gen은 패드를 만들지 않고 표에 `PcCancelPad.keep`을 적는다. `Thread.unwindFiber`는 그 프레임의 반환 주소를 바꾸지
    않는다. 그래서 프레임은 소멸을 끝까지 하고 자기 호출자의 패드로 돌아간다.
  - 사용자 `@deinit`의 프레임은 보통 패드(반환)라 사용자 코드는 더 돌지 않고, 그 아래 `@destruct`가 필드를 해제한다.
- 인라인: 지점의 사슬(자기 패드와 바깥 인라인 호출들의 패드)이 모두 keep이거나 모두 아니어야 한다. 섞이면 지점을 적지
  않는다(그 자리의 취소는 false). 섞임이 fiber가 멈출 수 있는 곳에 생기지 않도록 `bc_gen.inline_keeps_cancel`이 두
  가지를 막는다.
  - (1) 사용자 `@deinit`에 닿을 수 있는 타입의 소멸 루틴을 일반 함수에 인라인하지 않는다. 닿는지는
    `sema_call.destructMayRunScript`가 필드, 옵션 · result · choice payload, 벡터 원소, `^T`의 대상, builtin 컬렉션의
    타입 인자를 따라가 본다. 함수 값과 trait 객체는 true다.
  - (2) 소멸 루틴 사슬 안에 스크립트 함수를 인라인하지 않는다.
- `release`: sema가 `.release` 문에 패드를 달고(`semaReleaseLocal`), bc_gen `pushRelease`가 `deinit_obj` 호출 pc에
  지점과 포인터 레이아웃을 둔다(전에는 레이아웃도 없었다).
- `GEN_END`: `gen_end` builtin이 `gen_next`처럼 hoist · 패드를 달고 `gen_gen_end`가 지점을 둔다. `Generator.@deinit`은
  keep이라 `self.end()` 뒤의 `self.deinit()`(프레임 버퍼 해제)까지 간다.
- 같이 고친 것: 문장 끝 임시 값(`popLocals2`)과 단일 지역 변수의 소멸(`semaDestructLocal`: 재대입의 옛 값 등)에서,
  소멸자 호출 지점의 패드가 그 값을 다시 소멸했다(F-106의 다른 경로). 전에는 `@deinit`이 두 번 불렸고, keep으로 필드
  해제가 이어지자 이중 해제(Debug `double free`)로 드러났다. `popLocals2`는 `semaDestructBlock3`처럼
  `cancel_pad_var_end`를 둔다. `semaDestructLocal`은 `Chunk.cancel_pad_skip`으로 그 지역 변수 하나를 패드에서 뺀다.
- 남은 것: 취소 도중 `@deinit`이 다시 멈추면 panic이다(설계대로. 매뉴얼 예제를 이것으로 바꿨다). 2026-11-16에
  풀렸다(아래 절).
- 테스트 `concurrency/fiber_cancel_deinit.cy`(블록 끝, `release`, 목록 리터럴의 임시 값, `Generator.end`).
- 리뷰 뒤 정리(2026-11-14):
  - (1) keep 표지는 `*ir.Stmt` 맵에 넣던 전역 sentinel 대신 `sema_call.CancelPad` union(`keep` · `pad`)이다.
  - (2) `isCancelKeepFunc`는 이름 문자열 대신 템플릿 동일성(`Sema.dtor_fn` · `partial_dtor_fn` · `deinit_obj_tmpl`,
    `Sema.destruct_box_fn`)으로 판정하고 `Func.info.cancel_keep`에 캐시한다. builtin `@deinit`만 언어가 정한 이름으로
    본다. 쓰이지 않던 `@destruct_span`은 keep 판정 밖이라 지웠다(2026-11-26). 원소 구간을 소멸하는 루틴을 다시 두면 이
    판정에 더해야 한다(패드를 받으면 나머지 원소를 놓친다).
  - (3) `semaReleaseLocal`은 대상 타입의 소멸이 스크립트 코드를 부를 수 있을 때(`destructMayRunScript`)만 지점을 단다.
    그 판정은 generator 인스턴스를 명시적으로 true로 본다(본문의 deinit 블록이 스크립트 코드다).
- `move x`의 표시는 IR 포인터 키의 사이드 테이블이 아니라 `ir.Local.moved` 플래그로 두었다. 표는 seqPush에 닿지 않은
  move 항목을 chunk 끝까지 들고 있었고, IR 버퍼 재사용 때 주소가 겹칠 수 있었다.

## `scope` 블록 규칙 사용자 확정 (2026-11-14)

2026-11-12에 내가 정해 구현한 네 규칙을 사용자가 확정했다.

1. `return` · `break` · `continue`는 취소가 아니라 합류다. 출구 문장 앞에서 fiber가 끝나기를 기다리고, 그 사이 fiber의
   오류는 문장 대신 블록을 떠난다. `return expr`은 합류 뒤에 계산한다. 확정. 사용자 요청: LSP나 lint가 블록 안의 이
   문장이 즉시 나가지 않는다는 것을 알려 주면 좋겠다. 다른 언어의 처리를 검토한다(아래).
2. 함수 안의 블록은 `!T` · `error` 반환이나 바깥 `try`가 필요하다. 확정.
3. 빌릴 수 있는 것은 블록보다 먼저 선언된 값뿐이고, 블록 끝까지 빌리며, 인자는 리터럴로만 넘긴다. 확정. 우리 언어의
   규칙으로 정한 것이고, 디자인을 바꿀 필요가 생기면 다시 검토한다.
4. fiber가 실패하면 같은 라운드의 뒤쪽 형제도 바로 취소한다. 확정.

### 다른 언어의 블록 안 조기 탈출

| 언어 | 블록 | body의 `return` · `break` | 확인 |
|---|---|---|---|
| Python Trio · anyio | `async with open_nursery()` | 자식이 끝나기를 기다린다. 취소하지 않는다 | flake8-async ASYNC121 |
| Python asyncio | `async with TaskGroup()` | 같다(나갈 때 기다림, body 예외만 취소) | 언어 문서 기억, 미확인 |
| Swift | `withTaskGroup` | 남은 자식을 기다린다. 정상 종료에서는 취소하지 않는다 | Apple 문서, SE-0304 |
| Kotlin | `coroutineScope { }` | 블록은 자식이 끝날 때 끝난다. 비지역 `return`은 쓸 수 없고 `return@coroutineScope`도 기다린다 | 기억, 미확인 |
| Rust | `std::thread::scope` | 남은 스레드를 join한 뒤 돌아온다 | 기억, 미확인 |
| Java 25 (JEP 505, preview) | `try (var scope = StructuredTaskScope.open())` | `join()` 없이 닫으면 `close`가 `IllegalStateException`("Owner did not join"). 조기 탈출을 오류로 본다 | OpenJDK 커밋 설명 |

정리하면 대부분(Trio, asyncio, Swift, Kotlin, Rust)은 우리와 같이 기다린다. Java만 합류 없는 탈출을 실행 시 오류로
만든다. 도구로 알리는 선례는 flake8-async ASYNC121(`control-flow-in-taskgroup`)이다: "return, continue, and break inside
a TaskGroup / Nursery can lead to counterintuitive behaviour". 고치는 법으로는 블록 안에서 cancel scope를 취소하고
문장을 블록 밖에 두라고 권한다. SonarSource S7514도 같은 패턴을 짚는다(다른 fiber의 오류가 `return` 값을 이긴다).

### 우리 쪽 안 (2026-11-18 구현: 안 1과 안 3)

컴파일러에는 경고가 없고, 이 작업 전의 LSP 진단은 오류(severity 1)뿐이었다(`src/lsp/server.zig`).

- 안 1: sema의 `semaScopeExitJoin`이 합류를 넣는 출구 문장의 위치를 `Chunk`에 메모로 남기고, LSP가 그 위치에 severity
  3(Information) 진단을 낸다. 문구는 '`return` waits for the fibers of the `scope` block before it leaves, and its value
  is computed after them. An error of a fiber leaves in its place.'이다. 컴파일 결과(CLI · `cl_vm_eval`)에는 나오지
  않는다. 메모 통로를 새로 만든다.
- 안 2: hover만 낸다. `return` 위에 같은 문장을 보인다. 작지만 사람이 마우스를 올려야 보인다.
- 안 3: inlay hint(P5 계획)로 문장 끝에 `waits for fibers`를 보인다. P5 기반이 먼저 필요하다.
- Java처럼 오류로 만드는 것은 확정한 규칙 1과 맞지 않아 제외한다.
- 구현(2026-11-18, 사용자 요청으로 LSP 코드 지원 · 린트를 넓히며): 안 1과 안 3을 같이 했다. sema가 출구 문장을
  `Compiler.ref_scope_exits`에 적고 `cl_vm_symbol_hints`가 `CL_HINT_SCOPE_EXIT`로 낸다. 서버는 키워드에 Information
  진단을, 문장 끝에 inlay hint `waits for fibers`를 낸다. 컴파일 결과(CLI · `cl_vm_eval`)에는 나오지 않는다. 자세한 것은
  `docs/specs/2026-11-12-lsp-design.md` 12절에 있다.

출처: https://flake8-async.readthedocs.io/en/latest/rules.html, https://rules.sonarsource.com/python/RSPEC-7514,
https://developer.apple.com/documentation/swift/withtaskgroup(of:returning:isolation:body:),
https://git.openjdk.org/loom/commit/ef84eca96d7ac8929b0dd5ba9d9d56f7722fd274

## 취소 도중 다시 멈춘 `@deinit` (2026-11-16)

0.5 작업의 첫 항목이다. 패드가 부른 `@deinit`이 `suspend` · `await`에서 멈추면 `fiber_cancel`이 'A fiber was suspended
while it was cancelled.'로 panic했다.

- 의미: 그 `@deinit`도 fiber가 있던 다른 함수처럼 멈춘 자리에서 끝난다(뒤 코드는 돌지 않음). 값의 나머지는 keep
  프레임(`@destruct` 등)이 해제하고 패드는 다음 지역 변수로 간다.
  - Kotlin(`finally`의 suspend가 곧바로 취소 예외), Trio(취소된 범위의 checkpoint가 곧바로 `Cancelled`)와 같은 선택이다.
  - 끝까지 돌려 주는 쪽(asyncio의 `finally` 안 await)은 택하지 않았다. 취소가 Future를 기다리며 막힐 수 있고, "멈춘
    함수는 더 돌지 않는다"는 규칙이 둘로 갈린다.
- `fiber_cancel`(core.cy): unwind 뒤 resume이 `.done`이 아니면 다시 unwind하고 resume한다. 다시 unwind하지 못하면 'A
  fiber that was cancelled stopped where it cannot be cancelled.'이다. 패드가 없는 지점이 그런 경우다(인라인 사슬의 keep
  섞임, 호스트 호출 너머).
- 다시 unwind할 때 막히던 곳이 둘 있었다.
  - (1) 패드 안의 호출 지점은 표에 없었다. 이제 `push_cancel_site`가 `cancel_replay` 중이면 그 pc를
    `Chunk.cancel_replay_keeps`에 모으고, `gen_cancel_pads`가 몸체 지점 뒤에 `keep`으로 붙인다. 패드는 몸체 뒤에
    생성되므로 표의 정렬이 유지된다.
  - (2) 첫 unwind가 반환 주소를 패드 시작으로 바꾼 프레임. `thread.get_unwind_target`은 표에 없는 pc가 어떤 지점의 패드
    시작이면 `keep`으로 본다. 그 프레임은 어차피 패드로 돌아간다.
- (2026-11-16 정정, F-158) "패드의 호출 지점에는 포인터 레이아웃이 필요 없다"는 틀렸다. 빌린 스택의 이동만 따졌고 fiber
  자신의 스택 이동을 빠뜨렸다. 패드가 부른 `@deinit`이 스택을 키우면(fiber 스택은 64칸에서 시작) 그 프레임과 아래
  프레임이 옮겨지고, 뒤에 도는 `@deinit`이 borrow를 읽는다. 이제 패드는 지점의 레이아웃으로 생성하고 패드 시작 pc에도
  레이아웃을 기록한다(`project_stack_ptr_patch.md` "취소 패드").
- (2026-11-16 보완) 다시 unwind할 때 프레임을 처음부터 다시 걷지 않는다. 반환 주소가 패드 시작인 프레임(`.unwound`)을
  만나면 거기서 끝낸다. 그 아래는 앞선 unwind가 모두 돌려 둔 것이기 때문이다. 표의 선형 탐색(패드 시작인지)은 unwind 한
  번에 한 번이다. 전에는 멈춘 횟수 × 깊이 × 표 크기였다(깊이 4000에서 0.51초 → 0.01초 미만).
- 탐침: 깊은 호출 안의 `suspend`, 필드 Future의 `await`, 목록 원소, `release`, `Generator.end`, fiber 소멸, 실패한
  `scope`의 형제. Debug(누수 보고 없음)와 ReleaseSafe에서 통과했다. 테스트는
  `concurrency/fiber_cancel_deinit_suspend.cy`다. `fiber_in_progress_panic.cy`(이 panic의 테스트)는 지웠고 매뉴얼 예제는
  새 동작으로 바꿨다.
- (2026-11-16 보완) 취소하지 못하는 fiber의 테스트를 다시 넣었다. `concurrency/fiber_in_progress_panic.cy`는 실행 중인
  fiber가 자기 마지막 참조를 버리는 경우다(당시 문구 'Fiber is still in progress.', 매뉴얼의 문장. 지금 문구는 'The
  fiber is still in progress.'다). 2026-12-08(`02947549`)부터 이 테스트는 그 panic에 닿기 전에 'Cannot change `b.f`
  while a call or a loop up the stack borrows ...' panic으로 끝난다.
- 'A fiber that was cancelled stopped where it cannot be cancelled.'은 스크립트로 닿는 경로를 찾지 못해 테스트가 없다.
  패드 없는 지점에서 `@deinit`이 다시 멈춰야 한다.
  - 찾아 본 경로는 모두 정상으로 취소됐다. 타입 템플릿의 `@deinit`에서 부른 함수 템플릿, 함수 포인터, 람다, trait
    메서드, `@deinit`이 소비하는 generator의 본문, `Future.wait_any`, `Fiber.wait_ready`, `@deinit` 자신의 `scope`
    블록이다. 이 경로들은 `fiber_cancel_deinit_suspend.cy`에 테스트로 넣었다.
  - 패드 생성 중에 처음 인스턴스화되는 템플릿의 지점에도 패드가 있다. 호스트 프레임 너머는 'Cannot suspend across a host
    call.'이 먼저 막는다.
  - 이 panic은 패드 없는 지점이 생겼을 때의 불변식 보호로 둔다.

## 중첩 `scope`의 `Fiber.waiting` 비용 (2026-11-16)

0.5 작업의 둘째 항목이다. 2026-11-12 리뷰의 "고치지 않은 관찰 (2)"를 다룬다.

- 문제: `fiber_waiting`은 `wait_ready`로 멈춘 fiber(`await_fibers`, 안쪽 `scope`가 모두 기다리는 그룹)에 대해 "스레드의
  멈춘 fiber 중 끝난 Future를 기다리는 것이 있는가"를 스레드 전체를 훑어 답했다. 바깥 `Scope.run`이 바퀴마다 그룹마다
  물으므로 비용은 바퀴당 그룹 수 × fiber 수다. 탐침(그룹 M개 × fiber 5개, 한 바퀴에 Future 하나를 완료하는 드라이버
  fiber, ReleaseFast)의 결과는 M=50 5ms, 100 28ms, 200 336ms, 400 2833ms였다.
- 고침(`core.zig` `anyFiberFutureReady`, `Thread.fiber_ready_hint` · `fiber_none_ready`):
  - (1) "있다"는 찾은 fiber를 힌트로 두고 다음에 그 fiber만 먼저 본다. 멈춤 상태와 Future를 다시 확인하므로 낡은 답이
    없다.
  - (2) "없다"는 그때의 `vm.futureEpoch()`와 함께 둔다. 이 값은 프로세스의 Future가 끝날 때마다 오른다.
    `FutureResolver.complete`(`notifyFutureComplete`), `cl_future_complete` · `cl_future_complete_error`, 워커의 작업
    끝(성공 · 실패)이 그때다. fiber는 끝나지 않은 Future에서만 멈추므로 Future가 끝나지 않는 한 "없다"는 그대로다.
    epoch는 Future를 보기 전에 읽는다.
- (2026-11-16 대체) 이 캐시는 지웠다. 아래 "fiber의 소유 링크" 절에 있다.
- 풀의 progress epoch를 쓰지 않은 이유: single-threaded 빌드(wasm)에서는 `notifyProgress`가 아무것도 하지 않는다. 그런데
  거기서도 루트가 spawn 작업을 직접 돌려 Future를 끝낸다.
- 낡은 "없다"의 결과는 무한 루프다(`Scope.run`이 진행 없음 → `wait_ready`가 곧바로 1 → 다시 진행 없음).
  `notifyFutureComplete`의 증가를 뺀 변종은 새 테스트에서 시간 초과로 멈췄다. 힌트는 `freeFiber`가 지운다.
- 결과: M=50 4ms, 100 15ms, 200 63ms, 400 240ms. 남은 비용은 바퀴마다 자식 전부를 도는 `Scope.run` 자체와, Future가 끝난
  바퀴에 한 번 훑는 것이다(바퀴 수 × (M + N)).
- 테스트 `concurrency/scope_nested_wait.cy`(드라이버 fiber가 뒤 그룹부터 완료, 루트가 쥔 `Scope`와 양보만 하는 fiber).

## 변수에 담은 `FnTuple`의 빌림 (2026-11-16, 하지 않음)

0.5 작업의 셋째 후보였고, 비용에 비해 얻는 것이 없어 하지 않는다.

`scope` 블록의 `s.start`는 리터럴 `{...}`의 borrow만 받는다. 변수에 담은 `FnTuple`을 받게 하려면 `FnTuple`을 borrow
컨테이너로 표시해야 하고(`reifyStructType`), 그 타입을 같이 쓰는 `spawn` · `@new_fiber` · `@call`의 검사가 모두 바뀐다.

사용자 코드에는 `FnTuple`이 나오지 않는다. 테스트 · 매뉴얼 · `agent-guide.md`에 없고, 타입 인자인 함수 시그니처를 쓰는
문법도 사용자 쪽에 없다. 그래서 사용자가 닿는 경로는 리터럴뿐이고 이미 된다. 변수로 넘기면 나오는 오류는 리터럴을 쓰라고
말한다(`checkScopeStartCall`).

## 시작한 뒤 멈춘 자식이 있는 동안의 스택 이동 (2026-11-16)

0.5 작업의 넷째 항목이다. "범위 안 빌림 구현"의 `SUSPEND` · `AWAIT` 지점 레이아웃은 실행으로 확인하지 못한 경로였다.

- 탐침: 부모 fiber가 깊이 n(0..120)의 재귀 뒤, 크기 j(1..24칸)의 지역 배열을 가진 프레임에서 `scope` 블록에 들어간다.
  자식 하나는 `&x`를 받아 `await`에서 멈춘다. 그 뒤 (1) 루트가 Future를 끝내 다시 돌거나 (2) 형제가 실패해
  취소된다(borrow를 가진 값의 `@deinit`이 읽는다). 구성은 2880개씩이다.
- 변종 빌드로 판정했다. `patchFiberPtrs`를 통째로 끈 빌드는 (1) 350건, (2) 393건이 틀린 값(`0xaa`)을 읽었다. 시작한
  fiber만 건너뛰는 빌드는 0건이었다. Debug · ReleaseSafe 계측(시작한 fiber의 레지스터가 실제로 고쳐질 때 출력)도 기존
  테스트 전체를 포함해 0번이었다.
- 이유: 자식이 멈춘 동안 부모 스택에서 도는 코드는 `Scope.run`의 호출(`@scope_pop` · `@scope_wait` · `@scope_park` 같은
  호스트 함수와 `fiber_cancel`)뿐이다. 첫 바퀴는 자식을 처음 resume하기 전에 `@scope_join` → `join` → `run`으로 같은
  깊이까지 이미 내려가 있고, 스택은 줄지 않는다. 취소 쪽(`Scope.@deinit` → `abort` → `fiber_cancel`)도 그 깊이를 넘지
  않는다. 그래서 지금의 core.cy에서는 이 경로가 생기지 않는다. 두 지점의 레이아웃은 `Scope.run`이 더 깊은 호출을 하게 될
  때를 위한 방어로 남긴다.
- 테스트 `concurrency/scope_block_borrow_cancel.cy`는 취소 쪽 탐침을 줄인 것이다(n 60 × j 6). 시작 전 자식 경로를
  지나며, 위의 첫 변종 빌드에서 129건 실패한다. 이 테스트가 wasm32의 F-156(4바이트 포인터 둘이 든 칸의 보정)을
  드러냈다(`project_stack_ptr_patch.md`).

## fiber의 소유 링크: `wait_ready`가 기다리는 범위 (2026-11-16)

`0.4.12..HEAD` 코드 리뷰 6번에서 시작했다. 사용자 결정으로 진행한다.

- 문제: 안쪽 `scope`에서 기다리는 그룹 fiber(`await_fibers`)에 바깥 `Scope.run`이 묻는 것은 "네 자손 중 깨울 것이
  있는가"다. 그런데 답은 "스레드 어디든 끝난 Future를 기다리는 fiber가 있는가"였다. epoch 캐시는 이 질문의 훑기 비용만
  줄였다. 남은 비용은 헛깨움이다. Future 하나가 끝나면 답이 모든 그룹에 "있다"가 되어 주인 그룹보다 앞의 그룹이 전부
  resume된다. 깨어난 그룹은 자식을 한 바퀴 돌고 다시 멈추면서 스레드의 fiber를 모두 훑었다(`fibers_wait`).
- 측정(그룹 M개 × fiber 5개, 바퀴마다 Future 하나, ReleaseFast): 첫 그룹부터 완료하면 M=100 14ms, 200 60ms, 400 236ms다.
  마지막 그룹부터 완료하면 36ms, 349ms, 2728ms다(M의 세제곱). 앞 절의 "0.24초"는 헛깨움이 없는 순서의 값이었다.
- 검토한 세 방식:
  - 스레드 전체 + epoch 캐시(전 구현): 답은 맞지만 헛깨움이 남는다. epoch가 프로세스 전역이라 다른 VM · 워커의 완료에도
    무효화된다.
  - 소유 링크 + 자손만 확인(택함): 기다리는 쪽이 자기 하위 트리의 Future를 읽는다(pull). 동기화가 필요 없다.
  - futex식 대기 표(미룸): Future 주소를 키로 한 스레드별 대기 표를 둔다. `await`에서 멈출 때만 등록하고, 완료 때 그
    fiber와 조상만 준비 상태로 표시한다(push). (2026-11-26 넣음: 아래 "Scope 준비 큐".)
- 워커 풀의 `progressEpoch` → 확인 → `waitProgress(seen)`은 이미 (2)의 패턴이다. 대기 표가 참고한 futex의 설계는 다음과
  같다.
  - (1) 상태는 사용자 공간의 원자 값이고 경합이 없으면 커널을 부르지 않는다.
  - (2) `FUTEX_WAIT(addr, expected)`는 값이 기대와 같을 때만 잠든다. 확인과 잠들기가 원자적이라 깨움을 놓치지 않는다.
  - (3) 대기 큐는 주소를 키로 한 해시 표이고 기다리는 스레드가 있을 때만 항목이 있다.
  - (4) `FUTEX_WAKE(addr, n)`는 그 키의 대기자만 깨운다.
  - (5) 헛깨움은 허용하고 깨어난 쪽이 다시 확인한다.
  - (6) `FUTEX_CMP_REQUEUE`로 떼 깨움을 피한다.
- 대기 표를 미룬 이유: 워커 스레드와 호스트(`cl_future_complete`)의 완료가 주인 스레드의 표를 건드릴 수 없어 완료 목록과
  동기화가 필요하다. 또 `Scope.run`이 바퀴마다 자식 전부에게 `waiting()`을 묻는 동안은 바퀴 비용의 바닥이 어차피 fiber
  수다. `run`을 준비 큐로 바꿀 때 같이 해야 이득이 난다. fiber 수에 비례하는 바퀴 비용이 문제가 되면 이쪽으로 간다.
- 구현: `vmc.Fiber`에 `owner` · `owned_head` · `owned_prev` · `owned_next`를 두었다(끝에 더함). 소유자는 그 fiber를
  마지막으로 resume했거나(`FIBER_RESUME`, `zFiberSetOwner`), 멈춘 그 fiber에 `waiting()`을 마지막으로
  물은(`fiber_waiting`) fiber다. 루트 컨텍스트는 null이다.
  - `fiber_waiting`의 `await_fibers` 분기는 그 fiber의 하위 트리만 본다(`ownedFiberFutureReady`,
    `thread.nextOwnedFiber`).
  - fiber 안의 `fibers_wait`는 자기 하위 트리에서 기다리는 Future를 센다. 없으면 0(`false`)을 돌려준다. 루트는 전처럼
    스레드 전체를 본다.
  - `freeFiber`는 자기를 소유 목록에서 빼고, 자기가 소유한 fiber를 소유자 없음으로 돌린다(매달린 포인터 없음).
  - `Thread.fiber_ready_hint` · `fiber_none_ready`, `vm.futureEpoch` · `noteFutureCompleted`와 호출 넷을 지웠다.
- 트리가 유지되는 이유: 소유자를 바꾸는 쪽은 지금 도는 fiber이고, 그 fiber의 소유자 사슬은 도는
  fiber들(`prev_fiber`)이다. 바뀌는 fiber는 돌고 있지 않으므로(resume 직전, 또는 `waiting()`은 멈춘 fiber만) 사슬에
  없다.
- `waiting()`도 소유를 옮기는 이유: `Scope.run`은 기다리는 자식을 resume하지 않는다. 다른 컨텍스트에서 자식을 돌리던
  `Scope`나 `Fiber`를 넘겨받은 fiber는 resume 없이 `waiting()`만 묻고 `wait_ready`로 간다. 소유를 resume만으로 정하면,
  넘겨받은 fiber가 기다릴 것이 없다고 보고 `Scope.run`이 쉬지 않고 돈다.
- 바뀐 계약: fiber 안의 `Fiber.wait_ready()`는 "스레드의 다른 fiber"가 아니라 "자기가 돌리는 fiber"를 기다린다. 넘겨받은
  fiber를 resume도 `waiting()`도 하지 않고 `wait_ready`부터 부르면 곧바로 `false`다(전에는 기다렸다). 스케줄러 루프는 둘
  중 하나를 먼저 하므로 걸리지 않는다. 매뉴얼과 `core.cy` 문서 주석에 적었다.
- 결과: M=400이 마지막 그룹부터 완료하면 2728ms → 227ms, 첫 그룹부터 완료하면 236ms → 224ms다. 테스트
  `concurrency/fiber_wait_owner.cy`(수정 전에는 다른 그룹의 Future에 `waiting()`이 `false`가 됐다).

## Scope 준비 큐 (2026-11-26)

위 절에서 미룬 futex식 대기 표를 넣었다. 사용자가 "3가지 모두 다 진행해 봅시다"라고 정했다(기술 부채 셋 중 하나).

- 문제: 소유 링크로 헛깨움은 없앴지만 `Scope.run`은 바퀴마다 모든 자식에게 `waiting()`을 물었다. fiber N개가 Future를
  기다리고 드라이버가 바퀴마다 하나를 완료하면 N²이다(ReleaseFast, N=8000에서 1767ms).
- 대기 표(`src/fiber_wait.zig`, `Thread.waits`): `await` · `Future.wait_any`에서 멈춘 fiber를, 기다리는 Future를 키로
  등록한다(vm.c의 `AWAIT`와 `RET_FIBER_AWAIT`, `zFiberRegisterWait`). resume · 깨움 · unwind · 해제 때 뺀다. 빼기는
  fiber 자신의 목록만 읽는다. 스레드 해제 때는 Future가 먼저 풀리기 때문이다. `FutureValue`의 옛 `cont_head`에 두지 않은
  이유도 그것이다.
- 깨움(push): 같은 스레드의 완료(`@notifyFutureComplete`, `cl_future_complete` · `_error`)가 표에서 기다리는 fiber를
  꺼내 `wakeFiber`를 부른다. scope의 fiber면 준비 큐에 넣고, 그 큐를 기다리는 fiber(`@scope_wait`에서 멈춘
  `ScopeQueue.waiter`)로 올라가 같은 일을 한다. scope 밖 fiber는 `owner`가 `Fiber.wait_ready`에서 멈췄을 때만 올라간다.
- spawn 스레드의 Future: worker가 주인 스레드의 표를 건드릴 수 없다. 그래서 표에 따로 둔 목록(`Thread.shared_waits`)을
  주인이 worker pool의 progress epoch가 바뀌었을 때 확인한다(`pollShared`: 큐에서 꺼낼 때마다, 기다리기 전에는 늘).
  스레드가 없는 빌드(`single_threaded`)는 epoch가 움직이지 않아 늘 확인한다.
- `Scope`: 자식 목록과 준비 큐를 host의 `ScopeQueue`(fiber의 `scope_*` · `ready_*` 링크)로 옮겼다.
  `Thread.scope_queues`에 이어 두어, panic의 힙 해제가 `@deinit` 없이 Scope를 버려도 같이 푼다.
  - `run`은 큐에서 꺼내 resume한다. 멈추면 `@scope_park`가 기다리는 fiber는 park하고, `suspend`한 fiber는 큐 끝에 둔다.
  - 큐가 비면 `@scope_wait`를 부른다. fiber에서는 `await_fibers`로 양보하고 깨움을 기다린다. 루트는
    `Fiber.wait_ready`처럼 큐의 작업을 돌리거나 잠들거나 `CL_AWAIT`로 나간다(Future 목록은 전처럼 스레드의 fiber 순서).
  - 기다릴 것이 없으면(표가 빔) false이고, `run`은 park한 fiber를 모두 깨워 스스로 확인하게 한다.
- park의 확인: 이미 끝난 Future가 있거나 등록되지 않은 fiber는 바로 큐에 넣는다. `Future.wait_any`의 다시 멈춤이 그런
  예다. 사용자 `Fiber.wait_ready`에서 멈춘 fiber는 끝난 Future가 있어도 한 번 양보하므로 park 때 자기 하위 트리를
  본다(`ownedReady`).
- 오류: 오류를 처음 본 바퀴에 시작 순서로 모두 취소한다. park한 fiber는 큐에서 꺼내지지 않기 때문이다. 그 뒤 꺼낸
  fiber도 전처럼 먼저 취소를 시도한다(취소 뒤 시작된 fiber).
- 바뀐 것: 깨어난 fiber는 완료된 순서로 큐 끝에 선다(전에는 다음 바퀴의 시작 순서 자리). `Fiber.waiting` ·
  `Fiber.wait_ready`의 계약은 그대로다(scope를 쓰지 않는 스케줄러는 pull).
- 결과(ReleaseFast): 위 경우 N=8000은 1767ms → 6ms다. 그룹 400개 × 5의 중첩은 마지막 그룹부터든 첫 그룹부터든 221ms →
  1ms다. `suspend`만 하는 fiber 10만 개 × 10번은 96ms → 90ms다. 테스트 `concurrency/scope_ready_queue.cy` ·
  `scope_ready_spawn.cy`.

## 0.5 범위: `spawn f(args)`는 넣고 `CL_YIELD`는 뺀다 (2026-11-20)

사용자가 권고대로 정했다.

`spawn f(args)`(위 2026-11-07 결정 7의 후속).
1. `spawn`은 키워드다. 식은 `@spawn(f, {args})`로 풀린다(core의 `spawn` 함수를 `@spawn`으로 바꿈). 런타임은 그대로다.
2. 옛 꼴 `spawn(f, {a})`는 새 꼴을 알려 주는 ParseError로 둔다. 호환은 유지하지 않는다. 0.5가 깨지는 변경을 묶는 자리다.
3. 블록 꼴(`spawn:`)은 넣지 않는다. 스레드로 보내는 캡처는 Sendable 검사가 필요하고, 지금 요구가 없다. 람다는 지역
   변수에 담아 부른다.
4. 메서드는 fiber와 같이 `spawn T.m(obj)`만 받는다. borrow 매개변수는 진입 식에서 오류로 알린다.
5. `spawn` · `fiber`는 첫 호출까지만 받는다(JS의 `new`와 같다). `spawn f(x).await()`가 흔한 꼴이라서다. 이 때문에
   `fiber get()(x)`처럼 호출 결과를 진입점으로 쓰는 꼴은 없어졌다(쓰는 곳 없음).

`CL_YIELD`(루트 맥락의 `suspend`를 호스트로 돌려주기).
1. 넣지 않는다. 요구하는 임베딩 사용자가 없다(tars-agent의 요구는 `CL_AWAIT`로 끝남). 호스트 함수가 미완료 Future를
   돌려주고 다음 틱에 완료하는 방식으로 같은 효과를 낼 수 있다. 나중에 넣어도 결과 코드 추가라 호환을 깨지 않는다.
2. 다른 언어: Lua는 루트 yield가 오류이고, 호스트가 `lua_newthread`에서 돌려 `LUA_YIELD`로 받는다. Squirrel은
   `suspend()`가 VM을 호스트로 돌려준다(`sq_wakeupvm`). Ruby · Python · Kotlin은 오류다. 지금 우리의 no-op은 어느 쪽도
   아니지만 바꿀 이유가 생길 때까지 둔다.
