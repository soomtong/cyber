#if defined(_WIN32)
    // Declare dependencies so they are automatically linked when consuming libcyber.
    #pragma comment(lib, "ntdll.lib")
#endif

#include <stdarg.h>
// #include <stdio.h>
#include "vm.h"

// NOTE: Don't depend on libc that is not available in wasi-libc (wasm32-wasi).

#define TRACE_DUMP_OPS 0
#define TRACE_DUMP_NOP 0

_Thread_local ZThread* cur_thread = NULL;

// Dump assembly.
// zig cc -c src/vm.c -S -O2 -DDEBUG=0 -DCGOTO=1 -DTRACE=0

#define STATIC_ASSERT(cond, msg) typedef char static_assertion_##msg[(cond)?1:-1]

#if TRACE
    #define TRACEV_IF(cond, ...) \
        if (clVerbose && cond) {\
        __VA_ARGS__; \
        }

    #define TRACEV(...) \
        if (clVerbose) {\
        __VA_ARGS__; \
        }
#else
    #define TRACEV_IF(cond, ...)
    #define TRACEV(...)
#endif

#define ASSERT(cond) \
    do { if (!(cond)) zFatal(); } while (false)

#define memcpy(dst, src, n) __builtin_memcpy(dst, src, n)
#define memset(dst, x, n) __builtin_memset(dst, x, n)

static size_t strlen(const char* s) {
    size_t len = 0;
    while (s[len] != '\0') {
        len += 1;
    }
    return len;
}

static inline size_t write_str_len(Bytes buf, const char* s, size_t len) {
    if (len > buf.len) {
        zFatal();
    }
    memcpy(buf.ptr, s, len);
    return len;
}

static size_t write_str(Bytes buf, const char* s) {
    size_t len = strlen(s);
    return write_str_len(buf, s, len);
}

#define BYTES(x) ((Bytes){ x, strlen(x) })

// static inline FmtValue FMT_U32(u32 v) {
//     return (FmtValue){ .type = FMT_TYPE_U32, .data = { .u32 = v }};
// }

static inline TypeId getRefeeType(Value val);

static inline Value objectGetField(Object* obj, uint8_t idx) {
    return ((Value*)obj)[idx];
}

static inline Value* objectGetFieldPtr(Object* obj, uint8_t idx) {
    return ((Value*)obj) + idx;
}

static inline Value* objectGetValuesPtr(Object* obj) {
    return (Value*)obj;
}

static inline Value* closureGetCapturedValuesPtr(FuncUnion* closure) {
    return &closure->data.closure.firstCapturedVal;
}

static inline Bytes buf_rem(Bytes buf, size_t len) {
    return (Bytes){buf.ptr+len, buf.len-len};
}

static inline bool releaseOnly(ZThread* t, HeapObject* obj) {
    ObjectHeader* head = (ObjectHeader*)((intptr_t)obj - 8);

#if TRACE
    char buf_arr[128];
    Bytes buf = (Bytes){buf_arr, sizeof(buf_arr)};
    // A copy that a transfer made in the heap of another thread is counted there (`send_memo.zig`).
    ZThread* owner = t->heap.c.sending ? zTraceOwner(t, obj) : t;

    if (zCheckDoubleFree(owner, obj)) {
        size_t len = 0;
        len += write_str(buf_rem(buf, len), "double free: ");
        len += z_write_ptr(buf_rem(buf, len), obj);
        len += write_str(buf_rem(buf, len), " at t");
        len += z_write_u64(buf_rem(buf, len), t->c.id);
        len += write_str(buf_rem(buf, len), "@");
        len += z_write_ptr(buf_rem(buf, len), (Inst*)t->heap.c.ctx);
        len += write_str(buf_rem(buf, len), "(code=");
        len += z_write_u64(buf_rem(buf, len), *(Inst*)t->heap.c.ctx);
        len += write_str(buf_rem(buf, len), ")");
        z_log(t, buf_arr, len);
        z_dump_stack_trace(t);
        zDumpObjectTrace(t, obj);
        zFatal();
    }
    TRACEV_IF(LOG_MEM,
        Bytes name = zGetTypeName(t->c.vm, OBJ_TYPEID(obj));
        size_t len = 0;
        len += write_str(buf_rem(buf, len), "t");
        len += z_write_u64(buf_rem(buf, len), t->c.id);
        len += write_str(buf_rem(buf, len), ": vmc | ");
        len += z_write_u64(buf_rem(buf, len), head->rc);
        len += write_str(buf_rem(buf, len), " -1 | ");
        len += write_str_len(buf_rem(buf, len), name.ptr, name.len);
        len += write_str(buf_rem(buf, len), ", ");
        len += z_write_ptr(buf_rem(buf, len), obj);
        z_log(t, buf_arr, len);
    )
#endif
    head->rc -= 1;
#if TRACE
    if (owner->heap.c.refCounts == 0) {
        size_t len = 0;
        len += write_str(buf_rem(buf, len), "Double free. ");
        len += z_write_u64(buf_rem(buf, len), OBJ_TYPEID(head));
        z_log(t, buf_arr, len);
        zFatal();
    }
    owner->heap.c.refCounts -= 1;
    owner->heap.c.numReleases += 1;
#endif
    return head->rc == 0;
}

static inline void release(ZThread* t, HeapObject* obj) {
    if (releaseOnly(t, obj)) {
        zDestroyObject(t, obj);
    }
}

static inline void freeObject(ZThread* t, HeapObject* obj, size_t size) {
    TRACEV_IF(LOG_MEM,
        Bytes name = zGetTypeName(t->c.vm, OBJ_TYPEID(obj));

        char buf_arr[128];
        Bytes buf = (Bytes){buf_arr, sizeof(buf_arr)};
        size_t len = 0;
        len += write_str(buf_rem(buf, len), "free ");
        len += write_str_len(buf_rem(buf, len), name.ptr, name.len);
        len += write_str(buf_rem(buf, len), " ");
        len += z_write_ptr(buf_rem(buf, len), obj);
        z_log(t, buf_arr, len)
    )
    if (size <= 8 * 4) {
#if TRACE
        zFreePoolObject(t, obj);
#else
        if (t->heap.c.sending) {
            zFreePoolObject(t, obj);
            return;
        }
        // `Heap.freePoolObject`.
        ObjectHeader* head = (ObjectHeader*)((intptr_t)obj - 8);
        head->meta = UINT32_MAX;
        head->rc = 0;
        obj->free_span.next = t->heap.c.free_head;
        t->heap.c.free_head = obj;
#endif
    } else {
        zFreeBigObject(t, obj, size);
    }
}

// For debugging.
void z_dump_stack_trace2() {
    z_dump_stack_trace(cur_thread);
}

static inline void retain(ZThread* t, HeapObject* obj) {
    ObjectHeader* head = (ObjectHeader*)((intptr_t)obj - 8); 
#if TRACE
    char buf_arr[128];
    ZThread* owner = t->heap.c.sending ? zTraceOwner(t, obj) : t;
    if (zCheckRetainDanglingPointer(owner, obj)) {
        Bytes buf = (Bytes){buf_arr, sizeof(buf_arr)};
        size_t len = 0;
        len += z_write_ptr(buf_rem(buf, len), obj);
        len += write_str(buf_rem(buf, len), " at t");
        len += z_write_u64(buf_rem(buf, len), t->c.id);
        len += write_str(buf_rem(buf, len), "@");
        len += z_write_ptr(buf_rem(buf, len), (Inst*)t->heap.c.ctx);
        len += write_str(buf_rem(buf, len), "(code=");
        len += z_write_u64(buf_rem(buf, len), *(Inst*)t->heap.c.ctx);
        len += write_str(buf_rem(buf, len), ")");
        Bytes title = BYTES("retain dangling ptr");
        Bytes msg = (Bytes){buf_arr, len};
        zPrintTraceAtPc(t, t->heap.c.ctx, title, msg);
        zDumpObjectTrace(t, obj);
        zFatal();
    }
    if (clVerbose && LOG_MEM) {
        Bytes buf = (Bytes){buf_arr, sizeof(buf_arr)};

        size_t len = 0;
        len += write_str(buf_rem(buf, len), "t");
        len += z_write_u64(buf_rem(buf, len), t->c.id);
        len += write_str(buf_rem(buf, len), ": vmc | ");
        len += z_write_u64(buf_rem(buf, len), head->rc);
        len += write_str(buf_rem(buf, len), " +1 | ");
        Bytes name = zGetTypeName(t->c.vm, OBJ_TYPEID(obj));
        len += write_str_len(buf_rem(buf, len), name.ptr, name.len);
        len += write_str(buf_rem(buf, len), ", ");
        len += z_write_ptr(buf_rem(buf, len), obj);
        z_log(t, buf_arr, len);
    }
#endif
    head->rc += 1;
#if TRACE
    owner->heap.c.refCounts += 1;
    owner->heap.c.numRetains += 1;
#endif
}

static inline TypeId getRefeeType(Value val) {
    return OBJ_TYPEID(VALUE_AS_HEAPOBJECT(val));
}

static inline uint32_t stackOffset(ZThread* t, Value* stack) {
    return ((uintptr_t)stack - (uintptr_t)t->c.stack_ptr) >> 3;
}

static inline bool isDynTypeCompat(u32 act_t, u32 cstr_rt) {
    bool cstr_ref = (cstr_rt & 0x80000000) != 0;
    u32 cstr_t = cstr_rt & 0x7fffffff;
    if (act_t == cstr_t) {
        return true;
    }
    if (!cstr_ref) {
        if (cstr_t == TYPE_OBJECT) {
            return true;
        }
    }
    return false;
}

static inline bool isTypeCompat(TypeId typeId, TypeId cstrType) {
    if (typeId == cstrType) {
        return true;
    }
    if (cstrType == TYPE_OBJECT) {
        return true;
    }
    return false;
}

static inline HeapObjectResult allocObjectInit(ZThread* t, TypeId typeId, u16 size) {
    // First slot holds the typeId and rc.
    HeapObjectResult res;
    if (size <= 4 * 8) {
#if !TRACE
        // `Heap.allocPoolObject`.
        HeapObject* obj = t->heap.c.free_head;
        if (LIKELY(obj != NULL)) {
            t->heap.c.free_head = obj->free_span.next;
            ObjectHeader* head = (ObjectHeader*)((intptr_t)obj - 8);
            head->meta = typeId;
            head->rc = 1;
            return (HeapObjectResult){ .obj = obj, .code = RES_SUCCESS };
        }
#endif
        res = zAllocPoolObject(t, typeId);
    } else {
        res = zAllocBigObject(t, typeId, size);
    }
    if (UNLIKELY(res.code != RES_SUCCESS)) {
        return res;
    }
    return res;
}

static inline String static_str(ZThread* t, u8* ptr, u32 len, bool ascii) {
    return (String){
        .buf = NULL,
        .ptr = ptr,
        .len = len | (ascii?(u64)1 << 63:0),
    };
}

