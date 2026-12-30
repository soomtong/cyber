#include <stdint.h>
#include <stdbool.h>
#include <stddef.h>

typedef uint8_t u8;
typedef int8_t i8;
typedef uint16_t u16;
typedef int16_t i16;
typedef uint32_t u32;
typedef int32_t i32;
typedef uint64_t u64;
typedef int64_t i64;
typedef double f64;
typedef float f32;

#define BITCAST(type, x) (((union {typeof(x) src; type dst;})(x)).dst)
#define LIKELY(x)   __builtin_expect(!!(x), 1)
#define UNLIKELY(x) __builtin_expect(!!(x), 0)

typedef struct Bytes {
    char* ptr;
    size_t len;
} Bytes;

typedef struct IndexSlice {
    u32 start;
    u32 len;
} IndexSlice;

#if IS_32BIT
    #define PTR_PAYLOAD_MASK 0xFFFFFFFF
#else
    #define PTR_PAYLOAD_MASK 0xFFFFFFFFFFFF
#endif

// 0000111111111111
#define TYPE_MASK ((u32)0x0fffffff)

// 0010000000000000: External object bit (allocated using the GPA). VM checks this bit to free host objects (allocated from libcyber).
#define EXTERNAL_TYPE_BIT ((u32)0x20000000)

// 1000000000000000: Mark bit.
#define GC_MARK_BIT ((u32)0x80000000)

// [Construct values]
#define VALUE_FLOAT(n) ((ValueUnion){ .d = n }.u)
#define VALUE_F32(n) ((ValueUnion){ .f = n }.u)
#define VALUE_CALLINFO(retFlag, callInstOff, stack_size) ((Value)(retFlag | ((u32)callInstOff << 1) | ((u32)stack_size << 8)))
#define VALUE_HOSTCALLINFO(retFlag) ((Value)(retFlag | ((u32)4 << 8) | ((u32)1 << 16)))

// [Value ops]
#define VALUE_AS_HEAPOBJECT(v) ((HeapObject*)(v & PTR_PAYLOAD_MASK))
#define VALUE_AS_INTEGER(v) BITCAST(i64, v)
#define VALUE_AS_FLOAT(v) ((ValueUnion){ .u = v }.d)
#define VALUE_GET_STRPTR(v) ((char*)((String*)v)->ptr)
#define VALUE_GET_STRLEN(v) (((String*)v)->len & ~((u64)1 << 63))

#define OBJ_TYPEID(o) (((ObjectHeader*)(((intptr_t)o) - 8))->meta & TYPE_MASK)
#define OBJHEADER_TYPEID(o) (o->meta & TYPE_MASK)

#define CALL_INST_LEN 5
#define CALL_TRAIT_INST_LEN 3
#define CALL_PTR_INST_LEN 2
#define CALL_UNION_INST_LEN 2

#define CALL_ARG_START 4

// From ret info base.
#define CALLEE_START 3

