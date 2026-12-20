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

### 동시성

- 프레임이 새 fiber 스택(512바이트)보다 큰 함수를 fiber 진입 함수로 쓰면(큰 구조체 인자 등) 첫 `resume`이나 프로그램 끝의
  취소에서 VM이 'attempt to use null value'로 죽었다(N-100). 스택을 키울 때 fiber의 뿌리 프레임을 메인 프레임처럼 다뤄 프레임
  시작을 몰랐다. 이제 진입에서 스택이 자란다.
