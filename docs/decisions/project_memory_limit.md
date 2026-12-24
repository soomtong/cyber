# VM 메모리 한도와 `OutOfMemory` panic (2026-11-10)

상태: 구현됨. 발견 이슈 F-41의 메모리 한도 부분. C 친화 할당자 훅은 `project_c_mem_funcs.md`.

## 배경

VM의 메모리 사용에는 상한이 없었다. `Array`에 계속 `append`하는 스크립트 하나가 호스트의 메모리를 소진할 수 있고,
호스트가 할 수 있는 것은 `cl_vm_initx`에 실패하는 할당자를 넘기는 것뿐이었다. 그런데 할당 실패는 정의된 동작이 아니었다.

이것은 퍼즈로 확인했다. lib 테스트에 임시로 넣은 `ProbeAlloc`이 스크립트 하나의 eval에서 N번째 할당 한 번만 실패시킨다(N =
1..8600). 스크립트는 Array · Map · 문자열 · `^Node` 리스트를 600번 키운다. 결과는 다음과 같다.

- 5419회는 컴파일 오류(`CompileError: OutOfMemory`), 36회는 `panic: OutOfMemory`, 1506회는 성공(실패를 삼키는 지점)으로
  돌아왔다. 돌아온 것 가운데 1156회는 누수가 있었다(`errdefer` 없는 중간 할당).
- 1638회는 프로세스가 죽었다. 런타임 구간(N 7323 이상)의 `Unfreed raw buffers: 4`(638회)와 `freeHeapPages`의
  `incorrect alignment`(600회)가 대부분이다. 나머지는 컴파일 구간이고, `Unfreed raw buffers: 1`(81회),
  `deinit_func_ct_values`의 union 필드 오접근(68회), `types.createType`의 오류 경로(약 100회) 등이다.

즉 "할당자가 거부하면 VM이 오류를 돌려준다"는 모델은 컴파일러와 런타임의 할당 지점 수백 곳을 모두 고쳐야 성립한다. 스택
상한(F-40, `project_stack_limit.md`)이 재귀를 막은 뒤에도, 메모리를 소진하는 경로로 힙이 남아 있었다.

## 결정

1. 한도는 할당자가 아니라 지점에서 검사한다. VM은 호스트 할당자 위에 계수 래퍼 `MemAccount`(`src/mem_account.zig`)를
   두고 모든 할당을 세지만, 래퍼는 요청을 거부하지 않는다. 한도 검사는 깨끗한 panic으로 끝낼 수 있는 곳, 곧 스크립트가
   힙이나 스택을 키우는 곳에만 둔다.
   - 스레드 힙: `Heap.growHeapPages`(풀 객체), `allocBigObject`(큰 객체), `new_byte_buffer`(Array · Map · 문자열 버퍼).
   - 스택: `Thread.growStackAuto` · `growStackPrecise`.
2. 한도에 걸린 성장은 `panic: OutOfMemory`다. eval은 `CL_ERROR_PANIC`을 돌려주고 VM은 계속 쓸 수 있다. 호스트 함수가
   `error.OutOfMemory`를 돌려줄 때 이미 나오던 panic과 같은 메시지다. 인터프리터가 직접 부르는 할당
   콜백(`zAllocPoolObject` · `zAllocBigObject` · `zAllocClosure` · `zAllocFuncUnion` · `z_ret_generator`)은
   `RES_UNKNOWN` 대신 `allocFailed`로 같은 panic을 낸다.
3. 한도는 VM 전체 바이트 기준이다. 컴파일러, 로드된 모듈(첫 eval 뒤 약 1.8~1.9 MB, eval마다 15~70 KB 누적), 힙, 스택을
   모두 포함한다. 스크립트에 N 바이트를 주려는 호스트는 `cl_vm_memory_used(vm) + N`으로 정한다. 힙만 따로 세지 않은
   이유는, 호스트가 지키려는 것이 프로세스 메모리이기 때문이다. 스폰 스레드마다 힙이 따로 있어 "힙 하나의 크기"는 그
   답이 아니다.