typedef enum {
    CodeCONST_64 = 0,

    CodeCONST_STR,
    
    /// Sets an immediate i16 value sign extended.
    CodeCONST_16S,

    CodeCONST_16,
    CodeCONST_32,

    CodeTrue,
    CodeFalse,
    CodeLNOT,
    CodeIsZero,
    CodeMOV,
    CodeMOV_2,
    CodeMOV_3,
    CodeMOV_4,
    CodeMOV_N,

    /// [listReg] [indexReg] [rightReg]
    /// Releases existing value and retains right.
    // CodeSetIndexList,

    // CodeSetIndexMap,

    // CodeIndexList,
    // CodeIndexMap,
    // CodeAppendList,
    // CodeList,
    // CodeMap,
    // CodeSliceList,
    CodeJUMP_F,
    CodeJUMP_T,
    CodeJUMP,
    // A comparison and a jump. `LOOP_x` is `J_x` for the end of a loop, in the same order (`bytecode.loopOf`).
    CodeJ_LT,
    CodeJ_LE,
    CodeJ_ULT,
    CodeJ_ULE,
    CodeJ_EQ,
    CodeJ_NE,
    CodeJ_LT_K,
    CodeJ_GE_K,
    CodeJ_ULT_K,
    CodeJ_UGE_K,
    CodeJ_EQ_K,
    CodeJ_NE_K,
    CodeJ_EQ_8,
    CodeJ_NE_8,
    CodeJ_EQ_8K,
    CodeJ_NE_8K,
    CodeJ_FLT,
    CodeJ_FLE,
    CodeJ_FNLT,
    CodeJ_FNLE,
    CodeJ_FEQ,
    CodeJ_FNE,
    CodeLOOP_LT,
    CodeLOOP_LE,
    CodeLOOP_ULT,
    CodeLOOP_ULE,
    CodeLOOP_EQ,
    CodeLOOP_NE,
    CodeLOOP_LT_K,
    CodeLOOP_GE_K,
    CodeLOOP_ULT_K,
    CodeLOOP_UGE_K,
    CodeLOOP_EQ_K,
    CodeLOOP_NE_K,
    CodeLOOP_EQ_8,
    CodeLOOP_NE_8,
    CodeLOOP_EQ_8K,
    CodeLOOP_NE_8K,
    CodeLOOP_FLT,
    CodeLOOP_FLE,
    CodeLOOP_FNLT,
    CodeLOOP_FNLE,
    CodeLOOP_FEQ,
    CodeLOOP_FNE,
    CodeLOOP_T,
    CodeLOOP_F,
    CodeReleaseOpt,
    CodeRelease,
    CodeDTOR_STR,
    CodeCOPY_STR,
    CodeDTOR_STR_L,
    CodeCOPY_STR_L,

    CodeCHK_STK,
    CodeCALL,
    CodeCALL_HOST,
    CodeCALL_TRAIT,
    CodeRET_0,
    CodeRET,
    CodeRET_N,
    CodeCALL_PTR,
    CodeCALL_UNION,
    CodeLOAD_8,
    CodeLOAD_16,
    CodeLOAD_32,
    CodeLOAD_64,
    CodeLOAD_2W,
    CodeLOAD_3W,
    CodeLOAD_4W,
    CodeLOAD_N,
    CodeLOAD_8X,
    CodeLOAD_64X,
    CodeCLOSURE,
    CodeCMP_8,
    CodeCMP,
    CodeCMP_STR,
    CodeSTR_LEN,
    CodeSTR_BYTE,
    CodeSTR_ORDER,
    CodeFEQ32,
    CodeFLT32,
    CodeFGT32,
    CodeFLE32,
    CodeFGE32,
    CodeFADD32,
    CodeFSUB32,
    CodeFMUL32,
    CodeFDIV32,
    CodeFMOD32,
    CodeFNEG32,
    CodeFEQ,
    CodeFLT,
    CodeFGT,
    CodeFLE,
    CodeFGE,
    CodeLT,
    CodeGT,
    CodeLE,
    CodeGE,
    CodeULT,
    CodeUGT,
    CodeULE,
    CodeUGE,
    CodeFADD,
    CodeFSUB,
    CodeFMUL,
    CodeFDIV,
    CodeFMOD,
    CodeFNEG,
    CodeNEW,
    CodeTrait,

    CodeADDR,
    CodeUnwrapAddr,
    CodeUnwrapNZ,

    CodeSTORE_8,
    CodeSTORE_16,
    CodeSTORE_32,
    CodeSTORE_64,
    CodeSTORE_2W,
    CodeSTORE_3W,
    CodeSTORE_4W,
    CodeSTORE_N,
    CodeSTORE_8X,
    CodeSTORE_64X,
    CodeMEMSETZ,
    
    CodeRET_GEN,
    CodeRET_Y,
    CodeGEN_NEXT,
    CodeGEN_END,
    CodeFIBER_RESUME,
    CodeSUSPEND,
    CodeFIBER_END,
    CodeAWAIT,
    CodeRetainNZ,
    CodeRetain,
    CodeCaptured,
    CodeCast,
    CodeCastAbstract,
    CodeAND,
    CodeAnd64,
    CodeOR,
    CodeXOR,
    CodeNOT,
    CodeLSL,
    CodeLSR,
    CodeASR,
    CodeAdd,
    CodeAddI16,
    CodeAddMulI16,
    CodeSub,
    CodeIMUL,
    CodeMUL,
    CodeIDIV,
    CodeDIV,
    CodePow,
    CodeIMOD,
    CodeMOD,
    CodeNeg,
    CodeAddOvf,
    CodeSubOvf,
    CodeMulOvf,
    CodeAddI16Ovf,
    CodeMulI16Ovf,
    CodeIDIV_K,
    CodeIMOD_K,
    CodeLSL_K,
    CodeLSR_K,
    CodeNegOvf,
    CodeZEXT,
    CodeSEXT,
    CodeF2I,
    CodeF32_2I,
    CodeI2F,
    CodeI2F32,
    CodeU2F,
    CodeU2F32,
    CodeFABS,
    CodeF32ABS,
    CodeFN_VM,
    CodeFN_HOST,
    CodeFN_UNION,
    CodeExternFunc,
    CodeCHK_ERR_SET,
    CodeGLOBAL_ADDR,
    CodeLOOP_INC_LT,
    CodeReleaseOnly,
    CodeFREE_OBJECT,
    CodeBORROW_MARK,
    CodeBORROW_MARK_DYN,
    CodeBORROW_END,
    CodeBORROW_CHECK,
    CodeNOP32,
    CodeNOPS,
    CodeTRAP,
    CodeTRAP_DEBUG,
    CodeEND,
    NumCodes,
} OpCode;