// Exponentiation by squaring. Returns false when the result does not fit in an `int`.
static bool ipow(i64 b, i64 e, i64* out) {
    if (e < 0) {
        if (b == 1 && e == -1) {
            *out = 1;
        } else if (b == -1 && e == -1) {
            *out = -1;
        } else {
            *out = 0;
        }
        return true;
    }
    i64 result = 1;
    for (;;) {
        if (e & 1) {
            if (__builtin_mul_overflow(result, b, &result)) return false;
        }
        e >>= 1;
        if (!e) {
            break;
        }
        // Only squared while a higher bit of `e` remains, so the square is at most the result.
        if (__builtin_mul_overflow(b, b, &b)) return false;
    }
    *out = result;
    return true;
}

// The value of the low `bits` of a register as a signed integer. The bits above are undefined in a narrow int register.
static inline i64 sextBits(u64 v, u16 bits) {
    u8 ext = 64 - bits;
    return (i64)(v << ext) >> ext;
}

// Whether `v` fits in a signed integer of `bits`.
static inline bool fitsBits(i64 v, u16 bits) {
    if (bits >= 64) return true;
    i64 lim = (i64)1 << (bits - 1);
    return v >= -lim && v < lim;
}

// The message for a `suspend` (`await` false) or an `await` of the fiber `f` that cannot suspend (`ThreadC.no_suspend`).
// A global that a call put back adds `NO_SUSPEND_GLOBAL`, a list or a map adds 1 (`core.cy` `@no_suspend`).
#define NO_SUSPEND_GLOBAL (1u << 20)
static const char* noSuspendMsg(ZThread* t, Fiber* f, bool await) {
    u32 diff = t->c.no_suspend - f->no_suspend;
    if ((diff & (NO_SUSPEND_GLOBAL - 1)) == 0) {
        return await ? "Cannot await while a call finds the place of a global again to put its value back."
            : "Cannot suspend while a call finds the place of a global again to put its value back.";
    }
    return await ? "Cannot await while a list or a map runs the `hash`, `==`, `@copy` or `@deinit` of an element, or while `spawn` or `await` runs a `@send`."
        : "Cannot suspend while a list or a map runs the `hash`, `==`, `@copy` or `@deinit` of an element, or while `spawn` or `await` runs a `@send`.";
}

static void panicStaticMsg(ZThread* t, const char* msg) {
    t->c.panic_payload = (u64)(size_t)msg;
    t->c.panic_len = strlen(msg);
    t->c.panic_type = PANIC_STATIC_MSG;
    TRACEV(
        size_t len = strlen(msg);
        z_log(t, msg, len);
    );
}

static inline void panicDivisionByZero(ZThread* t) {
    panicStaticMsg(t, "Division by zero.");
}

static inline void panicIntOverflow(ZThread* t) {
    panicStaticMsg(t, "Integer overflow.");
}

// Converting NaN or a float outside of `i64` is undefined in C. `int(x)` panics for it instead.
static inline bool floatFitsInt(f64 val) {
    return val >= -9223372036854775808.0 && val < 9223372036854775808.0;
}

static inline void panicFloatToInt(ZThread* t) {
    panicStaticMsg(t, "The float is NaN or out of the range of `int`.");
}

// The body of a signed op that panics on overflow: `dst bits` operands after the inputs.
#define INT_OVF_BINOP(builtin) \
    u16 dst = pc[1]; \
    u16 bits = pc[4]; \
    i64 left = sextBits(stack[pc[2]], bits); \
    i64 right = sextBits(stack[pc[3]], bits); \
    i64 res; \
    if (builtin(left, right, &res) || !fitsBits(res, bits)) { \
        panicIntOverflow(t); \
        RETURN(RES_PANIC); \
    } \
    stack[dst] = BITCAST(u64, res); \
    pc += 5; \
    NEXT();

static inline void panicOutOfBounds(ZThread* t) {
    panicStaticMsg(t, "Out of bounds.");
}

static inline void panicExpectedInteger(ZThread* t) {
    panicStaticMsg(t, "Expected an integer operand.");
}

static Value buildGenCallInfo(bool cont, u8 call_inst_off, u8 stack_size) {
    return ((u8)cont) | (call_inst_off << 1) | (stack_size << 8) | (3 << 16);
}

Inst fiber_end_code[1] = { CodeFIBER_END };

// Leaves the running fiber `f` with `status` and continues in the context that resumed it.
#define FIBER_SWITCH_OUT(f, status) \
    do { \
        f->stack_ptr = t->c.stack_ptr; \
        f->stack_len = t->c.stack_len; \
        f->state = status; \
        t->c.stack_ptr = f->prev_stack_ptr; \
        t->c.stack_len = f->prev_stack_len; \
        t->c.stack_end = f->prev_stack_ptr + f->prev_stack_len; \
        t->c.cur_fiber = f->prev_fiber; \
        stack = f->prev_fp; \
        pc = f->prev_pc; \
        stack[f->prev_dst] = status; \
    } while (false)

#define RETURN(code) \
    do { \
        t->c.pc = pc; \
        t->c.fp = stack; \
        return code; \
    } while (false)

// Stops the eval when the host asked for it (`cl_vm_interrupt`) or the fuel ran out.
// Placed at loop back edges and calls, which every long-running program passes through.
#define CHECKPOINT() \
    do { \
        if (UNLIKELY(*(volatile u8*)t->c.interrupt || --t->c.fuel < 0)) { \
            RETURN(RES_INTERRUPT); \
        } \
    } while (false)

// Goes on at the bytecode `callee`, whose frame is at `base` (`Thread.callPtrInst`). A function starts with `CHK_STK`.
// Running it here saves a dispatch.
#define CALL_FUNC(callee, base, inst_len) \
    do { \
        uintptr_t ret_fp = (uintptr_t)stack; \
        stack += (base); \
        stack[0] = VALUE_CALLINFO(false, (inst_len), 0); \
        stack[1] = (uintptr_t)(pc + (inst_len)); \
        stack[2] = ret_fp; \
        pc = (Inst*)(uintptr_t)(callee); \
        NEXT(); \
    } while (false)

// The two forms of a comparison with a jump. The end of a loop runs the checkpoint in both directions: the test at the
// start of the loop would have come after a backward `JUMP`, which is a checkpoint too.
#define COND_JUMP(name, test) \
    CASE(J_##name): { \
        if (test) { \
            pc += pc[3]; \
            NEXT(); \
        } \
        pc += 4; \
        NEXT(); \
    } \
    CASE(LOOP_##name): { \
        CHECKPOINT(); \
        if (test) { \
            pc -= pc[3]; \
            NEXT(); \
        } \
        pc += 4; \
        NEXT(); \
    }

#define INTEGER_UNOP(...) \
    u16 dst = pc[1]; \
    i64 val = BITCAST(i64, stack[pc[2]]); \
    /* Body... */ \
    __VA_ARGS__; \
    pc += 3; \
    NEXT(); \

#define INTEGER_BINOP(...) \
    u16 dst = pc[1]; \
    i64 left = BITCAST(i64, stack[pc[2]]); \
    i64 right = BITCAST(i64, stack[pc[3]]); \
    /* Body... */ \
    __VA_ARGS__; \
    pc += 4; \
    NEXT();

#define UINT_BINOP(...) \
    u16 dst = pc[1]; \
    u64 left = stack[pc[2]]; \
    u64 right = stack[pc[3]]; \
    /* Body... */ \
    __VA_ARGS__; \
    pc += 4; \
    NEXT();

#define FLOAT_UNOP(...) \
    u16 dst = pc[1]; \
    f64 val = VALUE_AS_FLOAT(stack[pc[2]]); \
    /* Body... */ \
    __VA_ARGS__; \
    pc += 3; \
    NEXT();

#define FLOAT_BINOP(...) \
    u16 dst = pc[1]; \
    f64 left = VALUE_AS_FLOAT(stack[pc[2]]); \
    f64 right = VALUE_AS_FLOAT(stack[pc[3]]); \
    /* Body... */ \
    __VA_ARGS__; \
    pc += 4; \
    NEXT();

#define F32_UNOP(...) \
    u16 dst = pc[1]; \
    f32 val = *(f32*)&stack[pc[2]]; \
    /* Body... */ \
    __VA_ARGS__; \
    pc += 3; \
    NEXT();

#define F32_BINOP(...) \
    u16 dst = pc[1]; \
    f32 left = *(f32*)&stack[pc[2]]; \
    f32 right = *(f32*)&stack[pc[3]]; \
    /* Body... */ \
    __VA_ARGS__; \
    pc += 4; \
    NEXT();

