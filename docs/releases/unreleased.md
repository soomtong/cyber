# 0.5.12 이후 변경 (미릴리스)

0.5.12(2026-12-19) 뒤 master에 들어간 변경을 커밋 순으로 모은다. 다음 릴리스 노트와 `docs/docs.md` 매뉴얼 갱신의 원본이다.
사용자에게 보이는 동작이 바뀌는 커밋은 여기에 바로 적고, 언어 규칙이면 `docs/docs.md`에도 같이 적는다.
전체 발견 이슈 표는 `docs/study/10-findings-register.md`, 컴파일러 한계의 결정은 `docs/decisions/project_compiler_limits.md`.

### 코드 생성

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
  spawn fp(x)`, `s.start(f, ..)`) 막히지 않고 여전히 위험하다(함수 값 호출 일반의 열린 결함 N-77 · N-108).
- `?int`를 돌려주는 몸체는 끝에서 'write after free'(C 연결 코드를 만들며 옮겨진 심볼 표 항목에 씀, N-115), `!int`를 돌려주는
  몸체는 컴파일러 panic 'Missing csym: error'(N-116)였다. 이제 둘 다 돈다.
- 여러 스레드가 extern 함수 포인터를 함께 얻으면(`var cb Callback = add`를 `spawn`한 스레드들에서) 가끔 영영 멈췄다(N-112).
  VM의 읽기 · 쓰기 락이 경쟁에서 진 뒤 옛 값으로만 다시 시도했다.

### 클로저 · 메모리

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

### 동시성

- 프레임이 새 fiber 스택(512바이트)보다 큰 함수를 fiber 진입 함수로 쓰면(큰 구조체 인자 등) 첫 `resume`이나 프로그램 끝의
  취소에서 VM이 'attempt to use null value'로 죽었다(N-100). 스택을 키울 때 fiber의 뿌리 프레임을 메인 프레임처럼 다뤄 프레임
  시작을 몰랐다. 이제 진입에서 스택이 자란다.
- `spawn`의 인자나 결과가 새 스레드의 첫 스택(511칸)보다 크면(`[3000]int` 필드의 구조체) 스택 끝을 넘겨 써 crash였다(N-114).
  이제 인자를 옮기기 전에 스택을 키운다.