typedef uint32_t TypeId;
enum {
    // These types are reserved so that the IDs are consistent across builds.
    TYPE_NULL = 0,
    TYPE_VOID = 1,
    TYPE_BOOL = 2,
    TYPE_I8 = 3,
    TYPE_I16 = 4,
    TYPE_I32 = 5,
    TYPE_I64 = 6,
    TYPE_EVAL_INT = 7,
    TYPE_R8 = 8,
    TYPE_R16 = 9,
    TYPE_R32 = 10,
    TYPE_R64 = 11,
    TYPE_F32 = 12,
    TYPE_F64 = 13,
    TYPE_ERROR = 14,
    TYPE_SYMBOL = 15,
    TYPE_OBJECT = 16,
    TYPE_ANY = 17,
    TYPE_TYPE = 18,
    TYPE_THREAD = 19,
    TYPE_CODE = 20,
    TYPE_FUNC_SIG = 21,
    TYPE_PARTIAL_STRUCT_LAYOUT = 22,
    TYPE_STR = 23,
    TYPE_STR_BUFFER = 24,
    TYPE_EVAL_STR = 25,
    TYPE_NEVER = 26,
    TYPE_INFER = 27,
    TYPE_DEPENDENT = 28,
    TYPE_TCC_STATE = 29,
    TYPE_RANGE = 30,
    TYPE_TABLE = 31,
    TYPE_NO_COPY = 32,
    TYPE_MUT_STR = 33,
};

#define BuiltinEnd 34

typedef uint16_t Inst;
typedef uint64_t Value;
typedef uint8_t Ret;
// A builtin host function suspends the eval. The VM runs the call again on a resume. Not part of the C API.
#define RET_AWAIT 2
// A builtin host function suspends the running fiber. The VM runs the call again when the fiber is resumed.
#define RET_FIBER_AWAIT 3

typedef union ValueUnion {
    double d;
    uint64_t u;
    float f;
} ValueUnion;

typedef u32 FuncId;
typedef u32 NodeId;
typedef u32 ChunkId;
typedef u32 MethodId;
typedef u32 TypeMethodId;
typedef u32 SymbolId;
typedef u32 FuncSigId;
typedef u32 ModuleId;
typedef u32 ModuleSymId;

typedef struct SemaSym {
    struct SemaSym* parent;
    u8 type;
    u16 metadata;
    u16 nameLen;
    char* namePtr;
} SemaSym;

typedef struct FuncSig {
    SymbolId* paramPtr;
    SymbolId retSymId;
    uint16_t paramLen;
} FuncSig;

typedef enum {
    /// Panic from user code. Error value is in `panicPayload`.
    PANIC_ERROR,

    /// Static msg.
    PANIC_STATIC_MSG,

    /// Msg string is in `panicPayload`. Lower u48 is the pointer, and upper u16 is the length.
    PANIC_MSG,

    /// Out of memory during panic. Masks underlying error.
    PANIC_INFLIGHT_OOM,

    PANIC_NONE,
} PanicType;

/// Minimal stack frame to reconstruct a `StackFrame`.
typedef struct CompactFrame {
    // If `pc == NULL`, then this is a host frame.
    Inst* pc;
    u32 fpOffset;
} CompactFrame;

typedef struct Object {
    Value firstValue;
} Object;

typedef struct Trait {
    Value impl;
    u32 vtable;
} Trait;

#define FUNC_PTR_BC 0
#define FUNC_PTR_HOST 1
// `heap.zig` `FuncKind.host`.
#define FUNC_UNION_HOST 1

