# 0.5.12 이후 변경 (미릴리스)

0.5.12(2026-12-19) 뒤 master에 들어간 변경을 커밋 순으로 모은다. 다음 릴리스 노트와 `docs/docs.md` 매뉴얼 갱신의 원본이다.
사용자에게 보이는 동작이 바뀌는 커밋은 여기에 바로 적고, 언어 규칙이면 `docs/docs.md`에도 같이 적는다.
전체 발견 이슈 표는 `docs/study/10-findings-register.md`, 컴파일러 한계의 결정은 `docs/decisions/project_compiler_limits.md`.

### 표준 라이브러리

- 부호 있는 정수(`int`, `i32`, `i16`, `i8`)에 `checked_div`와 `checked_rem`(`?Self`)이 늘었다. `/` · `%`가 panic하는
  자리에서 `none`을 준다: 나누는 수가 0일 때, `checked_div`는 `int.min / -1`에서도. `int.min.checked_rem(-1)`은 `%`처럼 `0`이다
  (`docs/decisions/project_int_overflow.md` 결정 4). 예제 `typed_errors.cy`의 `eval`은 `int.min / -1`에서 panic할 수 있던 것을
  `.Overflow`로 돌려주고, `monads.cy`의 `safe_div`는 `checked_div`로 바꿨다.

### 연산자

- `==` 메서드가 `bool`이 아닌 값(원소별 마스크 `[]bool` 등)을 돌려주는 타입에 `a != b`를 쓰면 'Internal error: the code
  generator does not cover `unary_op`' 컴파일 오류였다. `!=`가 그 결과에 `bool` 부정을 씌웠고, 사용자가 선언한 `` `!=` ``
  메서드는 연산자 이름이 잡히지 않아 쓰이지 않았다. 이제 타입에 `` `!=` `` 메서드가 있으면 `a != b`가 그것을 부르고, 없을 때
  `==`가 `bool`이 아니면 '`!=` negates `==`, which returns `[]bool` here, not `bool`. Declare a `!=` method for the type of the
  left operand.' 오류다. `==`가 `bool`인 타입은 전처럼 `!=`가 그 부정이다.
- 깨지는 변경: `bool`을 돌려주는 `` `!=` `` 메서드 선언은 컴파일 오류다: '`!=` is the negation of `==` when `==` returns `bool`.
  Declare `!=` only for an `==` that returns another type.'. 전에는 선언해도 쓰이지 않았고, 쓰였다면 `==`와 어긋날 수 있었다.
  `` `!=` ``를 선언한 타입은 모든 `a != b`가 그것을 부른다. 마스크를 돌려주는 `==` 오버로드마다 `!=`를 두고, `bool`을 돌려주는
  `==` 오버로드는 `!(a == 1)`로 부정한다. 복사할 수 없는 타입의 `!=`는 다른 비교 연산자처럼 빌림으로 받아야 하고, 오른쪽
  피연산자가 없는 `!=` 선언은 컴파일 오류다.