4. 컴파일 단계는 세기만 하고 막지 않는다. 컴파일러의 comptime 힙(`Heap.c.thread == null`)과 sema · 코드 생성의 할당은
   한도를 넘을 수 있고, 넘은 만큼은 다음 힙 성장에서 보인다. 한도가 현재 사용량보다 낮아도 스크립트는 컴파일되고 첫
   할당까지 실행된다. 컴파일 단계 메모리는 소스 크기에 비례하므로 호스트가 소스 길이로 제한할 수 있다.
5. panic 뒤에 메모리를 돌려준다. 그렇지 않으면 한도까지 자란 힙과 스택이 다음 eval의 여유를 모두 차지한다.
   - `thread.panic`: `freeHeapPages` 뒤 `Heap.releaseFreePages`가 첫 페이지만 남기고 반환한다.
     `compact_trace.clearAndFree`도 부른다(언와인드한 프레임당 한 항목, 깊은 재귀에서 약 1 MB).
   - `vm.eval`: `error.Panic` · `error.Interrupted`로 끝난 main 스레드의 스택을 `Thread.resetStack`이 처음
     크기(511슬롯)로 줄인다. 이것을 `thread.panic`이 아니라 eval에 둔 이유가 있다. `callFunc2`의 안쪽 실행이 panic하면
     `thread.panic`이 바깥 프레임이 살아 있는 채로 한 번 돈다.
6. 호스트 API는 `cl_vm_set_memory_limit(vm, bytes)`(0 이하는 무제한, 기본값)와 `cl_vm_memory_used(vm)`다.
   `cl_vm_allocator`가 돌려주는 것은 이제 계수 래퍼다. 거기서 받은 메모리는 호스트 할당자가 아니라 같은 할당자로
   돌려줘야 한다.

## 구현 메모

- `VM`(Zig) 구조체 크기는 `vm.h` `ZVM` 패딩에 묶여 있어 필드를 늘리지 않았다. 대신 `MemAccount`를 `VM.init`이 호스트
  할당자로 따로 할당하고 `VM.deinit`이 해제한다. 래퍼인지 여부는 `alloc.vtable == &MemAccount.vtable`로
  본다(`MemAccount.of`). 스폰 스레드는 `vm.alloc`을 받으므로 같은 계정을 쓴다. `used` · `limit`은 atomic이다.
- `growHeapPages`는 요청한 페이지 수를 남은 여유에 맞춰 줄인다. 페이지 수를 두 배씩 늘리는 성장이 한도 근처에서 여유의
  절반을 버리지 않게 하기 위해서다. 한 페이지도 안 들어가면 `error.OutOfMemory`다.
- `allocBigObject`는 포인터 객체를 잡기 전에 `reserve`하고, 본체 할당이 실패하면 포인터 객체를 풀에 돌려준다. 그대로
  두면 panic 뒤 스윕이 가리키는 곳 없는 포인터를 따라간다. `new_byte_buffer` · `init_eval_str_undef`에는 `errdefer`를
  두었다.
- non-trace 빌드는 failable 명령에만 디버그 심볼을 만든다. 그런데 `.new` · `.closure` · `.fn_union`이 optional이었다. 그
  pc에서 난 panic은 `error.NoDebugSym` → `CL_ERROR_UNKNOWN`이 되고, `unwinding`이 true로 남아 다음 panic에서 abort했다.
  세 명령을 `pushFCode` · `pushFCodeExt`(신규)로 바꿨다.
- 스택은 resize가 안 되면 새 블록으로 복사하므로 옛 스택과 새 스택을 같이 쥔다. `growStackPrecise`가 복사 전에 새 크기
  전체가 들어가는지 본다. 그래서 스택은 여유의 약 40%까지만 자란다.