typedef union FuncData {
    struct {
        void* ptr;
    } host;
    struct {
        Inst* pc;
    } bc;
    struct {
        Inst* pc;
        _Alignas(8) u32 numCaptured;
        u32 owned;
        Value firstCapturedVal;
    } closure;
} FuncData;

typedef struct FuncPtr {
    u8 kind;
    u8 padding;
    u16 padding2;
    u32 sig;

    FuncData data;
} FuncPtr;

typedef struct FuncUnion {
    u8 kind;
    u8 padding;
    u16 padding2;
    u32 stack_size;

    FuncData data;
} FuncUnion;

typedef struct Type {
    uint32_t type;
} Type;

typedef struct Map {
    u64 padding[5];
} Map;

typedef struct String {
    void* buf;
    u8* ptr;
    u64 len;
} String;

typedef struct Buffer {
    u64 len;
    u8  data;
} Buffer;

typedef struct Int {
    i64 val;
} Int;

typedef struct Pointer {
    void* ptr;
} Pointer;

typedef struct Range {
    i64 start;
    i64 end;
} Range;

typedef struct ObjectHeader {
    u32 meta;
    u32 rc;
} ObjectHeader;

typedef struct Slice {
    u64 buf;
    void* ptr;
    u64 len;
    u64 header;
} Slice;

typedef struct Generator {
    Value* frame_ptr;
    u32 frame_len;
    Inst* resume_pc;
    Inst* deinit_pc;
    Value* prev_fp;
    bool running;
    bool done;
} Generator;

// The states of a fiber (`Fiber.state`). The values match `FiberStatus` in `core.cy`.
enum {
    FIBER_SUSPENDED = 0,
    FIBER_RUNNING = 1,
    FIBER_DONE = 2,
};

// A stackful coroutine. Allocated by `thread.newFiber` and owned by a `Fiber` value in the script.
typedef struct Fiber {
    // The fiber's own stack. While the fiber runs, the `Thread` holds the live values (the stack can grow)
    // and these are stale until the fiber is switched out.
    Value* stack_ptr;
    size_t stack_len;

    // Where the next `resume` continues. `fp` points into the fiber's stack.
    Inst* pc;
    Value* fp;

    // The resumer's context while the fiber runs. The resumer's stack cannot grow in the meantime.
    Value* prev_stack_ptr;
    size_t prev_stack_len;
    Value* prev_fp;
    Inst* prev_pc;
    // The fiber that resumed this one. NULL when resumed from the thread's root context.
    struct Fiber* prev_fiber;

    // Every fiber of a thread is linked from `Thread.fibers` so that a panic can free their stacks.
    struct Fiber* list_prev;
    struct Fiber* list_next;

    // `Thread.host_depth` at the resume. A `suspend` at a different depth has a host frame in between.
    u32 host_depth;
    // `Thread.no_suspend` at the resume. A `suspend` or `await` with a different count is inside a call that cannot
    // suspend.
    u32 no_suspend;
    // Register of the resumer that receives the status.
    u16 prev_dst;
    u8 state;
    // Set by the first `resume`.
    bool started;
    // Set when the `Fiber` value is destructed before the first `resume`. The entry function sees it and
    // returns without the call, which releases the arguments.
    bool cancelled;

    // What the fiber waits for while it is suspended at an `await`: `await_len` futures at `await_ptr`
    // (`FutureValue*`). For a single future `await_ptr` is `&await_single` and the fiber's register keeps the
    // future alive. For `Future.wait_any` the list is a copy that the fiber owns, with a reference to each future
    // (`await_owned`), since the caller's list can change while the fiber is suspended.
    // `resume` clears the wait. The inst that suspended the fiber runs again and sets it again when the wait is
    // not over. An owned list stays until the `Future.wait_any` call that made it returns.
    void* await_single;
    void** await_ptr;
    size_t await_len;
    bool await_owned;
    // Suspended in `Fiber.wait_ready`: it waits for the futures of the fibers that it owns (`owner`).
    bool await_fibers;
    // This fiber started another one (`Thread.newFiber`), which can hold borrows of its stack.
    bool has_started;
    // `Fiber.wait_ready` gave control back from this fiber. The call returns when the fiber is resumed.
    bool await_yielded;

    // The fiber that runs this one: the last that resumed it or asked whether it waits (`Fiber.waiting`).
    // NULL for the root context. A fiber in `Fiber.wait_ready` waits for the futures of the fibers that it
    // owns and of the ones that they own, not for every fiber of the thread (`Thread.setFiberOwner`).
    struct Fiber* owner;
    // The fibers that this one owns, linked through `owned_prev` and `owned_next`.
    struct Fiber* owned_head;
    struct Fiber* owned_prev;
    struct Fiber* owned_next;

    // Registered in the thread's wait table under each future that it awaits (`fiber_wait.zig`): completing
    // one of them wakes the fiber. Dropped when the fiber is resumed, woken, unwound or freed.
    bool wait_registered;
    // The fiber of a `Scope` (`scope`, a `fiber_wait.ScopeQueue`) is suspended at an `await` or in
    // `Fiber.wait_ready` and is not in the scope's ready queue: a completion puts it there.
    bool parked;
    // In the ready queue of its scope.
    bool queued;
    // The `ScopeQueue` of the `Scope` that started the fiber. NULL for other fibers.
    void* scope;
    // The fibers of the scope in the order they were started.
    struct Fiber* scope_prev;
    struct Fiber* scope_next;
    // The fibers of the scope that can run, in the order they became ready.
    struct Fiber* ready_prev;
    struct Fiber* ready_next;
    // The `ScopeQueue` whose wait the fiber is suspended in (`@scope_wait`). A fiber that is put in that queue
    // wakes this one. NULL otherwise.
    void* waiting_in;
} Fiber;