- 사용자 타입의 다중 인덱스에 범위를 섞을 수 있다: `g[0..2, 1]`은 `@index(0..2, 1)`을 부르고 범위는 `Range` 값이다
  (`@set_index` · `@index_addr`도 같다). 이 자리의 범위는 시작이나 끝을 뺄 수 있다: 시작이 없으면 `0`, 끝이 없으면 `int.max`라
  `g[.., 1]`은 `0..int.max`를 넘긴다. 새 `Range.within(n)`이 `int.max` 끝을 `n`으로 바꾸고, `n`을 넘는 범위는 슬라이스처럼
  'Out of bounds index: ...'로 panic한다. 슬라이스 · 배열 · span · 문자열 · 포인터는 전처럼 범위를 홀로만 받는다('A range is the
  only index of a slice ...'). `Range` 오버로드가 없는 타입은 'An index must be `int`, got `Range`.', 줄어드는 범위는 'A
  decreasing range can not be an index.'. `g[f()..h(), 1] += v`는 범위 끝을 한 번만 평가한다. 범위 하나뿐인 대입
  `t[1..] = v`도 열린 끝을 채운 `Range`로 `@set_index`를 부른다(읽기 `t[1..]`는 전처럼 `@slice`). `Map` 등 `@slice`가 없는 core
  타입은 슬라이스 문구 대신 자기 인덱스 오류를 낸다. 컴파일 타임 평가는 범위 인덱스를 받지 않는다.

### 코드 생성

- 리스트 · 맵 · Set 리터럴의 원소가 65535바이트를 넘으면(정수 8191개, 문자열 2730개, `Map[str, int]` 쌍 2047개 넘게) 'The
  literal has N elements. A literal can hold at most M elements ...' 컴파일 오류였다. 이제 넘는 원소는 힙의 리스트에 차례로
  넣는다. 상수 원소는 32개씩 프레임의 벡터에서 한 번에 복사하고(정수 10만 개 리터럴 ReleaseFast 0.04초), 호출이 든 원소는 하나씩
  넣어 숨은 지역을 원소마다 끝낸다. 원소마다 호출이 있는 수만 개 리터럴은 같은 일을 문장으로 쓴 만큼 컴파일이 느리고, 루프
  본문 안의 큰 리터럴은 분기 한도('Function body too large...')에 걸린다. 한도가 남는 경우: 지역에 담는 span 리터럴(`sp := [&]int{...}`, 'A span literal kept in a
  local holds its elements in the function frame ...')과 복사할 수 없는 원소의 리터럴(`Array[Array[int]]{...}`). 함께: Debug
  빌드의 레지스터 검사(`checkLiveRegs`)가 살아 있는 지역 쌍을 모두 견주던 것을 정렬로 줄여, 큰 리터럴의 Debug 컴파일이 34초에서
  4초로 줄었다.
  - 그대로인 것: 한도 아래 리터럴에서 원소마다 호출이 있으면 약 250개부터 'Too many local variables...'(원소를 숨은 지역에
    붙잡는다). 원소가 65535바이트를 넘는 리터럴은 이 한도에 걸리지 않는다.
- 산술 · 비트 연산자 체인(`a + b + c ...`)이 연산자마다 중첩 한 단으로 세어 257항부터 'The code nests too deeply...'
  오류였다. 이제 sema와 MIR 낮추기가 체인을 반복으로 다뤄 파서 한도(약 990항)까지 컴파일하고, 스택도 더 쓰지 않는다. 호출이 드는 연산자(`str`의 `+`, 연산자
  메서드)의 체인은 연산자마다 숨은 지역을 두어 전처럼 약 250항부터 'Too many local variables...'다. `and` · `or` 체인과
  메서드 체인(`s.trim().lower()`)은 그대로 고리마다 한 단이다.
- 옛 코드 생성 경로(트리 IR에서 바로 바이트코드, `src/bc_gen.zig`)를 지웠다. 소스 빌드의 `-Dmir` 옵션이 없어졌고(`-Dmir=false`를
  주면 빌드가 모르는 옵션으로 실패), 모든 함수가 MIR을 거친다. 전에는 MIR이 못 내리는 함수가 조용히 옛 경로로 갔지만 이제는
  'Internal error: the code generator does not cover ...' 컴파일 오류다(컴파일러 결함이니 보고해 달라). 레지스터 배정을 모두
  시도해도 넘치는 함수 프레임은 전과 같은 'The function's locals and temporaries are too large...' 오류다
  (`docs/decisions/project_mid_ir.md`).
- 위 변경 뒤 한 문장에 큰 호출 결과의 필드를 여럿 읽으면(`mk(0).x + mk(1).x + ...`, `Big`이 `[8000]int`를 가짐) 'too large'
  오류였다(N-117). 옛 경로는 컴파일했다. 이제 호출 결과에서 스칼라 필드를 바로 읽으면 그 자리에서 결과를 끝낸다(`.?.x`,
  메서드 호출, 원소 읽기는 0.5.12처럼 여전히 오류).

### FFI

- 몸체가 있는 `#[extern]` 함수(C가 콜백으로 부르는 Cyber 함수)를 Cyber에서 직접 부르면 C 진입점을 VM 호스트 함수처럼 불러
  메시지 없는 'error: EvalError'나 crash, 몸체에 루프가 있으면 멈춤이 났다(N-104). 이제 직접 호출은 VM에서 몸체를 바로
  부른다. 반환이 없는 몸체는 C 연결 코드가 깨져 'Failed to compile c source.' panic이 났다(N-105). 이제 컴파일된다.
- `#[extern]` 함수를 `spawn` · `fiber`의 진입점으로 쓰면(`spawn c_func(x)`) 'integer does not fit in destination type' panic이
  났다(N-106). 이제 C 함수를 그 스레드 · fiber에서 부른다.
- `spawn ... .await()` 뒤 C 콜백이 대부분 실행에서 segfault했다(N-107). `await`가 spawn 작업을 기다리는 스레드에서 직접 돌린
  뒤 현재 스레드 표시를 되돌리지 않았다.
  이제 eval이 끝나면 표시가 비므로, C가 eval 밖에서(보관한 포인터로 나중에) 몸체 있는 extern을 부르면 'expected existing
  thread.' panic이다. 전에는 남은 표시로 우연히 돌았다.
- 깨지는 변경: 몸체 있는 `#[extern]` 함수를 `spawn` · `fiber`의 진입점으로 쓰면 컴파일 오류다: 'An extern function with a body can
  not be the entry of `spawn`. ...'(N-113). N-106 뒤로 그 몸체가 호스트 호출 안에서 돌아, 깊은 재귀는 segfault, `suspend`와 panic은
  crash였다. 몸체를 부르는 함수를 진입점으로 쓴다. 몸체 없는 C 함수는 전처럼 진입점이 된다. 함수 값으로 넘기면(`fp := f;
  spawn fp(x)`, `s.start(f, ..)`) 막히지 않는다. 그 몸체는 아래 N-77 · N-108 수정 뒤의 C 콜백과 같이 돈다.
- `?int`를 돌려주는 몸체는 끝에서 'write after free'(C 연결 코드를 만들며 옮겨진 심볼 표 항목에 씀, N-115), `!int`를 돌려주는
  몸체는 컴파일러 panic 'Missing csym: error'(N-116)였다. 이제 둘 다 돈다.
- 여러 스레드가 extern 함수 포인터를 함께 얻으면(`var cb Callback = add`를 `spawn`한 스레드들에서) 가끔 영영 멈췄다(N-112).
  VM의 읽기 · 쓰기 락이 경쟁에서 진 뒤 옛 값으로만 다시 시도했다.
- C 콜백(C가 부른 몸체 있는 extern 함수) 안에서 VM 스택이 자라면(깊은 재귀) 'write after free' · 'incorrect alignment' ·
  segfault로 죽었다(N-77). 스택이 옮겨진 뒤 VM 루프, 결과를 쓰는 C 연결 코드, 프레임 사슬 걷기가 옛 스택을 읽었다. 이제
  콜백 안에서도 스택이 자란다. 함수 값 호출(`fp := f; fp(x)`), 콜백을 `Ptr[void]`로 넘기는 extern(미리 만든 trampoline)도
  같다. 스택이 옮겨지므로 C가 콜백을 가로질러 VM 지역의 포인터(`*xs[1]`)를 쥐고 있으면 해제된 메모리를 가리킨다(제약).
  스택 한도에서 콜백 진입이 넘치면 C 함수를 부른 자리의 'Stack overflow.' panic이다.
- C 콜백 안의 panic이 trace를 기록하다 'integer overflow'로 죽었다(N-108). 이제 panic 보고(C 함수는 trace의 `<host>` 줄)를
  찍고 종료 코드 1로 끝난다. C 프레임을 되감을 수 없어 eval의 오류로 돌아가지는 않는다(임베딩 호스트도 프로세스가 끝남).
  콜백 안의 `suspend`도 'Cannot suspend across a host call.' panic으로 같다. fiber 안의 콜백이면 trace가 fiber 프레임을 잃던
  것도 고쳤다. extern 함수 포인터 값(`tc := test_callback; tc(...)`)을 거친 콜백 안에서 trace를 만들면 'attempt to use null
  value'로 죽던 것도 고쳤다.
- C 콜백 안에서 eval이 멈추면(`cl_vm_interrupt`, fuel 한도, 메인 스레드의 panic이 멈추는 spawn 스레드) '`host_call_func`:
  error.Interrupted.'로 프로세스가 죽었다. 이제 콜백은 C에 0을 돌려주고(C는 그 값으로 계속 돈다), C 함수가 돌아오면 결과를
  쓰기 전에 eval이 멈춘다(`CL_ERROR_INTERRUPT`, C 함수의 함수 값으로 불렀으면 다음 검사점에서). 콜백 안에서 resume한 fiber가
  돌던 중이어도 된다. 메인의 panic 보고도 사라지지 않는다.

### 타입

- 깨지는 변경: 크기가 없는 타입을 값 자리에 쓰면 선언에서 컴파일 오류다(N-101 · N-102). `fn f(s Dyn[Shape])`와 `fn f(n int) ->
  Shape`는 컴파일러가 'TODO: Dyn' 등으로 panic했고, `fn f(x Any)`는 `f(3)`로 부를 때 panic했다. 이제 'The type `Dyn[Shape]` has no
  size. It can not be the type of a parameter. Use a reference `^Dyn[Shape]` or a borrow `&Dyn[Shape]`.', '`Any` is not the type of a
  value. ...', 'The trait `Shape` is not the type of a value. ...'다. 반환 타입, 지역 · 전역 변수, lambda, `fn(...)` 타입, 역참조에서도
  같고, 부르지 않는 함수도 검사한다. `Any`는 필드 · 옵션 · 벡터 · case payload로도 못 쓴다. trait를 이름 있는 함수의 파라미터
  타입으로 쓰는 것(`fn less(a Shape, b Shape)`)은 전처럼 generic 함수다.

- 고침(N-129): `fn f(x Generator[int])`처럼 함수 타입이 아닌 인자를 주면 컴파일러가 panic했고, `Func[int]` · `OpaqueFunc[int]`는
  문구 없이 'error: EvalError'만 냈다. 이제 '`Generator` takes a function type, such as `Generator[fn() -> int]`. Found `int`.'다.
- 고침(N-130): 이름이 아닌 타입을 수신자로 쓴 메서드(`fn (&Dyn[Shape]) foo()`, `fn (&Box[int]) foo()`, `fn (&[]int) foo()`)의
  오류가 'TODO'뿐이었다. 이제 이유와 대안을 말한다. `Set[Any]` · `Map[str, Any]`의 'Error: FoundDependentType'도 `Any` 오류로
  바뀌었다.
- 고침: 매뉴얼에 있던 포인터 수신자 `fn (Ptr[Node]) inc(n int)`가 같은 'TODO' 오류로 거부되던 것이 동작한다.

- 고침(N-103): 값이 필요한 자리에 `never` 식(`panic('x')`, `os.exit(1)`)을 쓰면 '`@eq`' 인자 오류, 'Unsupported: never',
  'unsupported', 'Internal error: ...'처럼 내부 문구가 나왔다. 이제 연산자는 'This operand of `+` has the type `never`, which
  has no value. Write an expression that does not return as a statement of its own.', 변환은 'Can not convert `never` to `int`.', `var x never =
  undef`는 '`undef` can not have the type `never`, which has no value.'다. `cunion` 필드가 있는 구조체의 `==`는 'Unsupported: U'
  대신 '`U` has no `==` operator.'다.
- 고침(N-131): 세션(`persist_main`, REPL)에서 `fn f(x Set[Any])`처럼 템플릿을 펼치다 실패한 입력 다음에는 관계없는 유효한
  입력도 한 번 'The template could not be expanded with these arguments because of an earlier error.'로 실패했다.

- 깨지는 변경(N-132): `Any` · trait · `Dyn[T]`를 core 컨테이너의 타입 인자로 쓰면(`[]Any`, `Map[str, Shape]`, `[&]Dyn[Shape]`,
  `Set` · `Array` · `Future` 등) 선언에서 컴파일 오류다: '`Any` is not the type of a value. It can not be held by `Map[str, Any]`.
  ...'. `Any` · trait은 `^T` · `&T` · `Ptr[T]`로도 못 쓴다('It can not be the target of a reference. Use a reference `^Dyn[Shape]`
  ...'). 전에는 부르지 않는 함수나 필드에서 통과했고, 맞는 값이 없는데도 쓰는 자리에서야 'Expected argument `^Shape`, found
  `^Sq` ...' 같은 오류가 났으며 `[]Shape{Sq{w=1}}`는 컴파일러가 'TODO: .generic_trait size'로 panic했다. `^Dyn[Shape]`와
  `[]^Dyn[Shape]`는 그대로다. trait 선언 안의 `&Self` · `[]Self`도 오류다(`Self`가 trait 자신이라 어떤 타입도 구현할 수 없었다). `&Dyn[Shape]`를 쓴다.

### 클로저 · 메모리

- 클로저를 함수 포인터 타입(`fn(int) -> int`) 자리에 넘기거나 담을 때 나는 오류가 원인과 고칠 방법을 알려 준다. 람다라면
  캡처한 지역의 이름을 대고(pinned closure는 그렇게 만든 빌림이나 `OpaqueFunc`을), 자리에 맞는 타입을 제안한다: 'Expected type
  `fn(int) -> int`, got `Func[fn(int) -> int]`. The lambda captures `n`, so it is a closure, which `fn(int) -> int` can not
  hold. Use the type `Func[fn(int) -> int]` to hold it.'. 매개변수에는 `Func[...]`나 `&OpaqueFunc[...]`, 템플릿 매개변수
  `fn(T) -> %U`에는 `&OpaqueFunc[fn(T) -> %U]`, `Func` 자리의 pinned closure에는 `&OpaqueFunc` 매개변수나 값 · `^T` 캡처를
  제안한다. 대입 · 반환 · 필드 · 리스트 원소 · `as` 캐스트에는 전에 설명이 없었고, 호출에는 캡처를 짚지 않는 일반 문구('A
  closure is passed to a `Func[fn(...)]` or a `&OpaqueFunc[fn(...)]` parameter.')만 있었다.

- `Func` 파라미터나 지역을 직접 캡처한 람다가 pinned closure(`OpaqueFunc`)가 되어 함수 밖으로 돌려줄 수 없었다:
  `fn compose(f, g F) -> F: return |x| g(f(x))`가 'Expected type `Func[...]`, got `OpaqueFunc[...]`.'(N-110). 같은 값을 구조체에
  담아 캡처하면 `Func`였다. 이제 `Func` 캡처는 `^T` 캡처처럼 참조를 잡고, 람다는 `Func`다. `OpaqueFunc` 캡처는 그대로 pinned다.
- `^`로 올린 `Func`(`g := ^p`)가 풀리지 않아 끝에서 'Reference cycle: ... `Func` x1.' panic이 났다(N-109). 지역 · 필드 · 리스트 ·
  `Map` · 옵션 · 캡처 어디에 두어도 같았다. 이제 상자가 풀릴 때 안의 `Func`도 풀린다. 그런 상자를 담은 `Object`의
  `type()`은 `type.id(^F)`다(`downcast(^F)`는 전처럼 된다).
- 람다가 잡은 참조의 필드를 독점 빌림하면(`wr(&&p.x)`, `p ^P`) 'Expected parent local.'이었다(N-119). `&&p.*.x`는 됐다. 이제
  둘 다 된다. 전역 `^P`의 `&&G.x`도 같다.
- `Func` 파라미터를 받는 `generator fn`이 끝날 때 함수 객체를 두 번 풀었다: 지역 `Func`를 넘기면 'double free', 람다를 바로
  넘기면(`g(|x| x + 1)`) 'Segmentation fault at address 0x0'(N-111, 0.5.12도 같음). 호출자는 `Func`를 빌려주는데 제너레이터는
  `^T` 파라미터만 붙잡았다. 이제 `Func`도 붙잡는다.
- 호스트가 eval을 멈추면(`cl_vm_interrupt`) 가끔 Bus error로 죽거나 멈췄다(N-121). 슬라이스 버퍼와 문자열 버퍼를 만들 때
  메모리를 잡는 호스트 호출과 길이를 쓰는 문장이 따로였는데, VM은 호스트 호출 직후에도 멈출 수 있다. 그 사이에 멈추면 정지가
  힙을 비우면서 정의되지 않은 길이만큼 버퍼를 해제했다. 이제 할당이 길이를 함께 쓴다.
- 정리가 필요한 타입의 변수를 `undef`로 선언하고 값을 대입하면(`var s str = undef`, `s = ...`), 대입이 정의되지 않은 옛 값을
  해제해 'attempt to use null value' panic이나 crash가 났다(N-120). 이제 그런 변수는 첫 대입 전까지 값이 없다. 첫 대입은 아무것도
  해제하지 않고, 값을 받지 못한 변수는 블록 끝에서 해제하지 않는다. 깨지는 변경이 둘 있다. 값이 생기기 전에 읽으면
  '`s` has no value yet: it was declared with `undef` at 2:17. Assign it a value first.' 오류다. 또 첫 대입은 선언한 블록에서
  해야 한다(갈래나 반복문 안에서 하면 'Cannot assign to `s` here: it has no value yet ...'). 두 꼴 모두 전에는 crash했다.
  `int`처럼 정리가 없는 타입은 그대로다. 스크립트에서 주소를 잡는 것(`*s`)도 읽기로 보아 오류다. 내장 모듈의 제자리
  쓰기(`@memcpy(as *res, ...)`)만 주소를 잡는 순간 값이 있는 것으로 본다. REPL 최상위에서는 그런 변수를 `undef`로 선언할 수
  없다.
- 정리가 필요한 원소를 가진 partial vector를 복사하면(`q := pv`, `pv [..3]str`) 'Unsupported: [..3]str' panic이 났다. 이제
  길이까지의 원소를 하나씩 복사한다.
- partial vector를 찍으면(`print(pv)`, `'%{pv}'`, `dump(pv)`) 원소 대신 타입 이름 `[..3]str`만 나왔다. 이제 `[N]T`처럼 길이까지의
  원소를 찍는다(`{'a', 'b'}`). 또 `pv << x`는 원소를 두 번, `pv.append(x)`는 한 번 복사했다. 이제 값을 그대로 옮긴다(변수를
  넘기면 인자로 넘길 때의 복사 한 번).
- 슬라이스의 사본 · 범위 · 인자가 원소 버퍼를 나눠 가질 때(`ys := xs`, `v := xs[0..1]`, `f(xs)`), 한 이름으로 원소를 바꾸면
  다른 이름으로 빌린 자리가 해제됐다(`t := &xs[0][0]; v := xs[0..1]; v[0] = {...}; print(t.*)`가 해제된 메모리를 읽음, N-61 ·
  N-56). 빌림 검사기는 이름 단위라 못 봤다. 이제 관리형 원소 슬라이스의 원소 빌림을 지역에 담거나 `for xs |&x|` · `|&&x|`로
  돌면 그 슬라이스와 그것을 담은 바깥 슬라이스들이 보는 원소를 실행 시간 표에 적는다. 원소 쓰기(`ys[0] = v`, 원소 안의 필드
  쓰기)와 원소를 `&&` 인자로 넘기는 호출(`ys[0].reset()`)이 겹치면 'Cannot change `v[0]` while a local borrows `xs[0][0]`,
  which shares its memory: ...' panic이다. 맵 값의 슬라이스도 상수 키면 표시한다(`&m['k'][0][0]`).
  - 검사는 원소 하나가 아니라 슬라이스가 보는 원소 전체 단위라, 사본의 다른 원소를 써도 panic이다(같은 이름의 다른 원소 쓰기가
    컴파일 오류인 것과 같다). `&&` 호출은 메서드가 관리형 값을 바꾸지 않아도 panic이다. 정렬 · 뒤집기 · 크기 변경 · 변수 통째
    대입은 원소를 해제하지 않아 그대로 된다.
  - 새 컴파일 오류: 빌림을 지역에 담는 문장이 그 인덱스 지역도 바꾸면(`t, i = &rows[i][0][0], 1`) '`rows[i][0][0]` keeps a
    borrow into the elements of a list at an index that the same statement changes, ...'.
  - 비용(ReleaseFast 마이크로 벤치): 관리형 원소 쓰기와 원소를 `&&`로 넘기는 호출마다 검사 하나(호출당 약 5 ns), 원소 빌림을
    지역에 담을 때마다 표시(반복당 약 25 ns), `for xs |&x|` 루프를 시작할 때마다 표시(루프당 약 25 ns).
  - 함께 바뀐 문구: 루프가 `&&`로 표시한 자리의 빌림은 'Cannot borrow ... while a call or a loop up the stack borrows ...
    exclusively, ...'(전에는 'a call up the stack'). 남은 구멍은 `docs.md` Slices 절 끝에 적었다.

- 대입의 우변이 받는 쪽 객체나 리스트를 바꾸면 해제된 메모리에 썼다(N-79): `R.v = f()`(`f`가 `^T` 전역 `R`을 바꿈),
  `a.n.?.v = f(b)`, `R.xs[0] = f()`, 지역 리스트의 `xs[0].v = grow(&&xs)`, `M['a'].v = f()`. 이제 대입은 인덱스와 키, 우변, 받는 자리
  순서로 계산하고 값은 새 객체에 쓴다. builtin 호출이 참조를 거친 자리를 빌리고 뒤 인자가 그 참조를 바꾸는 꼴(`R.s + f()`,
  `p.xs.contains(f(&&p))`)도 해제된 메모리를 읽었다. 이제 인자를 먼저 계산하고 새 객체를 읽는다.
  - `.?` 아래의 자리도 같다: `R.l[0].o.?.xs << f()`가 해제된 리스트에 넣던 것, `&&self` 메서드의 `self.o.?.s = v`가 'Cannot change
    `self.o.?.s` while a call or a loop up the stack borrows ...'로 잘못 panic하던 것을 고쳤다.
  - `.?`를 지나는 복합 대입이 인덱스 호출을 두 번 돌던 것(N-73, `xs[f()].o.?.n += 1`)과, 문자열 키를 계산하는 맵 원소의 복합 대입
    (`m[key()].ys[0] += 1`)이 키를 누수하던 것도 고쳤다.
  - 깨지는 변경: 관리형 값의 대입 `xs[i()].s = f()`는 `f`를 먼저 불렀다. 이제 `i`가 먼저다(관리형이 아닌 값과 같다).
    전역에서 닿는 raw 포인터(`H.p.x = f()`)도 `f` 뒤에 읽는다.
- 깨지는 변경: `^T` 뒤의 리스트를 빌림으로 도는 루프의 캡처(`for p.* |&x|`)나 그 일부를 루프 앞에 선언한 지역에 담으면 컴파일
  오류다(N-57): '`prev` would keep a borrow of a loop capture past the loop, which checks the place behind a reference only while
  the loop runs. ...'. 루프 뒤 다른 참조로 리스트를 바꾸면(`q.* = {}`) 해제된 메모리를 읽었다. 루프 앞에서 `l := &p.*`로 빌려
  `for l |&x|:`로 돌면 마지막 사용까지 검사한다. 그런 캡처를 람다가 잡는 것과, 중첩 루프의 안쪽 캡처(`for h.xs |&x|`)를 담는 것도 오류다. `&self`의 리스트나 지역 리스트는 그대로다.

### 제어 흐름

- `for xs |&&x|:`가 원소를 독점 빌림(`&&T`)으로 받아 제자리에서 고친다(N-123): `for dirs |&&d|: d.path = d.path[6..]`. 색인과
  함께 `|i, &&x|`도 된다. `for 0..xs.len() |i|:`에 `x := &&xs[i]`를 붙인 것과 같아서, 반복 대상은 변수나 그 필드 경로여야
  한다(그 밖은 파싱 오류). 리스트 · 벡터 · span만 되고(맵 · 반복자는 컴파일 오류), 전역 리스트는 색인으로 고친다. 원소는 본문
  끝까지 빌려 있어 본문이 리스트를 바꾸거나 다시 돌 수 없다. 깨지는 변경: 리스트 · 벡터를 도는 복사 캡처의 필드 대입(`for dirs |d|: d.path = 'x'`, `d.n += 1`)은
  복사본만 바꾸고 조용히 지나갔는데, 이제 컴파일 오류 '`d` is a copy of the element, and this changes only the copy. Write
  `|&&d|` to change the elements in place, or assign the copy to a new variable.'다. 값 벡터 필드의 원소(`d.v[0] = 1`)도
  같다. 캡처 전체 대입(그 뒤의 필드 대입 포함), 새 변수로 복사한 뒤의 대입, 참조 필드를 거친 쓰기(`d.p.n`), 리스트 필드의 원소
  (`d.items[0]`)는 된다.
- 고침(N-63): 본문에서 지역을 선언하는 갈래 뒤에 범위 갈래(`case 2..3:`)가 오는 `switch`가 'Internal error: the code
  generator does not cover `declare_local` ...'(0.5.11은 'Expected next IR local ...')로 컴파일되지 않았다. 범위 조건이 쓰는
  숨은 지역이 그 갈래 조건이 아니라 `switch` 바깥 블록에 선언됐기 때문이다. 이제 다른 갈래 조건처럼 조건 안에서 끝난다.

- `if` 식의 첫 가지가 돌아오지 않으면(`x := if (c) panic('x') else 1`) 다른 가지의 타입을 따른다. 전에는 'Expected type `never`,
  got `int`.'로 거부했다. `else if` 사슬과 `switch` 식의 첫 `=>` 갈래(`case 0 => panic('zero')`)에서도 같다.

### 동시성

- 프레임이 새 fiber 스택(512바이트)보다 큰 함수를 fiber 진입 함수로 쓰면(큰 구조체 인자 등) 첫 `resume`이나 프로그램 끝의
  취소에서 VM이 'attempt to use null value'로 죽었다(N-100). 스택을 키울 때 fiber의 뿌리 프레임을 메인 프레임처럼 다뤄 프레임
  시작을 몰랐다. 이제 진입에서 스택이 자란다.
- `spawn`의 인자나 결과가 새 스레드의 첫 스택(511칸)보다 크면(`[3000]int` 필드의 구조체) 스택 끝을 넘겨 써 crash였다(N-114).
  이제 인자를 옮기기 전에 스택을 키운다.
- `scope` 블록에 스레드를 넣는 `s.spawn(func, {args}) -> Future[T]`가 늘었다(`Scope` 값에도 같은 메서드). 스레드는 호출 때 시작해
  본문과 같이 돌고, 블록은 떠나는 모든 길(본문 끝, `return` · `break` · `continue`, 실패한 `!`, 데드라인)에서 그 스레드가 끝날
  때까지 기다린다. 버린 future도 기다린다. 진입 함수가 `E!T`의 오류를 돌려주면 scope가 fiber처럼 실패하고(블록 오류 집합에
  `E`가 더해진다), 스레드 panic은 합류 지점에서 'Spawned thread panicked: ...'다. 합류는 결과를 받지 않아 `await`가 블록 뒤에서도
  결과를 준다. 오류로 떠날 때와 데드라인(`timeout`, `cancel_after`), `abort`에서는 스레드도 fiber처럼 기다리는 자리(`await`,
  `time.sleep`, `suspend`, 중첩 `scope`)에서 취소되고(값의 `@deinit`은 돈다), 블록은 그 스레드가 끝난 뒤 떠난다. 기다리지 않고
  계산만 하는 스레드는 끝까지 돈다. 취소된 스레드의 future를 `await`하면 'The spawned thread was cancelled.' panic이다. 빌림 인자는 블록 이름에서도
  'Cannot borrow a value across threads. ...' 오류다. 감싸는 fiber 없이 스레드를 블록에 묶는 관용구가 되었다
  (`docs/decisions/project_scope_spawn.md`).
  - `Scope.active()`가 끝나지 않은 스레드도 센다. 블록 이름을 `start` · `active` 밖에서 쓸 때의 오류 문구가 `s.spawn(...)`을 더해
    'the block uses `s` other than in `s.start(...)`, `s.spawn(...)` and `s.active()`, ...'로 바뀌었다.
  - `spawn`은 키워드지만 메서드 이름과 `.` 뒤 이름으로는 쓸 수 있다(`fn (&T) spawn(...)`, `s.spawn`).
  - 예제 `tree_size.cy`: `du -d1 | sort -h`처럼 디렉터리 트리의 크기를 세며, `-split` 단계까지 하위 디렉터리마다 `s.spawn`
    스레드를 띄워 블록 안에서 합친다. `-timeout`은 `Scope.new()`의 deadline으로 스캔 전체를 취소한다. ReleaseSafe에서
    `/Library`(파일 10만 개)가 한 스레드보다 캐시가 찬 상태에서 1.32초 → 1.05초, 빈 상태에서 3.99초 → 1.04초다.
  - 스레드 안에서 다시 `s.spawn`한 깊은 트리에서 바깥 scope의 deadline · 취소가 아래 단계에 늦게 닿았다(N-122). 손자 스레드는
    제 부모가 자기 scope로 돌아와 취소를 넘겨줄 때까지 계속 돌았다. 이제 기다리는 자리마다 위쪽 scope의 취소도 본다. depth 12
    트리에서 50 ms deadline이 1.66초 뒤가 아니라 0.11초에 끝난다. 취소는 아래 전체에 한 번에 걸리므로, 취소된 스레드 안의 블록
    끝도 멈추는 자리이고, 취소 중의 `@deinit`은 그 전에 띄운 스레드를 `await`할 수 없다('The spawned thread was cancelled.').
    정리에는 그때 새로 띄운 스레드를 쓴다(취소되지 않는다).
- 고침(N-59): spawn 스레드가 panic하면 그 스레드가 만든 `os.Trap` · `Process` · `File` · `Dir` · `Watcher`가 프로그램이 끝날
  때까지 남았다. future를 `await`하지 않으면 `os.trap({.user2})`가 계속 신호를 잡아 SIGUSR2가 프로세스를 끝내지 않았고
  (`.interrupt`면 Ctrl-C가 듣지 않음), 실행 중인 명령은 멈추지 않았다. 정리는 main 스레드의 panic 때만 돌았다. 이제 스레드의
  panic이 그 스레드의 것을 바로 정리한다(신호는 전처럼 동작하고, 명령은 멈추고 회수된다). 제약: 사용자 `@send(dst)`가
  만드는 자원(다시 연 파일, `os.trap`)은 보내는 스레드의 것으로 잡힌다. 보내는 스레드가 그 뒤 panic하면 받는 쪽이 쥔 자원도
  정리되고, 받는 스레드의 panic은 그것을 정리하지 않는다. 보내는 스레드가 정상으로 끝나면(그 결과의 `@deinit`이 panic해도)
  그대로 남는다. panic 없이 순환이 `@deinit`을 막은 값의 자원은 전처럼 프로그램 끝에 정리된다. 정상으로 끝난 스레드의
  결과가 쥔 자원(`Trap`을 든 결과)도, 그 결과의 `@deinit`이 panic하면 프로그램 끝에 정리된다.
- 고침(N-60): spawn 스레드가 `trap.wait()`로 기다리는 사이 main 스레드가 panic하면, 정리가 해제한 Trap 상태를 기다리는 쪽이
  계속 읽었다(use-after-free). 이제 기다리는 동안 매번 id로 다시 찾는다.
- C API: `cl_thread_add_cleanup(t, fn, ctx)`가 늘었다. `cl_vm_add_cleanup`과 같지만 값이 스레드 `t`의 것이라, `t`가 spawn
  스레드면 그 스레드가 panic할 때도 돈다. `t`가 끝날 때 남은 것은 `cl_vm_add_cleanup`의 것처럼 남는다. 표준 모듈의
  cleanup은 모두 이것을 쓴다.