- 스폰 스레드의 panic은 `worker.zig`가 메시지를 await 쪽에 넘긴다: `panic: Spawned thread panicked: OutOfMemory`.

## 한계

- Trace(Debug) 빌드는 `objectTraceMap`이 객체마다 기록을 남겨 panic 뒤에도 `used`가 돌아오지 않는다. 개발 진단용이라
  두었다. 한도를 계속 쓰려면 panic 뒤 `cl_vm_memory_used` 기준으로 다시 정한다.
- panic 기록(스택 트레이스 · compact trace)과 호스트 함수가 직접 하는 할당은 한도를 넘을 수 있다. 측정한 초과는 여유의
  절반 이하였다(lib 테스트가 `peak < limit + room/2`를 검사).
- `fits`와 실제 할당은 원자적이지 않다. 스폰 스레드 여럿이 동시에 자라면 한 번의 성장 크기만큼 넘을 수 있다.
- eval은 재진입하지 않는다고 가정한다(호스트가 스크립트 함수를 부르는 공개 API가 없다).
- 한도 없이 호스트 할당자가 실제로 실패하는 경우(진짜 OOM)는 실행 중에는 같은 panic이 된다(아래 검증의 재퍼즈). 이
  문서를 쓴 시점에는 컴파일 단계가 이전과 같았고(위 퍼즈의 크래시 · 누수), Trace 빌드는 실행 중에도 `traceAlloc`이
  `fatal`로 죽을 수 있었다. 둘 다 같은 날 뒤이은 작업에서 고쳤다(`project_compile_alloc_failure.md`).

## 검증

- lib-test `cl_vm_set_memory_limit turns runaway allocation into a panic.`은 다음을 확인한다.
  - 여유 4 MiB에서 `Array[int]` append, `Map[int, int]`, 문자열 두 배 늘리기, `Array[str]`, `^Node` 리스트, 6필드 `^Big`
    리스트, `f(n + 1) + 1` 재귀가 모두 `panic: OutOfMemory`로 끝난다.
  - 호스트 할당자의 peak가 `limit + room/2` 아래이고, panic 뒤 `used`가 처음 + 256 KiB 아래다.
  - 한도를 유지한 채 다음 eval이 성공한다.
  - 한도 1에서 할당 없는 스크립트는 성공하고, 0과 -1은 무제한이다.
- lib-test `cl_vm_set_memory_limit covers spawned threads.`: 스폰 스레드의 폭주 append가 await 쪽에서 panic한다.
- `MemAccount counts what its allocator holds.`
- Debug · `-Dtrace=false` · ReleaseSafe · ReleaseFast에서 통과했고, 누수 검사 할당자에서 누수가 없었다.
- 같은 퍼즈를 수정 뒤 런타임 구간(N 8611~9937, 1327회)에 다시 돌렸다. 한도와 무관하게 호스트 할당자가 한 번 실패하는
  경우다.
  - 1250회는 `panic: OutOfMemory`, 67회는 성공(resize 실패 뒤 다른 경로)이고 누수는 0이다. 죽은 10회는 모두 Trace 빌드
    전용 `traceAlloc`의 `fatal`(`objectTraceMap` 기록 실패)이다.
  - 수정 전 런타임 구간은 1238회가 죽었다(`Unfreed raw buffers: 4` · `freeHeapPages`의 `incorrect alignment`). 어느
    변경이 어느 크래시를 없앴는지는 따로 가르지 않았다. 이 경로에 닿는 변경은 할당 콜백의 `RES_UNKNOWN` → panic,
    `allocBigObject`의 포인터 객체 반환, 버퍼 `errdefer`다.
  - 컴파일 구간(N 7000~8610)의 크래시 · 누수는 그대로다.