// A free slot of an object page.
typedef struct FreeSpan {
    u64 unused;
    union HeapObject* next;
} FreeSpan;

// Unused members are declared for debugging.
typedef union HeapObject {
    FreeSpan free_span;
    Object object;
    Trait trait;
    Range range;
    Type type;
    FuncPtr func_ptr;
    FuncUnion func_union;
    Map map;
    // List list;
    Pointer pointer;
    Int integer;
    String string;
    Slice slice;
    Generator generator;
} HeapObject;

typedef struct ZSlice {
    void* ptr;
    size_t len;
} ZSlice;

typedef struct ZAllocator {
    void* ptr;
    void* vtable;
} ZAllocator;

typedef struct ZHashMap {
    void* metadata;
    u32 size;
    u32 available;
#if RT_SAFETY
    u8 pointer_stability;
#endif
} ZHashMap;

typedef struct ZList {
    void* buf;
    size_t len;
    size_t cap;
} ZList;

#define TYPE_KIND_NULL 0
#define TYPE_KIND_BOOL 1
#define TYPE_KIND_INT 2
#define TYPE_KIND_RAW 3
#define TYPE_KIND_FLOAT 4
#define TYPE_KIND_ENUM 5
#define TYPE_KIND_CHOICE 6
#define TYPE_KIND_STRUCT 7
#define TYPE_KIND_OPTION 8
#define TYPE_KIND_GENERIC_TRAIT 9
#define TYPE_KIND_BARE 10
#define TYPE_KIND_GENERIC 11
#define TYPE_KIND_VECTOR 12
#define TYPE_KIND_FUNC_PTR 13
#define TYPE_KIND_FUNC 14
#define TYPE_KIND_FUNC_SYM 15
#define TYPE_KIND_PTR 16
#define TYPE_KIND_BORROW 17
#define TYPE_KIND_VOID 18
#define TYPE_KIND_RESULT 19
#define TYPE_KIND_REF_TRAIT 20
#define TYPE_KIND_BORROW_TRAIT 21
#define TYPE_KIND_GENERIC_VECTOR 22
#define TYPE_KIND_NEVER 23
#define TYPE_KIND_CVARIADIC 24
#define TYPE_KIND_EVAL_INT 25
#define TYPE_KIND_CUNION 26
#define TYPE_KIND_PARTIAL_VECTOR 27
#define TYPE_KIND_EXBORROW 28
#define TYPE_KIND_DYN_TRAIT 29
#define TYPE_KIND_EVAL_REF 30

typedef struct TypeBase {
    u8 kind;
    void* sym;
    TypeId id;

    u8 info;
    bool has_get_method;
    bool has_set_method;
    bool has_init_pair_method;

    void* retain_layout;
    bool retain_layout_owned;
} TypeBase;

typedef struct BoxedEntry {
    u32 offset;
} BoxedEntry;

