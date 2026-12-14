# 미리 컴파일한 바이트코드 (컴파일 타임과 런타임 분리)

작성일 2026-12-11. 상태: [검토] 검토만 함. 사용자 결정(2026-12-11): "검토했다는 정도의 기록만 남기고 나중에 다시 논의".

## 질문

Java처럼 미리 컴파일해 두고 실행만 하는 바이너리를 만들면 성능이 나아지는가.

## 검토 결과

- 줄어드는 것은 시작(컴파일) 시간뿐이다. 같은 바이트코드를 같은 VM이 돌리므로 실행 중인 루프는 그대로다. Java의 속도는
  `.class`보다 JIT에서 온다. 가까운 비교 대상은 Python `.pyc` 캐시, `luac`, `deno compile` · `bun build --compile`이다.
- 이득 규모(`project_startup_compile_cost.md`, M1 Max ReleaseSafe): `print(1)` 6.9 ms 중 컴파일 약 4 ms, `use os` +
  `print(1)` 9.8 ms 중 약 7 ms, `cyber compile port_scanner.cy` 22 ms. 짧게 도는 스크립트를 여러 번 부를 때 크다.
- 분리의 더 큰 이점은 빌드 때만 무거운 최적화(죽은 코드 · 도달하지 않는 함수 제거, mov 사슬 합치기 등)를 돌릴 수 있다는 것.
  지금은 시작 비용 때문에 상수 접기(`sema_expr.fold_const_int`), 인라인(`project_bc_inline.md`), 레지스터 필드
  (`project_bc_register_fields.md`) 같은 국소 최적화만 한다.

## 걸림돌

1. 바이트코드에 절대 주소가 있다: `call_host`의 호스트 함수 포인터, 문자열 상수 포인터(`bc_emit.pushConstString`), 전역 주소,
   호출 대상 pc. 저장하려면 재배치가 필요하다. `Chunk.relocations` · `rt_relocations`(`bc_gen.zig`의 static relocation)를
   넓히는 길.
2. 바이트코드 밖의 상태도 함께 저장해야 한다: 타입 테이블, vtable, 컴파일 타임 힙 값(`const` 집합체), 이름으로 찾는 hook
   (`@destruct[T]` 등), 스택 트레이스용 줄 정보와 `inline_sites`.
3. 안전: 빌림 검사 · `deny_ffi` · `deny_raw_ptrs`는 sema가 강제한다. 바이트코드를 읽으면 이를 건너뛴다. Java 같은 verifier가
   없으므로 배포 형식으로 열지 않고, 우리가 만든 것만 해시로 확인해 읽는다.
4. 무효화 키: 소스와 `use`한 모듈 전체의 해시, cyber 버전, 컴파일 설정(`deny_*` 등).
5. REPL · `meta.load` · 임베딩 eval은 런타임 컴파일이 필요하므로 컴파일러는 실행 파일에 남는다. 분리라기보다 건너뛰기다.

## 다시 논의할 때의 후보 순서

1. core · std의 파싱 · sema 결과를 빌드 때 실행 파일에 굽는다(`project_startup_compile_cost.md` 후보 5). 사용자 입력이
   아니라 무효화 · 안전 문제가 거의 없고 걸림돌 1 · 2를 여기서 푼다.
2. 사용자 스크립트의 투명한 캐시(`.pyc` 방식).
3. `cyber build app.cy -o app`: VM + 바이트코드 단일 실행 파일. 성능보다 배포 가치.
4. 빌드 때만 도는 최적화 단계(`-O`).

2026-12-14 덧붙임: 중간 IR 계획(`project_mid_ir.md`, `docs/specs/2026-12-14-mid-ir-plan.md` 5단계)이 캐시 단위로 절대 주소가
있는 바이트코드 대신 MIR을 쓰는 안을 함께 비교한다. 4번의 최적화도 그 계획의 2단계 패스와 같은 자리다.