- 13단계 검증(네이티브 test 4모드, lib-test 2모드, lib-standalone, wasm32 4개)을 통과했다.
- 래퍼 비용은 ReleaseFast CLI로 쟀다(hyperfine 20~30회, 수정 전 `f45be740`과 A/B). alloc 489.5 → 487.0 ms, heap 29.6 →
  29.5 ms, for 35.2 → 35.0 ms, fib 28.2 → 27.9 ms, string index 68.3 → 68~69 ms는 잡음 안이다. fiber만 24.2 → 25.0
  ms(+3%)로 일관되게 느리다. generator 10만 개의 프레임을 할당하고 해제할 때마다 간접 호출과 원자 덧셈이 한 번씩
  든다(호출당 약 4 ns).

## 남은 것

- C 친화 할당자 훅은 같은 날 `cl_vm_init_mem`으로 더했다(`project_c_mem_funcs.md`).
- CLI 옵션(`cyber --memory-limit`)은 없다.
- 컴파일 단계의 할당 실패 처리(퍼즈의 크래시 · 누수)는 같은 날 뒤이어 했다(`project_compile_alloc_failure.md`).

## eval마다 남는 메모리 (2026-11-24)

같은 VM에서 eval을 거듭하면 `cl_vm_memory_used`가 eval마다 자랐다(0.4.18 CI에서 20~40 KiB로 보았고, spawn과 무관했다).
원인은 lib 테스트에 임시로 둔 탐침 allocator로 조사했다. 할당마다 frame pointer로 호출 스택 14단을 기록하는 allocator다.
`x := 1`을 20번 eval하고, 뒤 10번에 할당되어 끝까지 남은 것을 호출 스택별로 묶었다(macOS Debug).

- 남는 것은 eval마다 만든 main 청크 하나 분량이다. 청크는 VM이 끝날 때까지 남는다. 여러 곳이 청크를 계속 쓰기 때문이다.
  - 바이트코드는 청크의 버퍼에서 바로 돈다(`funcSyms`의 pc가 그 버퍼를 가리킨다).
  - 앞 eval의 함수는 뒤 eval이 부르거나 인라인한다(IR을 쓴다).
  - 앞 eval의 타입 · 심볼 · 디버그 표도 남은 값과 stack trace가 쓴다.
  - `persist_main`이 아니어도 eval의 결과 값이 앞 eval의 함수를 담을 수 있다.

  그래서 청크를 놓으려면 무엇이 그 청크를 가리키는지 알아야 하고, 그 분석은 하지 않았다.
- 그 가운데 쓰지 않는 몫을 돌려준다.
  - 명령 버퍼: `genAll`이 청크마다 명령 2048개(4 KB) 자리를 먼저 잡고, 코드가 작아도 그대로 두었다. 이제
    `genChunkInner`가 코드를 다 만든 뒤, 함수 pc를 포인터로 바꾸기 전에 길이만큼 줄인다(`shrinkAndFree`).
  - 작업 스택: sema · 코드 생성의 스택(`semaBlocks` · `varStack` · `proc_stack` · `blocks` 등 17개)은 비어도 자리를
    차지했다. 이제 `genAll` 끝에서 새 청크의 빈 스택을 놓는다(`Chunk.freeEmptyStacks`). 템플릿 인스턴스가 앞 청크에서
    다시 sema를 돌면 그때 다시 잡는다.
- 결과(`x := 1`, eval 9 → 19의 `cl_vm_memory_used`): 151,512 → 95,912바이트로 줄었다(eval마다 약 15.2 KB → 9.6 KB). 뒤
  10번에서 남은 할당의 합은 141,320 → 85,720바이트다.
- 남은 9.6 KB는 청크 구조체(약 3 KB), AST · IR 노드, 함수 심볼과 디버그 표, `genSymMap` · `funcSyms`의 성장이다. 소스가
  크면 그만큼 늘어난다. 오래 도는 세션 호스트는 VM을 주기적으로 새로 만드는 것이 지금의 답이다.
- 테스트: lib `A chunk whose code is done keeps no room it does not use.`(`src/lib_test/compile.zig`).