typedef struct StructType {
    TypeBase base;

    void* fields_ptr;
    u32 fields_len;
    bool fields_owned;

    u32 size;

    void* impls_ptr;
    u32 impls_len;

    bool cstruct;
    bool tuple;

    bool resolving_struct;
} StructType;

typedef struct ArrayType {
    TypeBase base;

    size_t n;
    TypeBase* elem_t;
} ArrayType;

// NOTE: Keep for reference when designing the compact type entry.
typedef struct TypeEntryOld {
    void* sym;
    u8 kind;
    bool has_get_method;
    bool has_set_method;
    bool has_init_pair_method;
    bool cyclable;
    u8 info;
    union {
        struct {
            u16 numFields;
        } object;
        struct {
            u16 numFields;

            bool cstruct;
            bool has_boxed_fields;
            bool tuple;

            bool* fields;
        } struct_t;
        struct {
            size_t n;
            TypeId elem_t;
        } array;
        struct {
            void* getChildrenFn;
            void* finalizerFn;
        } hostObject;
    } data;
} TypeEntryOld;

typedef struct StackTrace {
    void* framePtr;
    size_t frameLen;
} StackTrace;

typedef struct DebugSym {
    uint32_t pc;
    uint32_t loc;
    uint32_t frameLoc;
    uint32_t file;
} DebugSym;

typedef struct VM VM;

typedef struct Module {
    ZHashMap symMap;
    ZHashMap overloadedFuncMap;
    ZList retainedVars;
    void* chunk;
} Module;

typedef struct OpCount {
    u32 code;
    u32 count;
} OpCount;

typedef struct TraceInfo {
    OpCount opCounts[NumCodes];
    u32 totalOpCounts;
} TraceInfo;

typedef enum {
    FUNC_SYM_FUNC,
    FUNC_SYM_HOSTFUNC,
    FUNC_SYM_NONE,
} FuncSymbolType;

typedef struct FuncSymbol {
    u8 type;
    union {
        void* host_func;
        struct {
            void* pc;
        } func;
    } data;
} FuncSymbol;

// typedef struct GlobalSym {
//     Value value;

//     // *cy.Sym for debugging.
//     void* sym;
//} GlobalSym;

typedef struct TypeInfo {
    const char* name_ptr;
    size_t name_len;
} TypeInfo;

// The methods of a type for one trait: the address of the bytecode, or of a host function with the top bit set.
typedef struct VTable {
    u64* ptr;
    size_t len;
} VTable;

typedef struct ZVM ZVM;
typedef struct VM {
    u8 rw_lock;

    // Trace mode type info. Protected by `rw_lock`.
    TypeInfo* types_ptr;
    size_t types_len;

    // `VM.vtables.items`, for `CALL_TRAIT`. Set when a vtable is added.
    VTable* vtables;
} VM;

typedef struct ZThread ZThread;

typedef struct Heap {
    ZVM* vm;
    ZThread* thread;
    // Used to record the current context when tracing object allocations/frees.
    // e.g. The current PC for the VM.
    // The VM updates this before each instruction is interpreted.
    u64 ctx;

    u32 numRetains;
    u32 numReleases;
    size_t refCounts;

    u64 trace_event;
    u64 trace_panic_at_event;
    u64 trace_track_object_event;

    // The free slots of the object pages (`Heap.freeHead`), a list through `FreeSpan.next`.
    HeapObject* free_head;

    // Nonzero while a transfer of `spawn` runs on the thread: a freed object must reach `Heap.send_memo` (`send_memo.zig`).
    u64 sending;
} Heap;

// `ZHeap` and `ZVM` padding is the offset of `c` in the Zig `Heap` and `VM` structs.
// With runtime safety on, every `std.ArrayList` and `std.HashMapUnmanaged` carries a `usize`
// pointer-stability lock, and Zig reorders the fields, so the offsets are measured per mode.
// A mismatch is a compile error in `heap.zig`, `thread.zig` and `vm.zig`, which prints both offsets.
typedef struct ZHeap {
#if !defined(__wasm__)
#if RT_SAFETY
    u8 padding[112];
#else
    u8 padding[88];
#endif
#endif
    Heap c;
} ZHeap;

// A borrowed place (`thread.zig` `BorrowMark`).
typedef struct BorrowMark {
    i64 id;
    size_t addr;
    size_t size;
    const u8* what_ptr;
    size_t what_len;
    bool ex;
    bool local;
    bool entry;
    bool own;
} BorrowMark;

