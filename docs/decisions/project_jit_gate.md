# JIT 컴파일러: 지금은 넣지 않고 관문만 둔다

작성일 2026-12-14. 상태: [검토] 구현은 시작하지 않았다. 2026-12-24에 준비 단계의 계획을 세웠다(아래 "2026-12-24: 준비 단계
계획"). 사용자(2026-12-14): 서버 용도에서 최적화 · JIT를 계획에 넣을 만한지 검토. 결론을 결정 문서로 남기기로 함.

## 질문

백엔드 서버 용도(`project_backend_server.md`)를 생각하면 JIT를 지금 계획에 넣어도 되는가.

## 결론

구현 항목으로는 넣지 않는다. 다시 볼 조건(관문)과 그때 지킬 설계 제약만 적어 둔다. `CL_JIT` enum 값과 `-jit` 거절 오류는
그대로 둔다(`project_direction.md` "백엔드").

## 근거

1. 서버의 병목을 재지 않았다. HTTP 서버 모듈이 없고(`project_backend_server.md` 빈 곳 1), 처리량 측정은 진행 순서 4단계다.
   API 백엔드의 시간은 대개 I/O와 네이티브 std(json · regex · 문자열 탐색)에서 쓰인다.
2. 앞의 두 용도와 부딪힌다. 스크립트 CLI와 tars-agent 임베딩은 시작 시간 · 작은 런타임 · 신뢰하지 않는 스크립트를 멈추는
   수단을 일급 지표로 둔다(`docs/study/05-vm-runtime.md` 4.13절). 서버 기능은 std로 넣고 core · VM에 비용을 얹지 않는다는
   원칙에도 JIT는 맞지 않는다.
3. 같은 이유로 두 번 실패했다. 복사-패치 JIT(2026-11-06 삭제)와 C 백엔드(0.4.19 삭제) 모두 언어 · opcode가 바뀌는 동안 손으로
   맞추는 두 번째 실행 구현이 따라가지 못했다. 1.0 전이라 이 비용이 가장 크다.
4. 정적 타입이라 이득의 원천이 좁다. 덧셈 명령에 태그 검사가 이미 없다. JIT가 줄일 것은 dispatch, 레지스터 슬롯의 메모리
   왕복, 상수 · 오프셋 박기다. 추측 특수화 · deopt가 필요 없으므로 사실상 적재 시점 AOT(baseline JIT)다.
5. 여지는 있다. fib(30) 본문 시간은 Cyber 21.3 ms, LuaJIT(JIT) 5.8 ms, LuaJIT 인터프리터 35.4 ms(`05-vm-runtime.md` 4.13절).
   계산 위주 코드에서 3 ~ 4배다. 다만 그 몫이 실제 핸들러 시간에서 얼마인지는 모른다.

## JIT가 지켜야 할 VM 불변식

| 불변식 | 지금 | JIT의 비용 |
| --- | --- | --- |
| interrupt · fuel | 역방향 `JUMP` · `CALL` · `FIBER_RESUME` 검사점(`project_vm_interrupt.md`) | 네이티브 back-edge마다 같은 검사. 빼면 tars-agent 보장이 깨진다 |
| 정수 overflow | 항상 'Integer overflow.' panic(`project_int_overflow.md`) | 연산마다 분기. 네이티브에서는 상대 비용이 커진다 |
| panic · 스택 트레이스 | pc → 줄 번호, `inline_sites`, sweep | 네이티브 주소 → 바이트코드 pc 표 |
| 스택 성장 · 포인터 보정 | 연속 스택을 옮기며 보정(`project_stack_ptr_patch.md`) | 네이티브 프레임의 포인터도 보정 대상 |
| fiber | 512 B에서 자라는 스택, 전환 | JIT 프레임이 낀 fiber의 전환 · 성장 |
| 실행 메모리 | FFI만 libtcc로 씀, `-Dselinux` 번들 | macOS `MAP_JIT`, SELinux execmem 정책을 서버 경로에서도 감당 |

## 관문

1. 서버 진행 순서 4단계 측정에 CPU 시간 분해를 더한다: 바이트코드 실행 / 네이티브 std / I/O 대기 / ARC · 할당. 같은 기계에서
   Node · Bun과 비교한다.
2. 바이트코드 실행이 크면 싼 일부터 한다: 핫 경로를 Zig 네이티브로, bc_gen(또는 중간 IR `project_mid_ir.md`) 최적화(인라인 범위,
   superinstruction), CPython 3.14식 tail-call dispatch(`musttail` · `preserve_none`) 실험.
3. 그 뒤에도 대표 서비스에서 바이트코드 실행이 CPU의 절반 이상이고 프로세스 수로 목표 지연 · 비용을 맞추지 못하면 결정
   문서를 새로 쓴다.

## 다시 볼 때의 설계 제약

- 빌드 옵션(`-Djit`), 기본 꺼짐. 임베딩 · musl · `-Dffi=false` 구성에는 들어가지 않는다.
- 위 불변식은 협상 대상이 아니다.
- 두 번째 구현을 손으로 맞추지 않는다. 후보는 둘이다. (A) 복사-패치 baseline: 스텐실을 `vm.c` 핸들러와 같은 원천에서 빌드 때
  자동 생성(CPython 3.13의 방식, `zig cc`로 clang을 쓸 수 있다). (B) 중간 IR(`project_mid_ir.md`)을 입력으로 하는 생성기.
  어느 쪽이든 opcode · IR이 늘 때 JIT가 따로 뒤처지지 않는 구조여야 한다.
- 선택지 비교(당시 검토): libtcc로 IR → C 적재 시 컴파일은 지운 C 백엔드를 되살리는 일이고, MIR · QBE · Cranelift는 의존성,
  LLVM ORC는 런타임 크기와 시작 시간 때문에 뒤로 둔다.

## 2026-12-24: 준비 단계 계획

사용자가 MIR이 들어온 것을 전제로 JIT 도입을 준비하는 계획을 세우라고 했다. 성능은 V8 정도를 목표로 하되 100% 달성을 요구하지
않는다. 이번에는 계획만 세우고 구현하지 않는다. 계획은 `docs/specs/2026-12-24-jit-plan.md`다. 앞의 결론에서 바뀐 것과 남은 것은 이렇다.

- 바뀐 것: 관문 앞의 일을 계획된 단계로 바꿨다. 0단계(측정)와 1 ~ 3단계(바이트코드, MIR 데이터 흐름 최적화, 호출과 할당의 빠른
  길)는 JIT를 하지 않아도 이득이므로 관문을 기다리지 않는다. 위 "관문" 1번의 서버 측정 대신 그 단계 뒤의 벤치와 예제
  측정으로 판단한다. 서버 모듈이 그때 있으면 함께 잰다.
- 정한 것: 후보 B(MIR 입력)를 택했다. 처음에는 값을 VM의 슬롯에 둔 채 기계어로 옮기고, 그 뒤 같은 JIT에 레지스터 배정을 더한다.
  모형에서는 앞쪽이 VM보다 3배 안팎 빨랐고, MIR 최적화와 레지스터 배정이 이득을 더했다. A(복사-패치)는 레지스터 배정으로 이어지지
  않아 예비로 둔다. 측정은 계획 문서 3절에 있다.
- 남은 것: 위 표의 VM 불변식, 빌드 옵션 뒤에 두고 기본은 끄는 것, 손으로 맞추는 두 번째 구현을 두지 않는 것. JIT 코드가 VM의
  프레임을 그대로 쓰고, 다루지 않는 일은 인터프리터로 넘기는 설계로 지킨다.
- 바이트코드 실행이 CPU의 절반 이상이어야 JIT를 시작한다는 기준은 그대로다.

## 관련

- 계획: `docs/specs/2026-12-24-jit-plan.md`

- `project_direction.md` "백엔드"(옛 JIT · C 백엔드 삭제 경위)
- `project_backend_server.md`, `project_c10k_server_todo.md`
- `project_mid_ir.md`, `docs/specs/2026-12-14-mid-ir-plan.md`
- `project_precompiled_bytecode.md`(시작 시간만 줄이는 쪽)