ResultCode execBytecode(ZThread* t) {
    #define READ_U32(offset) ((uint32_t)pc[offset] | ((uint32_t)pc[offset+1] << 16))
    #define READ_U48(offset) ((uint64_t)pc[offset] | ((uint64_t)pc[offset+1] << 16) | ((uint64_t)pc[offset+2] << 32))
    #define READ_U64(offset) ((uint64_t)pc[offset] | ((uint64_t)pc[offset+1] << 16) | ((uint64_t)pc[offset+2] << 32) | ((uint64_t)pc[offset+3] << 48))

#if TRACE
    #define PRE_TRACE() \
        /* Stop at call depth. */ \
        /* if (vm->c.trace_indent > 15) zFatal(); */ \
        t->c.trace->opCounts[*(u8*)pc].count += 1; \
        t->c.trace->totalOpCounts += 1; \
        t->heap.c.ctx = (u64)pc; \
        /* Persist context before each inst for segfault/internal panic reporting */ \
        t->c.trace_pc = pc; \
        t->c.trace_fp = stack; \
        if (clVerbose && TRACE_DUMP_OPS) { \
            z_dump_thread_inst(t, pc); \
        }
    #define DUMP_OP() \
        if (clVerbose) { \
            if (!TRACE_DUMP_OPS) { \
                z_dump_thread_inst(t, pc); \
            } \
        }
#else
    #define PRE_TRACE()
    #define DUMP_OP()
#endif
#if CGOTO
    #define JENTRY(op) &&Code_##op
    static void* jumpTable[] = {
        JENTRY(CONST_64),
        JENTRY(CONST_STR),
        JENTRY(CONST_16S),
        JENTRY(CONST_16),
        JENTRY(CONST_32),
        JENTRY(True),
        JENTRY(False),
        JENTRY(LNOT),
        JENTRY(IsZero),
        JENTRY(MOV),
        JENTRY(MOV_2),
        JENTRY(MOV_3),
        JENTRY(MOV_4),
        JENTRY(MOV_N),
        // JENTRY(SetIndexList),
        // JENTRY(SetIndexMap),
        // JENTRY(IndexList),
        // JENTRY(IndexMap),
        // JENTRY(AppendList),
        // JENTRY(List),
        // JENTRY(Map),
        // JENTRY(SliceList),
        JENTRY(JUMP_F),
        JENTRY(JUMP_T),
        JENTRY(JUMP),
        JENTRY(J_LT),
        JENTRY(J_LE),
        JENTRY(J_ULT),
        JENTRY(J_ULE),
        JENTRY(J_EQ),
        JENTRY(J_NE),
        JENTRY(J_LT_K),
        JENTRY(J_GE_K),
        JENTRY(J_ULT_K),
        JENTRY(J_UGE_K),
        JENTRY(J_EQ_K),
        JENTRY(J_NE_K),
        JENTRY(J_EQ_8),
        JENTRY(J_NE_8),
        JENTRY(J_EQ_8K),
        JENTRY(J_NE_8K),
        JENTRY(J_FLT),
        JENTRY(J_FLE),
        JENTRY(J_FNLT),
        JENTRY(J_FNLE),
        JENTRY(J_FEQ),
        JENTRY(J_FNE),
        JENTRY(LOOP_LT),
        JENTRY(LOOP_LE),
        JENTRY(LOOP_ULT),
        JENTRY(LOOP_ULE),
        JENTRY(LOOP_EQ),
        JENTRY(LOOP_NE),
        JENTRY(LOOP_LT_K),
        JENTRY(LOOP_GE_K),
        JENTRY(LOOP_ULT_K),
        JENTRY(LOOP_UGE_K),
        JENTRY(LOOP_EQ_K),
        JENTRY(LOOP_NE_K),
        JENTRY(LOOP_EQ_8),
        JENTRY(LOOP_NE_8),
        JENTRY(LOOP_EQ_8K),
        JENTRY(LOOP_NE_8K),
        JENTRY(LOOP_FLT),
        JENTRY(LOOP_FLE),
        JENTRY(LOOP_FNLT),
        JENTRY(LOOP_FNLE),
        JENTRY(LOOP_FEQ),
        JENTRY(LOOP_FNE),
        JENTRY(LOOP_T),
        JENTRY(LOOP_F),
        JENTRY(ReleaseOpt),
        JENTRY(Release),
        JENTRY(DTOR_STR),
        JENTRY(COPY_STR),
        JENTRY(DTOR_STR_L),
        JENTRY(COPY_STR_L),
        JENTRY(CHK_STK),
        JENTRY(CALL),
        JENTRY(CALL_HOST),
        JENTRY(CALL_TRAIT),
        JENTRY(RET_0),
        JENTRY(RET),
        JENTRY(RET_N),
        JENTRY(CALL_PTR),
        JENTRY(CALL_UNION),
        JENTRY(LOAD_8),
        JENTRY(LOAD_16),
        JENTRY(LOAD_32),
        JENTRY(LOAD_64),
        JENTRY(LOAD_2W),
        JENTRY(LOAD_3W),
        JENTRY(LOAD_4W),
        JENTRY(LOAD_N),
        JENTRY(LOAD_8X),
        JENTRY(LOAD_64X),
        JENTRY(CLOSURE),
        JENTRY(CMP_8),
        JENTRY(CMP),
        JENTRY(CMP_STR),
        JENTRY(STR_LEN),
        JENTRY(STR_BYTE),
        JENTRY(STR_ORDER),
        JENTRY(FEQ32),
        JENTRY(FLT32),
        JENTRY(FGT32),
        JENTRY(FLE32),
        JENTRY(FGE32),
        JENTRY(FADD32),
        JENTRY(FSUB32),
        JENTRY(FMUL32),
        JENTRY(FDIV32),
        JENTRY(FMOD32),
        JENTRY(FNEG32),
        JENTRY(FEQ),
        JENTRY(FLT),
        JENTRY(FGT),
        JENTRY(FLE),
        JENTRY(FGE),
        JENTRY(LT),
        JENTRY(GT),
        JENTRY(LE),
        JENTRY(GE),
        JENTRY(ULT),
        JENTRY(UGT),
        JENTRY(ULE),
        JENTRY(UGE),
        JENTRY(FADD),
        JENTRY(FSUB),
        JENTRY(FMUL),
        JENTRY(FDIV),
        JENTRY(FMOD),
        JENTRY(FNEG),
        JENTRY(NEW),
        JENTRY(Trait),
        JENTRY(ADDR),
        JENTRY(UnwrapAddr),
        JENTRY(UnwrapNZ),
        JENTRY(STORE_8),
        JENTRY(STORE_16),
        JENTRY(STORE_32),
        JENTRY(STORE_64),
        JENTRY(STORE_2W),
        JENTRY(STORE_3W),
        JENTRY(STORE_4W),
        JENTRY(STORE_N),
        JENTRY(STORE_8X),
        JENTRY(STORE_64X),
        JENTRY(MEMSETZ),
        JENTRY(RET_GEN),
        JENTRY(RET_Y),
        JENTRY(GEN_NEXT),
        JENTRY(GEN_END),
        JENTRY(FIBER_RESUME),
        JENTRY(SUSPEND),
        JENTRY(FIBER_END),
        JENTRY(AWAIT),
        JENTRY(RetainNZ),
        JENTRY(Retain),
        JENTRY(Captured),
        JENTRY(Cast),
        JENTRY(CastAbstract),
        JENTRY(AND),
        JENTRY(And64),
        JENTRY(OR),
        JENTRY(XOR),
        JENTRY(NOT),
        JENTRY(LSL),
        JENTRY(LSR),
        JENTRY(ASR),
        JENTRY(Add),
        JENTRY(AddI16),
        JENTRY(AddMulI16),
        JENTRY(Sub),
        JENTRY(IMUL),
        JENTRY(MUL),
        JENTRY(IDIV),
        JENTRY(DIV),
        JENTRY(Pow),
        JENTRY(IMOD),
        JENTRY(MOD),
        JENTRY(Neg),
        JENTRY(AddOvf),
        JENTRY(SubOvf),
        JENTRY(MulOvf),
        JENTRY(AddI16Ovf),
        JENTRY(MulI16Ovf),
        JENTRY(IDIV_K),
        JENTRY(IMOD_K),
        JENTRY(LSL_K),
        JENTRY(LSR_K),
        JENTRY(NegOvf),
        JENTRY(ZEXT),
        JENTRY(SEXT),
        JENTRY(F2I),
        JENTRY(F32_2I),
        JENTRY(I2F),
        JENTRY(I2F32),
        JENTRY(U2F),
        JENTRY(U2F32),
        JENTRY(FABS),
        JENTRY(F32ABS),
        JENTRY(FN_VM),
        JENTRY(FN_HOST),
        JENTRY(FN_UNION),
        JENTRY(ExternFunc),
        JENTRY(CHK_ERR_SET),
        JENTRY(GLOBAL_ADDR),
        JENTRY(LOOP_INC_LT),
        JENTRY(ReleaseOnly),
        JENTRY(FREE_OBJECT),
        JENTRY(BORROW_MARK),
        JENTRY(BORROW_MARK_DYN),
        JENTRY(BORROW_END),
        JENTRY(BORROW_CHECK),
        JENTRY(NOP32),
        JENTRY(NOPS),
        JENTRY(TRAP),
        JENTRY(TRAP_DEBUG),
        JENTRY(END),
    };
    STATIC_ASSERT(sizeof(jumpTable) == (CodeEND + 1) * sizeof(void*), JUMP_TABLE_INCOMPLETE);
    #define CASE(op) Code_##op
    #define NEXT() \
        do { \
            PRE_TRACE(); \
            goto *jumpTable[*(u8*)pc]; \
        } while (false)
#else
    // case name matches enum.
    #define CASE(op) case Code##op
    #define NEXT() \
        do { \
            PRE_TRACE(); \
            goto beginSwitch \
        } while (false)
#endif

    register Inst* pc; 
    register Value* stack;

    pc = t->c.pc;
    stack = t->c.fp;

#if CGOTO
    // Goto first instruction.
    NEXT();
#else 
beginSwitch:
    switch ((OpCode)*(u8*)pc) {
#endif
    CASE(CONST_64): {
        u16 dst = pc[1];
        stack[dst] = READ_U64(2);
        pc += 6;
        NEXT();
    }
    CASE(CONST_STR): {
        u16 dst = pc[1];
        u64 ptr_len = READ_U64(2);
        u8* ptr = (u8*)(ptr_len & 0xffffffffffff);
        u32 len = ptr_len >> 48;
        bool ascii = pc[6];
        String res = static_str(t, ptr, len, ascii);
        *(String*)&stack[dst] = res;
        pc += 7;
        NEXT();
    }
    CASE(CONST_16S): {
        i64 i = (i64)(i16)pc[2];
        stack[pc[1]] = BITCAST(u64, i);
        pc += 3;
        NEXT();
    }
    CASE(CONST_16): {
        u16 val = pc[2];
        stack[pc[1]] = val;
        pc += 3;
        NEXT();
    }
    CASE(CONST_32): {
        u32 val = READ_U32(2);
        *(u32*)(stack + pc[1]) = val;
        pc += 4;
        NEXT();
    }
    CASE(True): {
        stack[pc[1]] = true;
        pc += 2;
        NEXT();
    }
    CASE(False): {
        stack[pc[1]] = false;
        pc += 2;
        NEXT();
    }
    CASE(LNOT): {
        stack[pc[1]] = !(*(bool*)&stack[pc[2]]);
        pc += 3;
        NEXT();
    }
    CASE(IsZero): {
        u16 dst = pc[1];
        u64 val = stack[pc[2]];
        stack[dst] = val == 0;
        pc += 3;
        NEXT();
    }
    CASE(MOV): {
        stack[pc[1]] = stack[pc[2]];
        pc += 3;
        NEXT();
    }
    CASE(MOV_2): {
        u16 dst = pc[1];
        u16 src = pc[2];
        stack[dst] = stack[src];
        stack[dst+1] = stack[src+1];
        pc += 3;
        NEXT();
    }
    CASE(MOV_3): {
        u16 dst = pc[1];
        u16 src = pc[2];
        stack[dst] = stack[src];
        stack[dst+1] = stack[src+1];
        stack[dst+2] = stack[src+2];
        pc += 3;
        NEXT();
    }
    CASE(MOV_4): {
        u16 dst = pc[1];
        u16 src = pc[2];
        stack[dst] = stack[src];
        stack[dst+1] = stack[src+1];
        stack[dst+2] = stack[src+2];
        stack[dst+3] = stack[src+3];
        pc += 3;
        NEXT();
    }
    CASE(MOV_N): {
        u16 dst = pc[1];
        u16 src = pc[2];
        u16 n = pc[3];
        memcpy(stack + dst, stack + src, 8 * n);
        pc += 4;
        NEXT();
    }
    // CASE(SetIndexList): {
    //     Value listv = stack[pc[1]];
    //     Value index = stack[pc[2]];
    //     Value right = stack[pc[3]];
    //     HeapObject* listo = VALUE_AS_HEAPOBJECT(listv);

    //     i64 idx = VALUE_AS_INTEGER(index);
    //     if (idx >= 0 && idx < listo->list.list.len) {
    //         Value existing = ((Value*)listo->list.list.buf)[idx];
    //         release(vm, existing);
    //         retain(vm, right);
    //         ((Value*)listo->list.list.buf)[idx] = right;
    //         stack[pc[4]] = VALUE_VOID;
    //         pc += 5;
    //         NEXT();
    //     } else {
    //         panicOutOfBounds(vm);
    //         RETURN(RES_PANIC);
    //     }
    // }
    // CASE(SetIndexMap): {
    //     Value mapv = stack[pc[1]];
    //     Value index = stack[pc[2]];
    //     Value right = stack[pc[3]];
    //     Map* mapo = (Map*)VALUE_AS_HEAPOBJECT(mapv);
    //     ResultCode code = zMapSet(vm, mapo, index, right);
    //     if (LIKELY(code == RES_SUCCESS)) {
    //         stack[pc[4]] = VALUE_VOID;
    //         pc += 5;
    //         NEXT();
    //     }
    //     RETURN(code);
    // }
    // CASE(IndexList): {
    //     Value listv = stack[pc[1]];
    //     Value index = stack[pc[2]];
    //     HeapObject* listo = VALUE_AS_HEAPOBJECT(listv);

    //     i64 idx = VALUE_AS_INTEGER(index);
    //     if (idx >= 0 && idx < listo->list.list.len) {
    //         Value val = ((Value*)listo->list.list.buf)[idx];
    //         retain(vm, val);
    //         stack[pc[3]] = val;
    //         pc += 4;
    //         NEXT();
    //     } else {
    //         panicOutOfBounds(vm);
    //         RETURN(RES_PANIC);
    //     }
    // }
    // CASE(IndexMap): {
    //     Value mapv = stack[pc[1]];
    //     Value index = stack[pc[2]];
    //     HeapObject* mapo = VALUE_AS_HEAPOBJECT(mapv);
    //     bool found;
    //     Value val = zValueMapGet(&mapo->map.inner, index, &found);
    //     if (found) {
    //         retain(vm, val);
    //         stack[pc[3]] = val;
    //     } else {
    //         panicFieldMissing(vm);
    //         RETURN(RES_PANIC);
    //     }
    //     pc += 4;
    //     NEXT();
    // }
    // CASE(AppendList): {
    //     Value listv = stack[pc[1]];
    //     Value itemv = stack[pc[2]];

    //     HeapObject* listo = VALUE_AS_HEAPOBJECT(listv);

    //     size_t len = listo->list.list.len;
    //     if (len == listo->list.list.cap) {
    //         // ensure cap.
    //         ResultCode code = zEnsureListCap(vm, &listo->list.list, len + 1);
    //         if (code != RES_SUCCESS) {
    //             RETURN(code);
    //         }
    //     }

    //     retain(vm, itemv);
    //     ((Value*)listo->list.list.buf)[len] = itemv;
    //     listo->list.list.len = len + 1;
    //     stack[pc[3]] = VALUE_VOID;

    //     pc += 4;
    //     NEXT();
    // }
    // CASE(List): {
    //     u8 startLocal = pc[1];
    //     u8 numElems = pc[2];
    //     u16 type_id = pc[3];
    //     ValueResult res = zAllocList(vm, type_id, stack + startLocal, numElems);
    //     if (UNLIKELY(res.code != RES_SUCCESS)) {
    //         RETURN(res.code);
    //     }
    //     stack[pc[5]] = res.val;
    //     pc += 6;
    //     NEXT();
    // }
    // CASE(SliceList): {
    //     Value listv = stack[pc[1]];
    //     Value rangev = stack[pc[2]];
    //     HeapObject* listo = VALUE_AS_HEAPOBJECT(listv);
    //     HeapObject* rangeo = VALUE_AS_HEAPOBJECT(rangev);

    //     i64 start = rangeo->range.start;
    //     if (start < 0) {
    //         panicOutOfBounds(vm);
    //         RETURN(RES_PANIC);
    //     }

    //     i64 end = rangeo->range.end;
    //     if (end > listo->list.list.len) {
    //         panicOutOfBounds(vm);
    //         RETURN(RES_PANIC);
    //     }

    //     if (end < start) {
    //         panicOutOfBounds(vm);
    //         RETURN(RES_PANIC);
    //     }

    //     Value* elems = ((Value*)listo->list.list.buf);
    //     for (int i = start; i < end; i += 1) {
    //         retain(vm, elems[i]);
    //     }
    //     ValueResult res = zAllocList(vm, OBJ_TYPEID(listo), elems + start, end - start);
    //     if (UNLIKELY(res.code != RES_SUCCESS)) {
    //         RETURN(res.code);
    //     }
    //     stack[pc[3]] = res.val;
    //     pc += 4;
    //     NEXT();
    // }
    CASE(JUMP_F): {
        if (*(bool*)&stack[pc[1]]) {
            pc += 3;
        } else {
            pc += pc[2];
        }
        NEXT();
    }
    CASE(JUMP_T): {
        if (*(bool*)&stack[pc[1]]) {
            pc += pc[2];
        } else {
            pc += 3;
        }
        NEXT();
    }
    CASE(JUMP): {
        int16_t offset = (int16_t)pc[1];
        if (offset <= 0) {
            CHECKPOINT();
        }
        pc += offset;
        NEXT();
    }
    // `J_x left right offset` compares two registers, or a register and an immediate (`_K`), and jumps forward.
    // `FNLT` · `FNLE` are not `FLE` · `FLT` with the operands swapped: they also jump for a NaN.
    COND_JUMP(LT, (i64)stack[pc[1]] < (i64)stack[pc[2]])
    COND_JUMP(LE, (i64)stack[pc[1]] <= (i64)stack[pc[2]])
    COND_JUMP(ULT, stack[pc[1]] < stack[pc[2]])
    COND_JUMP(ULE, stack[pc[1]] <= stack[pc[2]])
    COND_JUMP(EQ, stack[pc[1]] == stack[pc[2]])
    COND_JUMP(NE, stack[pc[1]] != stack[pc[2]])
    COND_JUMP(LT_K, (i64)stack[pc[1]] < (i64)(i16)pc[2])
    COND_JUMP(GE_K, (i64)stack[pc[1]] >= (i64)(i16)pc[2])
    COND_JUMP(ULT_K, stack[pc[1]] < (u64)pc[2])
    COND_JUMP(UGE_K, stack[pc[1]] >= (u64)pc[2])
    COND_JUMP(EQ_K, (i64)stack[pc[1]] == (i64)(i16)pc[2])
    COND_JUMP(NE_K, (i64)stack[pc[1]] != (i64)(i16)pc[2])
    COND_JUMP(EQ_8, (u8)stack[pc[1]] == (u8)stack[pc[2]])
    COND_JUMP(NE_8, (u8)stack[pc[1]] != (u8)stack[pc[2]])
    COND_JUMP(EQ_8K, (u8)stack[pc[1]] == (u8)pc[2])
    COND_JUMP(NE_8K, (u8)stack[pc[1]] != (u8)pc[2])
    COND_JUMP(FLT, (VALUE_AS_FLOAT(stack[pc[1]]) < VALUE_AS_FLOAT(stack[pc[2]])))
    COND_JUMP(FLE, (VALUE_AS_FLOAT(stack[pc[1]]) <= VALUE_AS_FLOAT(stack[pc[2]])))
    COND_JUMP(FNLT, !(VALUE_AS_FLOAT(stack[pc[1]]) < VALUE_AS_FLOAT(stack[pc[2]])))
    COND_JUMP(FNLE, !(VALUE_AS_FLOAT(stack[pc[1]]) <= VALUE_AS_FLOAT(stack[pc[2]])))
    COND_JUMP(FEQ, (VALUE_AS_FLOAT(stack[pc[1]]) == VALUE_AS_FLOAT(stack[pc[2]])))
    COND_JUMP(FNE, (VALUE_AS_FLOAT(stack[pc[1]]) != VALUE_AS_FLOAT(stack[pc[2]])))
    CASE(LOOP_T): {
        CHECKPOINT();
        if (*(bool*)&stack[pc[1]]) {
            pc -= pc[2];
            NEXT();
        }
        pc += 3;
        NEXT();
    }
    CASE(LOOP_F): {
        CHECKPOINT();
        if (!*(bool*)&stack[pc[1]]) {
            pc -= pc[2];
            NEXT();
        }
        pc += 3;
        NEXT();
    }
    CASE(ReleaseOpt): {
        // The option is a pointer: on wasm32 only the lower half of the register is its value.
        if ((uintptr_t)stack[pc[1]] == 0) {
            pc += pc[2];
            NEXT();
        }
        if (!releaseOnly(t, (HeapObject*)stack[pc[1]])) {
            pc += pc[2];
            NEXT();
        }
        pc += 3;
        NEXT();
    }
    CASE(Release): {
        if (!releaseOnly(t, (HeapObject*)(size_t)stack[pc[1]])) {
            pc += pc[2];
            NEXT();
        }
        pc += 3;
        NEXT();
    }
    CASE(LOOP_INC_LT): {
        // The checkpoint comes first: an eval that goes on after it runs the instruction again.
        CHECKPOINT();
        i64 next = (i64)(stack[pc[1]] + 1);
        stack[pc[1]] = (u64)next;
        if (LIKELY(next < (i64)stack[pc[2]])) {
            pc -= pc[3];
            NEXT();
        }
        pc += 4;
        NEXT();
    }
    CASE(ReleaseOnly): {
        stack[pc[1]] = releaseOnly(t, (HeapObject*)(size_t)stack[pc[2]]);
        pc += 3;
        NEXT();
    }
    CASE(FREE_OBJECT): {
        freeObject(t, (HeapObject*)(size_t)stack[pc[1]], (size_t)stack[pc[2]]);
        pc += 3;
        NEXT();
    }
    CASE(BORROW_MARK): {
        u64 what = READ_U64(5);
        u16 flags = pc[4];
        // A mark that is only checked (`mir.MarkFlags.check_only`) has nothing to check without an exclusive mark.
        if (LIKELY((flags & 16) != 0 && t->c.marks_ex == 0)) {
            stack[pc[1]] = 0;
            pc += 9;
            NEXT();
        }
        // A shared mark can only conflict with an exclusive one.
        if (LIKELY((flags & 1) == 0 && t->c.marks_ex == 0 && t->c.marks_len < t->c.marks_cap)) {
            BorrowMark* m = &t->c.marks[t->c.marks_len];
            t->c.marks_len += 1;
            i64 id = t->c.next_mark;
            t->c.next_mark += 1;
            m->id = id;
            m->addr = (size_t)stack[pc[2]];
            m->size = (size_t)stack[pc[3]];
            m->what_ptr = (const u8*)(size_t)(what & 0xffffffffffff);
            m->what_len = what >> 48;
            m->ex = false;
            m->local = (flags & 2) != 0;
            m->entry = (flags & 4) != 0;
            m->own = false;
            stack[pc[1]] = BITCAST(u64, id);
            pc += 9;
            NEXT();
        }
        i64 id = zBorrowMark(t, stack[pc[2]], stack[pc[3]], pc[4], (u8*)(size_t)(what & 0xffffffffffff), what >> 48);
        if (UNLIKELY(id == 0)) {
            RETURN(RES_PANIC);
        }
        stack[pc[1]] = BITCAST(u64, id);
        pc += 9;
        NEXT();
    }
    CASE(BORROW_MARK_DYN): {
        u64 what = READ_U64(3);
        // A shared mark, as in BORROW_MARK.
        if (LIKELY(t->c.marks_ex == 0 && t->c.marks_len < t->c.marks_cap)) {
            HeapObject* obj = (HeapObject*)(size_t)stack[pc[2]];
            size_t size = zDynSize(t, obj);
            BorrowMark* m = &t->c.marks[t->c.marks_len];
            t->c.marks_len += 1;
            i64 id = t->c.next_mark;
            t->c.next_mark += 1;
            m->id = id;
            m->addr = (size_t)obj;
            m->size = size;
            m->what_ptr = (const u8*)(size_t)(what & 0xffffffffffff);
            m->what_len = what >> 48;
            m->ex = false;
            m->local = false;
            m->entry = false;
            m->own = false;
            stack[pc[1]] = BITCAST(u64, id);
            pc += 7;
            NEXT();
        }
        i64 id = zBorrowMarkDyn(t, (HeapObject*)(size_t)stack[pc[2]], (u8*)(size_t)(what & 0xffffffffffff), what >> 48);
        if (UNLIKELY(id == 0)) {
            RETURN(RES_PANIC);
        }
        stack[pc[1]] = BITCAST(u64, id);
        pc += 7;
        NEXT();
    }
    CASE(BORROW_END): {
        i64 id = VALUE_AS_INTEGER(stack[pc[1]]);
        u32 len = t->c.marks_len;
        if (LIKELY(len > 0 && t->c.marks[len - 1].id == id)) {
            if (t->c.marks[len - 1].ex) t->c.marks_ex -= 1;
            t->c.marks_len = len - 1;
        } else if (id != 0) {
            zBorrowEnd(t, id);
        }
        pc += 2;
        NEXT();
    }
    CASE(BORROW_CHECK): {
        if (UNLIKELY(t->c.marks_len != 0)) {
            u64 what = READ_U64(3);
            if (!zBorrowCheck(t, stack[pc[1]], stack[pc[2]], (u8*)(size_t)(what & 0xffffffffffff), what >> 48)) {
                RETURN(RES_PANIC);
            }
        }
        pc += 7;
        NEXT();
    }
    CASE(DTOR_STR): {
        String* str = (String*)stack[pc[1]];
        if (str->buf != 0) {
            Buffer* buf = (Buffer*)str->buf;
            release(t, (HeapObject*)buf);
        }
        pc += 2;
        NEXT();
    }
    CASE(COPY_STR): {
        String val = *(String*)stack[pc[2]];
        if (val.buf != 0) {
            retain(t, (HeapObject*)val.buf);
        }
        *(String*)(stack + pc[1]) = val;
        pc += 3;
        NEXT();
    }
    // `DTOR_STR` and `COPY_STR` of a string in the registers of this frame.
    CASE(DTOR_STR_L): {
        String* str = (String*)(stack + pc[1]);
        if (str->buf != 0) {
            release(t, (HeapObject*)str->buf);
        }
        pc += 2;
        NEXT();
    }
    CASE(COPY_STR_L): {
        String val = *(String*)(stack + pc[2]);
        if (val.buf != 0) {
            retain(t, (HeapObject*)val.buf);
        }
        *(String*)(stack + pc[1]) = val;
        pc += 3;
        NEXT();
    }
    CASE(CHK_STK): {
#if !TRACE
    check_stack:;
#endif
        u16 ret_size = pc[1];
        u16 frame_size = pc[2];
        // Update fp before stack check so it can be reliably at ret.
        stack -= ret_size;

        // NOTE: Don't zero the ret memory since the parameters may depend on it.
        // e.g. a = foo(&a)
        
        if (stack + frame_size >= t->c.stack_end) {
            RETURN(RES_STACK_OVERFLOW);
        }
        pc += 3;
        NEXT();
    }
    CASE(CALL): {
        DUMP_OP()
        CHECKPOINT();
        u16 base = pc[1];
        uintptr_t ret_fp = (uintptr_t)stack;
        stack += base;
        stack[0] = VALUE_CALLINFO(false, CALL_INST_LEN, 0);
        stack[1] = (uintptr_t)(pc + CALL_INST_LEN);
        stack[2] = ret_fp;
        pc = (Inst*)READ_U48(2);
#if !TRACE
        // A function starts with `CHK_STK`. Running it here saves a dispatch.
        if (LIKELY(*(u8*)pc == CodeCHK_STK)) {
            goto check_stack;
        }
#endif
        NEXT();
    }
    CASE(CALL_HOST): {
        DUMP_OP()
        u16 base = pc[1];

        t->c.pc = NULL;
        t->c.fp = stack + base;
#if TRACE
        t->c.trace_pc = NULL;
        t->c.trace_fp = stack + base;
#endif

        stack[base] = VALUE_HOSTCALLINFO(false);
        stack[base+1] = (Value)pc;
        stack[base+2] = (Value)stack;

        // The parameters start after the call info. `cl_thread_ret` sets the same.
        t->c.fp_end = stack + base + 4;
        HostFn fn = (HostFn)READ_U48(2);
        // A host function can run the VM again (a C callback into a Cyber function), which can move the stack.
        size_t fp_off = stack - t->c.stack_ptr;
        Ret res = fn(t);
        stack = t->c.stack_ptr + fp_off;
        if (t->c.host_alloc_failed) {
            res = zHostCallResult(t, res);
        }
        if (res != 0) {
            if (res == RET_AWAIT) {
                // A builtin suspended the eval (`@await_any`). A resume runs this call again: its arguments
                // are still in their registers.
                RETURN(RES_AWAIT);
            }
            if (res == RET_FIBER_AWAIT) {
                // A builtin suspended the running fiber. It recorded what the fiber waits for.
                Fiber* f = t->c.cur_fiber;
                if (f->no_suspend != t->c.no_suspend) {
                    panicStaticMsg(t, noSuspendMsg(t, f, true));
                    RETURN(RES_PANIC);
                }
                if (f->await_len > 0) {
                    ResultCode code = zFiberRegisterWait(t, f);
                    if (code != RES_SUCCESS) {
                        RETURN(code);
                    }
                }
                f->pc = pc;
                f->fp = stack;
                FIBER_SWITCH_OUT(f, FIBER_SUSPENDED);
                NEXT();
            }
            RETURN(RES_PANIC);
        }
        // A stop can come during the call, as in a C callback that returned zeroes to C (`host_call_func`). Stop
        // here, since the next instruction would use the result. The fuel was counted at the checkpoint before the
        // call.
        if (UNLIKELY(*(volatile u8*)t->c.interrupt || t->c.fuel < 0)) {
            RETURN(RES_INTERRUPT);
        }
        pc += CALL_INST_LEN;
        NEXT();
    }
    CASE(CALL_TRAIT): {
        DUMP_OP()
        CHECKPOINT();
        u16 base = pc[1];
        u16 vtable_idx = pc[2];
        u64 callee = t->c.vm->c.vtables[stack[base + 3]].ptr[vtable_idx];
        if (LIKELY((callee >> 63) == 0)) {
            CALL_FUNC(callee, base, CALL_TRAIT_INST_LEN);
        }
        PcFpResult res = zCallTrait(t, pc, stack, vtable_idx, base);
        if (res.code != RES_SUCCESS) {
            RETURN(res.code);
        }
        pc = res.pc;
        stack = res.fp;
        NEXT();
    }
    CASE(RET_0): {
        DUMP_OP()
        pc = (Inst*)stack[1];
        stack = (Value*)stack[2];
        NEXT();
    }
    CASE(RET): {
        DUMP_OP()
        pc = (Inst*)stack[2];
        stack = (Value*)stack[3];
        NEXT();
    }
    CASE(RET_N): {
        DUMP_OP()
        u16 ret_size = pc[1];
        pc = (Inst*)stack[ret_size+1];
        stack = (Value*)stack[ret_size+2];
        NEXT();
    }
    CASE(CALL_PTR): {
        DUMP_OP()
        CHECKPOINT();
        u16 base = pc[1];
        u64 callee = stack[base + 3];
        if (LIKELY((callee >> 63) == 0)) {
            CALL_FUNC(callee, base, CALL_PTR_INST_LEN);
        }

        PcFpResult res = zCallPtr(t, pc, stack, base);
        if (LIKELY(res.code == RES_SUCCESS)) {
            pc = res.pc;
            stack = res.fp;
            NEXT();
        }
        RETURN(res.code);
    }
    CASE(CALL_UNION): {
        DUMP_OP()
        CHECKPOINT();
        u16 base = pc[1];
        FuncUnion* func = (FuncUnion*)(size_t)stack[base + 3];
        // The address of the bytecode is at the same place for a function and a closure.
        if (LIKELY(func->kind != FUNC_UNION_HOST)) {
            CALL_FUNC(func->data.bc.pc, base, CALL_UNION_INST_LEN);
        }

        PcFpResult res = zCallUnion(t, pc, stack, base);
        if (LIKELY(res.code == RES_SUCCESS)) {
            pc = res.pc;
            stack = res.fp;
            NEXT();
        }
        RETURN(res.code);
    }
    CASE(LOAD_8): {
        u16 dst = pc[1];
        u8* ptr = (u8*)stack[pc[2]];
        u16 offset = pc[3];
        stack[dst] = *(ptr + offset);
        pc += 4;
        NEXT();
    }
    CASE(LOAD_16): {
        u16 dst = pc[1];
        u8* ptr = (u8*)stack[pc[2]];
        u16 offset = pc[3];
        stack[dst] = *(u16*)(ptr + offset);
        pc += 4;
        NEXT();
    }
    CASE(LOAD_32): {
        u16 dst = pc[1];
        u8* ptr = (u8*)stack[pc[2]];
        u16 offset = pc[3];
        stack[dst] = *(u32*)(ptr + offset);
        pc += 4;
        NEXT();
    }
    CASE(LOAD_64): {
        u16 dst = pc[1];
        u8* ptr = (u8*)stack[pc[2]];
        u16 offset = pc[3];
        stack[dst] = *(Value*)(ptr + offset);
        pc += 4;
        NEXT();
    }
    CASE(LOAD_2W): {
        u16 dst = pc[1];
        u8* ptr = ((u8*)stack[pc[2]]) + pc[3];
        Value* src = (Value*)ptr;
        stack[dst] = src[0];
        stack[dst+1] = src[1];
        pc += 4;
        NEXT();
    }
    CASE(LOAD_3W): {
        u16 dst = pc[1];
        u8* ptr = ((u8*)stack[pc[2]]) + pc[3];
        Value* src = (Value*)ptr;
        stack[dst] = src[0];
        stack[dst+1] = src[1];
        stack[dst+2] = src[2];
        pc += 4;
        NEXT();
    }
    CASE(LOAD_4W): {
        u16 dst = pc[1];
        u8* ptr = ((u8*)stack[pc[2]]) + pc[3];
        Value* src = (Value*)ptr;
        stack[dst] = src[0];
        stack[dst+1] = src[1];
        stack[dst+2] = src[2];
        stack[dst+3] = src[3];
        pc += 4;
        NEXT();
    }
    CASE(LOAD_N): {
        u8* dst = (u8*)&stack[pc[1]];
        u8* ptr = (u8*)stack[pc[2]];
        u16 offset = pc[3];
        u16 size = pc[4];
        memcpy(dst, ptr + offset, size);
        pc += 5;
        NEXT();
    }
    // `AddMulI16` and a load through its result: dst, base, index, scale, offset.
    CASE(LOAD_8X): {
        u8* ptr = (u8*)(uintptr_t)(stack[pc[2]] + stack[pc[3]] * (u64)pc[4]);
        stack[pc[1]] = *(ptr + pc[5]);
        pc += 6;
        NEXT();
    }
    CASE(LOAD_64X): {
        u8* ptr = (u8*)(uintptr_t)(stack[pc[2]] + stack[pc[3]] * (u64)pc[4]);
        stack[pc[1]] = *(Value*)(ptr + pc[5]);
        pc += 6;
        NEXT();
    }
    CASE(CLOSURE): {
        u16 dst = pc[1];
        u16 union_t = pc[2];
        Inst* func_pc = (Inst*)READ_U48(3);
        u16 captured_info = pc[6];
        u16 numCaptured = captured_info & 0x7fff;
        bool pinned_closure = (captured_info & 0x8000) != 0;
        Inst* captured_regs = pc + 7;
        ValueResult res = zAllocClosure(t, stack, func_pc, union_t, captured_regs, numCaptured, pinned_closure);
        if (res.code != RES_SUCCESS) {
            RETURN(res.code);
        }
        stack[dst] = res.val;
        pc += 7 + numCaptured;
        NEXT();
    }
    CASE(CMP_8): {
        u16 dst = pc[1];
        Value left = stack[pc[2]];
        Value right = stack[pc[3]];
        stack[dst] = ((u8)left == (u8)right);
        pc += 4;
        NEXT();
    }
    CASE(CMP): {
        u16 dst = pc[1];
        Value left = stack[pc[2]];
        Value right = stack[pc[3]];
        stack[dst] = (left == right);
        pc += 4;
        NEXT();
    }
    CASE(CMP_STR): {
        u16 dst = pc[1];
        Value a = stack[pc[2]];
        Value b = stack[pc[3]];
        u64 len = VALUE_GET_STRLEN(a);
        if (len != VALUE_GET_STRLEN(b)) {
            stack[dst] = false;
            pc += 4;
            NEXT();
        }

        stack[dst] = len == 0 || __builtin_memcmp(VALUE_GET_STRPTR(a), VALUE_GET_STRPTR(b), len) == 0;
        pc += 4;
        NEXT();
    }
    // `s.len()` of the string behind a pointer.
    CASE(STR_LEN): {
        stack[pc[1]] = VALUE_GET_STRLEN(stack[pc[2]]);
        pc += 3;
        NEXT();
    }
    // `s[i]` of the string behind a pointer. A negative index is a large unsigned one, so one check covers both ends.
    CASE(STR_BYTE): {
        Value s = stack[pc[2]];
        u64 idx = stack[pc[3]];
        if (idx >= VALUE_GET_STRLEN(s)) {
            panicOutOfBounds(t);
            RETURN(RES_PANIC);
        }
        stack[pc[1]] = (u8)VALUE_GET_STRPTR(s)[idx];
        pc += 4;
        NEXT();
    }
    // `str_order(a, b)` of the strings behind two pointers: -1, 0 or 1 by `memcmp` of the shorter length, then the length.
    CASE(STR_ORDER): {
        Value a = stack[pc[2]];
        Value b = stack[pc[3]];
        u64 la = VALUE_GET_STRLEN(a);
        u64 lb = VALUE_GET_STRLEN(b);
        u64 n = la < lb ? la : lb;
        int r = n == 0 ? 0 : __builtin_memcmp(VALUE_GET_STRPTR(a), VALUE_GET_STRPTR(b), n);
        i64 res = r < 0 ? -1 : r > 0 ? 1 : la < lb ? -1 : la > lb ? 1 : 0;
        stack[pc[1]] = BITCAST(u64, res);
        pc += 4;
        NEXT();
    }
    CASE(FEQ32): {
        F32_BINOP(stack[dst] = left == right)
    }
    CASE(FLT32): {
        F32_BINOP(stack[dst] = left < right)
    }
    CASE(FGT32): {
        F32_BINOP(stack[dst] = left > right)
    }
    CASE(FLE32): {
        F32_BINOP(stack[dst] = left <= right)
    }
    CASE(FGE32): {
        F32_BINOP(stack[dst] = left >= right)
    }
    CASE(FADD32): {
        F32_BINOP(stack[dst] = VALUE_F32(left + right))
    }
    CASE(FSUB32): {
        F32_BINOP(stack[dst] = VALUE_F32(left - right))
    }
    CASE(FMUL32): {
        F32_BINOP(stack[dst] = VALUE_F32(left * right))
    }
    CASE(FDIV32): {
        F32_BINOP(stack[dst] = VALUE_F32(left / right))
    }
    CASE(FMOD32): {
        F32_BINOP(stack[dst] = VALUE_F32(__builtin_fmodf(left, right)))
    }
    CASE(FNEG32): {
        F32_UNOP(stack[dst] = VALUE_F32(-val))
    }
    CASE(FEQ): {
        FLOAT_BINOP(stack[dst] = left == right)
    }
    CASE(FLT): {
        FLOAT_BINOP(stack[dst] = left < right)
    }
    CASE(FGT): {
        FLOAT_BINOP(stack[dst] = left > right)
    }
    CASE(FLE): {
        FLOAT_BINOP(stack[dst] = left <= right)
    }
    CASE(FGE): {
        FLOAT_BINOP(stack[dst] = left >= right)
    }
    CASE(LT): {
        INTEGER_BINOP(stack[dst] = left < right)
    }
    CASE(GT): {
        INTEGER_BINOP(stack[dst] = left > right)
    }
    CASE(LE): {
        INTEGER_BINOP(stack[dst] = left <= right)
    }
    CASE(GE): {
        INTEGER_BINOP(stack[dst] = left >= right)
    }
    CASE(ULT): {
        UINT_BINOP(stack[dst] = left < right)
    }
    CASE(ULE): {
        UINT_BINOP(stack[dst] = left <= right)
    }
    CASE(UGT): {
        UINT_BINOP(stack[dst] = left > right)
    }
    CASE(UGE): {
        UINT_BINOP(stack[dst] = left >= right)
    }
    CASE(FADD): {
        FLOAT_BINOP(stack[dst] = VALUE_FLOAT(left + right))
    }
    CASE(FSUB): {
        FLOAT_BINOP(stack[dst] = VALUE_FLOAT(left - right))
    }
    CASE(FMUL): {
        FLOAT_BINOP(stack[dst] = VALUE_FLOAT(left * right))
    }
    CASE(FDIV): {
        FLOAT_BINOP(stack[dst] = VALUE_FLOAT(left / right))
    }
    CASE(FMOD): {
        FLOAT_BINOP(stack[dst] = VALUE_FLOAT(__builtin_fmod(left, right)))
    }
    CASE(FNEG): {
        FLOAT_UNOP(stack[dst] = VALUE_FLOAT(-val))
    }
    CASE(NEW): {
        u16 dst = pc[1];
        u16 val_t = pc[2];
        u16 size = pc[3];
        HeapObjectResult res = allocObjectInit(t, val_t, size);
        if (res.code != RES_SUCCESS) {
            RETURN(res.code);
        }
        stack[dst] = (Value)res.obj;
        pc += 4;
        NEXT();
    }
    CASE(Trait): {
        u16 dst = pc[1];
        Value impl = stack[pc[2]];
        u16 type_id = pc[3];
        u16 vtable = pc[4];
        stack[dst] = vtable;
        stack[dst+1] = impl;
        pc += 5;
        NEXT();
    }
    CASE(ADDR): {
        u16 dst = pc[1];
        HeapObject* obj = (HeapObject*)(&stack[pc[2]]);
        stack[dst] = (Value)obj;
        pc += 3;
        NEXT();
    }
    CASE(UnwrapAddr): {
        u16 dst = pc[1];
        Value* ptr = (Value*)stack[pc[2]];
        if (VALUE_AS_INTEGER(ptr[0]) == (i64)pc[3]) {
            stack[dst] = ((u64)ptr) + pc[4];
            pc += 5;
            NEXT();
        } else {
            z_panic_unexpected_choice(t, (i64)pc[3], VALUE_AS_INTEGER(ptr[0]));
            RETURN(RES_PANIC);
        }
    }
    CASE(UnwrapNZ): {
        u16 dst = pc[1];
        Value val = stack[pc[2]];
        // The option is a pointer: on wasm32 only the lower half of the register is its value.
        if ((uintptr_t)val != 0) {
            stack[dst] = val;
            pc += 3;
            NEXT();
        } else {
            z_panic_unexpected_choice(t, 1, 0);
            RETURN(RES_PANIC);
        }
    }
    CASE(STORE_8): {
        u8* dst = (u8*)stack[pc[1]];
        u16 offset = pc[2];
        *(dst + offset) = *(u8*)&stack[pc[3]];
        pc += 4;
        NEXT();
    }
    CASE(STORE_16): {
        u8* dst = (u8*)stack[pc[1]];
        u16 offset = pc[2];
        *(u16*)(dst + offset) = *(u16*)&stack[pc[3]];
        pc += 4;
        NEXT();
    }
    CASE(STORE_32): {
        u8* dst = (u8*)stack[pc[1]];
        u16 offset = pc[2];
        *(u32*)(dst + offset) = *(u32*)&stack[pc[3]];
        pc += 4;
        NEXT();
    }
    CASE(STORE_64): {
        u8* dst = (u8*)stack[pc[1]];
        u16 offset = pc[2];
        *(Value*)(dst + offset) = stack[pc[3]];
        pc += 4;
        NEXT();
    }
    CASE(STORE_2W): {
        u8* dst = (u8*)stack[pc[1]];
        u16 offset = pc[2];
        u16 src = pc[3];
        *(Value*)(dst + offset) = stack[src];
        *(Value*)(dst + offset + 8) = stack[src + 1];
        pc += 4;
        NEXT();
    }
    CASE(STORE_3W): {
        u8* dst = (u8*)stack[pc[1]];
        u16 offset = pc[2];
        u16 src = pc[3];
        *(Value*)(dst + offset) = stack[src];
        *(Value*)(dst + offset + 8) = stack[src + 1];
        *(Value*)(dst + offset + 16) = stack[src + 2];
        pc += 4;
        NEXT();
    }
    CASE(STORE_4W): {
        u8* dst = (u8*)stack[pc[1]];
        u16 offset = pc[2];
        u16 src = pc[3];
        *(Value*)(dst + offset) = stack[src];
        *(Value*)(dst + offset + 8) = stack[src + 1];
        *(Value*)(dst + offset + 16) = stack[src + 2];
        *(Value*)(dst + offset + 24) = stack[src + 3];
        pc += 4;
        NEXT();
    }
    CASE(STORE_N): {
        u8* dst = (u8*)stack[pc[1]];
        u16 offset = pc[2];
        u8* src = (u8*)&stack[pc[3]];
        u16 size = pc[4];
        memcpy(dst + offset, src, size);
        pc += 5;
        NEXT();
    }
    // `AddMulI16` and a store through its result: base, index, scale, offset, src.
    CASE(STORE_8X): {
        u8* ptr = (u8*)(uintptr_t)(stack[pc[1]] + stack[pc[2]] * (u64)pc[3]);
        *(ptr + pc[4]) = *(u8*)&stack[pc[5]];
        pc += 6;
        NEXT();
    }
    CASE(STORE_64X): {
        u8* ptr = (u8*)(uintptr_t)(stack[pc[1]] + stack[pc[2]] * (u64)pc[3]);
        *(Value*)(ptr + pc[4]) = stack[pc[5]];
        pc += 6;
        NEXT();
    }
    CASE(MEMSETZ): {
        u8* dst = (u8*)stack[pc[1]];
        u16 offset = pc[2];
        u16 size = pc[3];
        memset(dst + offset, 0, size);
        pc += 4;
        NEXT();
    }
    CASE(RET_GEN): {
        u16 type_id = pc[1];
        u16 ret_size = pc[2];
        u16 reg_end = pc[3];
        u16 resume_off = pc[4];
        Inst* deinit_pc = pc + 5;
        Inst* resume_pc = pc + resume_off;
        if (resume_pc == deinit_pc) {
            deinit_pc = NULL;
        }
        ResultCode res = z_ret_generator(t, type_id, ret_size, stack, reg_end, resume_pc, deinit_pc);
        if (res != RES_SUCCESS) {
            RETURN(res);
        }
        pc = (Inst*)stack[ret_size + 1];
        stack = (Value*)stack[ret_size + 2];
        NEXT();
    }
    CASE(RET_Y): {
        u16 ret_size = pc[1];
        Generator* gen = (Generator*)stack[ret_size + 2];
        gen->running = false;
        if (pc[3] == 1) {
            gen->done = true;
        } else {
            // The frame runs on the consumer's stack and the next resume can be from another call site,
            // so save it back to the heap. `GEN_NEXT` and `GEN_END` restore it from there.
            memcpy(gen->frame_ptr, stack + ret_size + CALL_ARG_START, gen->frame_len * sizeof(Value));
            gen->resume_pc = pc + pc[2];
            if (pc[2] == 4) {
                // If resume pc is the next inst, then there is no deinit pc.
                gen->deinit_pc = NULL;
            } else {
                gen->deinit_pc = pc + 4;
            }
        }
        pc = (Inst*)stack[ret_size + 1];
        stack = gen->prev_fp;
        NEXT();
    }
    CASE(GEN_NEXT): {
        u16 ret = pc[1];
        u16 base = pc[2];
        Generator* gen = (Generator*)stack[pc[3]];
        if (gen->running) {
            panicStaticMsg(t, "The generator is already running.");
            RETURN(RES_PANIC);
        }
        if (gen->done) {
            panicStaticMsg(t, "The generator is already done.");
            RETURN(RES_PANIC);
        }

        Value* base_ptr = stack + base;
        // Resuming skips the generator's `CHK_STK`, so check room for its frame here.
        // The stack grows and this inst runs again.
        if (base_ptr + CALL_ARG_START + gen->frame_len >= t->c.stack_end) {
            RETURN(RES_STACK_OVERFLOW);
        }
        base_ptr[0] = buildGenCallInfo(true, 4, 128);
        base_ptr[1] = (u64)(pc + 4);
        base_ptr[2] = (u64)gen;
        gen->prev_fp = stack;
        gen->running = true;

        memcpy(base_ptr + CALL_ARG_START, gen->frame_ptr, gen->frame_len * sizeof(Value));
        pc = gen->resume_pc;

        // Coroutine expects `fp` to be in the right place.
        stack = stack + ret;
        NEXT();
    }
    CASE(GEN_END): {
        u16 ret = pc[1];
        u16 base = pc[2];
        Generator* gen = (Generator*)stack[pc[3]];
        if (gen->running) {
            panicStaticMsg(t, "The generator is already running.");
            RETURN(RES_PANIC);
        }
        if (gen->done) {
            pc += 4;
            NEXT();
        }

        if (gen->deinit_pc == NULL) {
            gen->done = true;
            pc += 4;
            NEXT();
        }

        Value* base_ptr = stack + base;
        if (base_ptr + CALL_ARG_START + gen->frame_len >= t->c.stack_end) {
            RETURN(RES_STACK_OVERFLOW);
        }
        base_ptr[0] = buildGenCallInfo(true, 4, 128);
        base_ptr[1] = (u64)(pc + 4);
        base_ptr[2] = (u64)gen;
        gen->prev_fp = stack;
        gen->running = true;

        memcpy(base_ptr + CALL_ARG_START, gen->frame_ptr, gen->frame_len * sizeof(Value));
        pc = gen->deinit_pc;

        // Coroutine expects `fp` to be in the right place even though the `end` path will never return anything.
        stack = stack + ret;
        NEXT();
    }
    CASE(FIBER_RESUME): {
        CHECKPOINT();
        Fiber* f = (Fiber*)stack[pc[2]];
        if (f->state == FIBER_DONE) {
            stack[pc[1]] = FIBER_DONE;
            pc += 3;
            NEXT();
        }
        if (f->state == FIBER_RUNNING) {
            panicStaticMsg(t, "The fiber is already running.");
            RETURN(RES_PANIC);
        }
        f->prev_stack_ptr = t->c.stack_ptr;
        f->prev_stack_len = t->c.stack_len;
        f->prev_fp = stack;
        f->prev_pc = pc + 3;
        f->prev_dst = pc[1];
        f->prev_fiber = t->c.cur_fiber;
        if (f->owner != t->c.cur_fiber) {
            zFiberSetOwner(f, t->c.cur_fiber);
        }
        f->host_depth = t->c.host_depth;
        f->no_suspend = t->c.no_suspend;
        f->state = FIBER_RUNNING;
        f->started = true;
        if (f->wait_registered) {
            zFireTimers(t);
            // The inst that suspended the fiber runs again and registers it again when the wait is not over.
            zFiberUnregisterWait(t, f);
        }
        if (!f->await_owned) {
            f->await_len = 0;
        }
        f->await_fibers = false;
        t->c.cur_fiber = f;
        t->c.stack_ptr = f->stack_ptr;
        t->c.stack_len = f->stack_len;
        t->c.stack_end = f->stack_ptr + f->stack_len;
        pc = f->pc;
        stack = f->fp;
        NEXT();
    }
    CASE(SUSPEND): {
        Fiber* f = t->c.cur_fiber;
        if (f == NULL) {
            // The root context has no resumer to give control to.
            pc += 1;
            NEXT();
        }
        if (f->host_depth != t->c.host_depth) {
            // A host function called back into the VM. Its C frame cannot be suspended.
            panicStaticMsg(t, "Cannot suspend across a host call.");
            RETURN(RES_PANIC);
        }
        if (f->no_suspend != t->c.no_suspend) {
            // A fiber cancelled there would leave the map half changed (N-237, N-238, N-245).
            panicStaticMsg(t, noSuspendMsg(t, f, false));
            RETURN(RES_PANIC);
        }
        f->pc = pc + 1;
        f->fp = stack;
        FIBER_SWITCH_OUT(f, FIBER_SUSPENDED);
        NEXT();
    }
    CASE(FIBER_END): {
        // The entry function returned to `fiber_end_code`.
        Fiber* f = t->c.cur_fiber;
        f->pc = NULL;
        FIBER_SWITCH_OUT(f, FIBER_DONE);
        NEXT();
    }
    CASE(AWAIT): {
        Value future = stack[pc[1]];
        Fiber* f = t->c.cur_fiber;
        if (f != NULL && f->no_suspend != t->c.no_suspend) {
            // Checked before the future is ready, so the panic does not depend on when the other thread ends.
            panicStaticMsg(t, noSuspendMsg(t, f, true));
            RETURN(RES_PANIC);
        }
        if (f != NULL && f->host_depth == t->c.host_depth && zAwaitWaitsForCancel(t, future)) {
            // A scope above both threads cancels the awaited thread and this one. The fiber waits at this inst, where
            // the scope cancels it, like a `suspend` that runs this inst again.
            f->pc = pc;
            f->fp = stack;
            FIBER_SWITCH_OUT(f, FIBER_SUSPENDED);
            NEXT();
        }
        if (f != NULL && !zFiberAwaitReady(t, future)) {
            // A fiber gives control back instead of waiting. A resume runs this inst again.
            if (f->host_depth != t->c.host_depth) {
                panicStaticMsg(t, "Cannot await across a host call.");
                RETURN(RES_PANIC);
            }
            f->await_single = (void*)future;
            f->await_ptr = &f->await_single;
            f->await_len = 1;
            ResultCode code = zFiberRegisterWait(t, f);
            if (code != RES_SUCCESS) {
                f->await_len = 0;
                RETURN(code);
            }
            f->pc = pc;
            f->fp = stack;
            FIBER_SWITCH_OUT(f, FIBER_SUSPENDED);
            NEXT();
        }
        pc += 2;
        t->c.pc = pc;
        t->c.fp = stack;
        ResultCode code = zAwait(t, future);
        if (code == RES_AWAIT) {
            // The eval is suspended. A resume runs this inst again and finds the future completed.
            pc -= 2;
            RETURN(RES_AWAIT);
        }
        if (UNLIKELY(code != RES_SUCCESS)) {
            // The spawned thread failed or the eval was interrupted while waiting. Report at the `AWAIT` inst.
            pc -= 2;
            RETURN(code);
        }
        NEXT();
    }
    CASE(RetainNZ): {
        size_t addr = stack[pc[1]];
        if (addr != 0) {
            retain(t, (HeapObject*)addr);
        }
        pc += 2;
        NEXT();
    }
    CASE(Retain): {
        retain(t, (HeapObject*)(size_t)stack[pc[1]]);
        pc += 2;
        NEXT();
    }
    CASE(Captured): {
        u16 dst = pc[1];
        HeapObject* closure = (HeapObject*)stack[pc[2]];
        HeapObject* obj = (HeapObject*)closureGetCapturedValuesPtr(&closure->func_union)[pc[3]];
        stack[dst] = (Value)obj;
        pc += 4;
        NEXT();
    }
    CASE(Cast): {
        u16 dst = pc[1];
        Value val = stack[pc[2]];
        u16 expTypeId = pc[3];
        bool exp_ref = pc[4];
        u32 shape_t = getRefeeType(val);
        if (shape_t == expTypeId) {
            stack[dst] = val;
            pc += 5;
            NEXT();
        } else {
            panicStaticMsg(t, "Failed to downcast the value.");
            RETURN(RES_PANIC);
        }
    }
    CASE(CastAbstract): {
        u16 dst = pc[1];
        Value val = stack[pc[2]];
        u16 expTypeId = pc[3];
        if (expTypeId == TYPE_OBJECT) {
            stack[dst] = val;
            pc += 4;
            NEXT();
        } else {
            panicStaticMsg(t, "Failed to downcast the value.");
            RETURN(RES_PANIC);
        }
    }
    CASE(AND): {
        INTEGER_BINOP(stack[dst] = BITCAST(u64, left & right))
    }
    CASE(And64): {
        // dst = src & imm64. A constant mask (`Array.cap`) without a `const_64`.
        u16 dst = pc[1];
        u64 src = stack[pc[2]];
        stack[dst] = src & READ_U64(3);
        pc += 7;
        NEXT();
    }
    CASE(OR): {
        INTEGER_BINOP(stack[dst] = BITCAST(u64, left | right))
    }
    CASE(XOR): {
        INTEGER_BINOP(stack[dst] = BITCAST(u64, left ^ right))
    }
    CASE(NOT): {
        INTEGER_UNOP(stack[dst] = BITCAST(u64, ~val))
    }
    // A shift amount of the width or more shifts out every bit (findings O-22): C leaves a shift of 64 or more
    // undefined. The code generator zero extends a narrow amount, so a negative amount is a large one.
    CASE(LSL): {
        UINT_BINOP(
            stack[dst] = right > 63 ? 0 : left << right;
        )
    }
    CASE(LSR): {
        UINT_BINOP(
            stack[dst] = right > 63 ? 0 : left >> right;
        )
    }
    CASE(ASR): {
        // dst = sext(left, bits) >> right. The bits above `bits` are undefined in a narrow int register.
        u16 dst = pc[1];
        u8 ext = 64 - pc[4];
        i64 left = (i64)(stack[pc[2]] << ext) >> ext;
        // The shift amount has the same width. An amount past the sign bit leaves only the sign.
        u64 amt = (stack[pc[3]] << ext) >> ext;
        if (amt > 63) {
            amt = 63;
        }
        stack[dst] = BITCAST(u64, left >> amt);
        pc += 5;
        NEXT();
    }
    CASE(Add): {
        UINT_BINOP(stack[dst] = left + right)
    }
    CASE(AddI16): {
        u16 dst = pc[1];
        u64 left = stack[pc[2]];
        u16 right = pc[3];
        stack[dst] = BITCAST(u64, left) + BITCAST(u64, (i64)BITCAST(i16, right));
        pc += 4;
        NEXT();
    }
    CASE(AddMulI16): {
        // dst = left + idx * scale. Pointer offset for `Ptr[T]` indexing.
        u16 dst = pc[1];
        u64 left = stack[pc[2]];
        u64 idx = stack[pc[3]];
        u16 scale = pc[4];
        stack[dst] = left + idx * (u64)scale;
        pc += 5;
        NEXT();
    }
    CASE(Sub): {
        UINT_BINOP(stack[dst] = left - right)
    }
    CASE(IMUL): {
        INTEGER_BINOP(stack[dst] = BITCAST(u64, left * right))
    }
    CASE(MUL): {
        UINT_BINOP(stack[dst] = left * right)
    }
    CASE(IDIV): {
        // The operands are sign extended. The quotient of the smallest value by -1 does not fit in `bits`.
        u16 dst = pc[1];
        i64 left = BITCAST(i64, stack[pc[2]]);
        i64 right = BITCAST(i64, stack[pc[3]]);
        u16 bits = pc[4];
        if (right == 0) {
            panicDivisionByZero(t);
            RETURN(RES_PANIC);
        }
        if (right == -1) {
            if (left == INT64_MIN || !fitsBits(-left, bits)) {
                panicIntOverflow(t);
                RETURN(RES_PANIC);
            }
            stack[dst] = BITCAST(u64, -left);
        } else {
            stack[dst] = BITCAST(u64, left / right);
        }
        pc += 5;
        NEXT();
    }
    CASE(DIV): {
        UINT_BINOP(
            if (right == 0) {
                panicDivisionByZero(t);
                RETURN(RES_PANIC);
            }
            stack[dst] = left / right;
        )
    }
    CASE(Pow): {
        INTEGER_BINOP(
            i64 res;
            if (!ipow(left, right, &res)) {
                panicIntOverflow(t);
                RETURN(RES_PANIC);
            }
            stack[dst] = BITCAST(u64, res);
        )
    }
    CASE(IMOD): {
        INTEGER_BINOP(
            if (right == 0) {
                panicDivisionByZero(t);
                RETURN(RES_PANIC);
            }
            // `INT64_MIN % -1` traps in C. The remainder by -1 is always 0.
            stack[dst] = right == -1 ? 0 : BITCAST(u64, left % right);
        )
    }
    CASE(MOD): {
        UINT_BINOP(
            if (right == 0) {
                panicDivisionByZero(t);
                RETURN(RES_PANIC);
            }
            stack[dst] = left % right;
        )
    }
    CASE(Neg): {
        INTEGER_UNOP(stack[dst] = BITCAST(u64, -val))
    }
    CASE(AddOvf): {
        INT_OVF_BINOP(__builtin_add_overflow)
    }
    CASE(SubOvf): {
        INT_OVF_BINOP(__builtin_sub_overflow)
    }
    CASE(MulOvf): {
        INT_OVF_BINOP(__builtin_mul_overflow)
    }
    CASE(AddI16Ovf): {
        u16 dst = pc[1];
        u16 bits = pc[4];
        i64 left = sextBits(stack[pc[2]], bits);
        i64 res;
        if (__builtin_add_overflow(left, (i64)BITCAST(i16, pc[3]), &res) || !fitsBits(res, bits)) {
            panicIntOverflow(t);
            RETURN(RES_PANIC);
        }
        stack[dst] = BITCAST(u64, res);
        pc += 5;
        NEXT();
    }
    CASE(MulI16Ovf): {
        u16 dst = pc[1];
        u16 bits = pc[4];
        i64 left = sextBits(stack[pc[2]], bits);
        i64 res;
        if (__builtin_mul_overflow(left, (i64)BITCAST(i16, pc[3]), &res) || !fitsBits(res, bits)) {
            panicIntOverflow(t);
            RETURN(RES_PANIC);
        }
        stack[dst] = BITCAST(u64, res);
        pc += 5;
        NEXT();
    }
    // The 64-bit `IDIV` and `IMOD` by a constant that is not 0 or -1, so nothing is checked.
    CASE(IDIV_K): {
        stack[pc[1]] = BITCAST(u64, BITCAST(i64, stack[pc[2]]) / (i64)BITCAST(i16, pc[3]));
        pc += 4;
        NEXT();
    }
    CASE(IMOD_K): {
        stack[pc[1]] = BITCAST(u64, BITCAST(i64, stack[pc[2]]) % (i64)BITCAST(i16, pc[3]));
        pc += 4;
        NEXT();
    }
    // The amount is less than 64.
    CASE(LSL_K): {
        stack[pc[1]] = stack[pc[2]] << (pc[3] & 63);
        pc += 4;
        NEXT();
    }
    CASE(LSR_K): {
        stack[pc[1]] = stack[pc[2]] >> (pc[3] & 63);
        pc += 4;
        NEXT();
    }
    CASE(NegOvf): {
        u16 dst = pc[1];
        u16 bits = pc[3];
        i64 val = sextBits(stack[pc[2]], bits);
        if (val == INT64_MIN || !fitsBits(-val, bits)) {
            panicIntOverflow(t);
            RETURN(RES_PANIC);
        }
        stack[dst] = BITCAST(u64, -val);
        pc += 4;
        NEXT();
    }
    CASE(ZEXT): {
        // TODO: Inline assembly.
        u16 dst = pc[1];
        u64 val = stack[pc[2]];
        stack[dst] = val & (((u64)1 << pc[3]) - 1);
        pc += 4;
        NEXT();
    }
    CASE(SEXT): {
        // TODO: Inline assembly.
        u16 dst = pc[1];
        u64 val = stack[pc[2]];
        stack[dst] = (i64)(val << (64 - pc[3])) >> (64 - pc[3]);
        pc += 4;
        NEXT();
    }
    CASE(F2I): {
        u16 dst = pc[1];
        f64 val = BITCAST(f64, stack[pc[2]]);
        if (!floatFitsInt(val)) {
            panicFloatToInt(t);
            RETURN(RES_PANIC);
        }
        stack[dst] = BITCAST(u64, (i64)val);
        pc += 3;
        NEXT();
    }
    CASE(F32_2I): {
        u16 dst = pc[1];
        f32 val = *(f32*)&stack[pc[2]];
        if (!floatFitsInt((f64)val)) {
            panicFloatToInt(t);
            RETURN(RES_PANIC);
        }
        stack[dst] = BITCAST(u64, (i64)val);
        pc += 3;
        NEXT();
    }
    CASE(I2F): {
        u16 dst = pc[1];
        i64 val = BITCAST(i64, stack[pc[2]]);
        stack[dst] = BITCAST(u64, (f64)val);
        pc += 3;
        NEXT();
    }
    CASE(I2F32): {
        u16 dst = pc[1];
        i64 val = BITCAST(i64, stack[pc[2]]);
        stack[dst] = BITCAST(u32, (f32)val);
        pc += 3;
        NEXT();
    }
    CASE(U2F): {
        // A 64-bit raw value is unsigned.
        u16 dst = pc[1];
        u64 val = stack[pc[2]];
        stack[dst] = BITCAST(u64, (f64)val);
        pc += 3;
        NEXT();
    }
    CASE(U2F32): {
        u16 dst = pc[1];
        u64 val = stack[pc[2]];
        stack[dst] = BITCAST(u32, (f32)val);
        pc += 3;
        NEXT();
    }
    CASE(FABS): {
        u16 dst = pc[1];
        f64 val = BITCAST(f64, stack[pc[2]]);
        stack[dst] = BITCAST(u64, __builtin_fabs(val));
        pc += 3;
        NEXT();
    }
    CASE(F32ABS): {
        u16 dst = pc[1];
        f32 val = *(f32*)&stack[pc[2]];
        stack[dst] = BITCAST(u32, __builtin_fabsf(val));
        pc += 3;
        NEXT();
    }
    CASE(FN_VM): {
        stack[pc[1]] = READ_U48(2);
        pc += 5;
        NEXT();
    }
    CASE(FN_HOST): {
        u64 addr = READ_U48(2);
        stack[pc[1]] = addr | ((u64)1 << 63);
        pc += 5;
        NEXT();
    }
    CASE(FN_UNION): {
        u16 dst = pc[1];
        Value val = stack[pc[2]];
        u16 union_t = pc[3];

        ValueResult res = zAllocFuncUnion(t, (TypeId)union_t, val);
        if (res.code != RES_SUCCESS) {
            RETURN(res.code);
        }
        stack[dst] = res.val;
        pc += 4;
        NEXT();
    }
    CASE(ExternFunc): {
        u16 dst = pc[1];
        u16 func_id = pc[2];
        void* ptr = zGetExternFunc(t->c.vm, func_id);
        stack[dst] = (Value)ptr;
        pc += 3;
        NEXT();
    }
    CASE(CHK_ERR_SET): {
        // Follows a call of a `#[bind]` function that returns an error set or a result with one. The error that the
        // host gave must be a name of the set. The error case of a result has tag 0, so a success costs one compare.
        // `pc[2]` is a mask:
        // - 1: the function returns a result (`E!T`). Clear for an error set (`E`).
        // - 2: the call went through a function value, a function union or a trait. The operand is the return type
        //   instead of the `*cy.Func`.
        Value* val = stack + pc[1];
        bool is_result = (pc[2] & 1) != 0;
        if (!is_result || val[0] == 0) {
            if (!zCheckErrSet(t, READ_U48(3), is_result ? val[1] : val[0], pc[2])) {
                RETURN(RES_PANIC);
            }
        }
        pc += 6;
        NEXT();
    }
    CASE(GLOBAL_ADDR): {
        // The address of a global that holds heap values. The global belongs to the main thread (id 0): a spawned
        // thread that used it would race the main thread's refcounts and could leave a value of its own heap in it.
        // A `@deinit` that runs at the end of the program cannot use a global that is deinitialized already.
        if (t->c.check_globals && !zCheckGlobal(t, READ_U48(6))) {
            RETURN(RES_PANIC);
        }
        stack[pc[1]] = READ_U64(2);
        pc += 9;
        NEXT();
    }
    CASE(NOP32): {
        pc += 3;
        NEXT();
    }
    CASE(NOPS): {
#if TRACE_DUMP_NOP
        DUMP_OP()
#endif
        pc += 5;
        NEXT();
    }
    CASE(TRAP): {
        DUMP_OP()
        panicStaticMsg(t, "Reached trap.");
        RETURN(RES_PANIC);
    }
    CASE(TRAP_DEBUG): {
        DUMP_OP()
#if TRACE
        __builtin_debugtrap();
#endif
        pc += 1;
        NEXT();
    }
    CASE(END): {
        // t->c.pc = pc + 2;
        RETURN(RES_SUCCESS);
    }
#if CGOTO
#else
    }
#endif
}