typedef struct Thread {
    size_t id;
    ZVM* vm;
    // ZAllocator alloc;

    /// Program counter. Pointer to the current instruction data in `ops`.
    Inst* pc;

    // Current stack frame ptr.
    Value* fp;

    // End of current frame. This is optionally set in host calls to mark the end of a frame
    // so that another call frame can be pushed onto the stack.
    Value* fp_end;

    Value* stack_ptr;
    size_t stack_len;
    Value* stack_end;
    // Max `stack_len` in slots. Growing past it is a `Stack overflow.` panic. Set with `cl_vm_set_stack_limit`.
    size_t stack_limit;

    // bool unwinding;

    // The error of `PANIC_ERROR`, or the address of the message of `PANIC_MSG` and `PANIC_STATIC_MSG`.
    u64 panic_payload;
    // The length of the message. It has its own field, because a message can be longer than 16 bits can tell.
    u64 panic_len;
    u8 panic_type;
    // Set by a value-creating C API function (`cl_str_init`, `cl_array_empty`, ...) whose allocation failed.
    // The host call that was running then ends with `panic: OutOfMemory` (`zHostCallResult`).
    u8 host_alloc_failed;
    // Whether `GLOBAL_ADDR` asks `zCheckGlobal` first: in a spawned thread, and in the main thread once a global was
    // deinitialized at the end of the program.
    u8 check_globals;

    // ZList compact_trace;
    // ZList stack_trace;    

    TraceInfo* trace;

    // Separate traced context from actual context.
    // This allows bugs related to actual context to surface. (VM persists context when exiting the hot loop)
    Inst* trace_pc;
    Value* trace_fp;

    // Checkpoints (loop back edges and calls) left before the eval stops with `RES_INTERRUPT`.
    // Reset from `fuel_limit` at the start of each eval. `INT64_MAX` means no limit.
    i64 fuel;
    // Set with `cl_vm_set_fuel`. Zero or less means no limit.
    i64 fuel_limit;
    // Points at the main thread's `interrupt_flag`, so one request reaches every thread of the VM.
    // 1: `cl_vm_interrupt`, possibly from another thread. 2: the main thread is stopping (panic, fuel)
    // and waits for the spawned threads. Cleared at the start of each eval.
    u8* interrupt;
    u8 interrupt_flag;

    // The fiber that is running. NULL in the root context.
    Fiber* cur_fiber;
    // Head of the list of this thread's fibers.
    Fiber* fibers;
    // Number of host calls that are running bytecode on top of this context (`Thread.callFunc2`).
    u32 host_depth;
    // Number of calls up the stack that the running fiber cannot suspend in: the `hash` and `==` of a map key
    // (`core.cy` `@no_suspend`).
    u32 no_suspend;
    // The root context started a fiber (`Fiber.has_started`).
    bool root_has_started;

    // The places that calls, loops and locals up the stack borrow (`thread.zig` `ThreadC.marks`). `BORROW_MARK` pushes
    // a shared mark itself when `marks_ex` is 0 and there is room. `BORROW_END` pops the last one.
    BorrowMark* marks;
    u32 marks_len;
    u32 marks_cap;
    u32 marks_ex;
    i64 next_mark;
} Thread;

typedef struct ZThread {
#if !defined(__wasm__)
    u8 padding[16];
#endif
    Thread c;
    ZHeap heap;
} ZThread;

extern _Thread_local ZThread* cur_thread;

typedef struct ZVM {
#if defined(__wasm__) && RT_SAFETY
    u8 padding[16];
#elif defined(__wasm__)
    u8 padding[16];
#elif RT_SAFETY
    u8 padding[104];
#else
    u8 padding[88];
#endif
    VM c;
} ZVM;

typedef int ResultCode;

enum {
    RES_SUCCESS = 0,
    RES_AWAIT,
    RES_PANIC,
    RES_STACK_OVERFLOW,
    RES_UNKNOWN,
    // `cl_vm_interrupt` or the fuel limit stopped the eval.
    RES_INTERRUPT,
};

typedef struct BufferResult {
    u8* buf;
    size_t len;
    ResultCode code;
} BufferResult;

typedef struct HeapObjectResult {
    HeapObject* obj;
    ResultCode code;
} HeapObjectResult;

typedef struct ValueResult {
    Value val;
    ResultCode code;
} ValueResult;

typedef struct PcFp {
    Inst* pc;
    Value* fp;
} PcFp;

typedef struct PcFpOff {
    u32 pc;
    u32 fp;
} PcFpOff;

typedef struct PcFpResult {
    Inst* pc;
    Value* fp;
    ResultCode code;
} PcFpResult;

typedef uint8_t (*HostFn)(ZThread* t);

// C API.
ResultCode execBytecode(ZThread* t);

// Zig vars.
extern bool clVerbose;

// Zig functions.
void zFatal();
BufferResult zAlloc(ZVM* vm, size_t n);
char* zOpCodeName(OpCode code);
PcFpResult zCallTrait(ZThread* t, Inst* pc, Value* stack, u16 vtable_idx, u16 ret);
void z_dump_thread_inst(ZThread* t, Inst* pc);
void zDestroyObject(ZThread* t, HeapObject* obj);
void zFreePoolObject(ZThread* t, HeapObject* obj);
void zFreeBigObject(ZThread* t, HeapObject* obj, size_t size);
ResultCode z_ret_generator(ZThread* t, TypeId type_id, u16 ret_size, Value* fp, size_t frame_len, Inst* resume_pc, Inst* deinit_pc);
ResultCode zAwait(ZThread* t, Value value);
bool zFiberAwaitReady(ZThread* t, Value value);
bool zAwaitWaitsForCancel(ZThread* t, Value value);
void zFiberSetOwner(Fiber* fiber, Fiber* owner);
ResultCode zFiberRegisterWait(ZThread* t, Fiber* fiber);
void zFiberUnregisterWait(ZThread* t, Fiber* fiber);
void zFireTimers(ZThread* t);

// The return address of a fiber's entry frame. One `FIBER_END` inst.
extern Inst fiber_end_code[1];
PcFpResult zCallPtr(ZThread* t, Inst* pc, Value* stack, uint16_t base);
PcFpResult zCallUnion(ZThread* t, Inst* pc, Value* stack, uint16_t base);
HeapObjectResult zAllocPoolObject(ZThread* t, TypeId id);
// Returns the id of the mark, or 0 after a panic.
i64 zBorrowMark(ZThread* t, u64 addr, u64 size, u16 flags, u8* what, size_t what_len);
i64 zBorrowMarkDyn(ZThread* t, HeapObject* obj, u8* what, size_t what_len);
size_t zDynSize(ZThread* t, HeapObject* obj);
void zBorrowEnd(ZThread* t, i64 id);
// Returns false after a panic.
bool zBorrowCheck(ZThread* t, u64 addr, u64 size, u8* what, size_t what_len);
HeapObjectResult zAllocBigObject(ZThread* t, TypeId id, size_t size);
ValueResult zAllocClosure(ZThread* t, Value* fp, Inst* func_pc, TypeId ptr_t, Inst* captures, u16 ncaptures, bool stack_func);
ValueResult zAllocFuncUnion(ZThread* t, TypeId id, Value func_ptr);
uint8_t zHostCallResult(ZThread* t, uint8_t res);
void z_log(ZThread* t, const char* msg, size_t len);
bool zCheckDoubleFree(ZThread* t, HeapObject* obj);
bool zCheckRetainDanglingPointer(ZThread* t, HeapObject* obj);
ZThread* zTraceOwner(ZThread* t, HeapObject* obj);
void z_panic_unexpected_choice(ZThread* t, int64_t exp, int64_t act);
bool zCheckErrSet(ZThread* t, u64 func_or_ret_type, u64 err, u16 mode);
bool zCheckGlobal(ZThread* t, u64 sym);
void zFree(ZThread* t, Bytes bytes);
Bytes zGetTypeName(ZVM* vm, TypeId id);
ResultCode zEnsureListCap(ZVM* vm, ZList* list, size_t cap);
void zTraceRetain(ZVM* vm, Value v);
ValueResult zCopyStruct(ZVM* vm, HeapObject* obj);
void zPrintTraceAtPc(ZThread* t, u32 debugPc, Bytes title, Bytes msg);
void z_dump_stack_trace(ZThread* t);
void zDumpObjectTrace(ZThread* t, HeapObject* obj);
void* zGetExternFunc(ZVM* vm, u32 func);
size_t z_write_ptr(Bytes buf, void* ptr);
size_t z_write_u64(Bytes buf, u64 x);