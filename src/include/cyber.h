#include <stdbool.h>
#include <stdint.h>
#include <stddef.h>

#ifndef CYBER_H
#define CYBER_H

#ifdef __cplusplus
extern "C" {
#endif
typedef struct CLVM CLVM;
typedef struct CLThread CLThread;
typedef struct CLHeap CLHeap;
// A `FutureValue[T]` object, the shared state behind a `Future[T]` value.
typedef struct CLFuture CLFuture;

typedef uint64_t CLValue;
typedef uint8_t CLRet;

enum {
    CL_RET_OK = 0,
    CL_RET_INTERRUPT = 1,
};

typedef struct CLValueSlice {
    const CLValue* ptr;
    size_t len;
} CLValueSlice;

typedef struct CLResolverParams CLResolverParams;
typedef struct CLUnit CLUnit;
typedef struct CLExprResult CLExprResult;
typedef struct CLNode CLNode;
typedef struct CLFuncSig CLFuncSig;
typedef struct CLFunc CLFunc;
typedef struct CLSym CLSym;

#define CL_NULLID UINT32_MAX

typedef int CLResultCode;

enum {
    CL_SUCCESS = 0,
    CL_AWAIT,
    CL_ERROR_COMPILE,
    CL_ERROR_PANIC,
    CL_ERROR_UNKNOWN,
    // `cl_vm_interrupt` or the fuel limit (`cl_vm_set_fuel`) stopped the eval.
    CL_ERROR_INTERRUPT,
    // An eval of this VM is suspended at an `await` (`CL_AWAIT`). Resume or abandon it first.
    CL_ERROR_SUSPENDED,
};

enum {
    CL_TYPE_NULL = 0,
    CL_TYPE_VOID,
    CL_TYPE_BOOL,
    CL_TYPE_I8,
    CL_TYPE_I16,
    CL_TYPE_I32,
    CL_TYPE_I64,
    CL_TYPE_INT_LIT,
    CL_TYPE_R8,
    CL_TYPE_R16,
    CL_TYPE_R32,
    CL_TYPE_R64,
    CL_TYPE_F32,
    CL_TYPE_F64,
    CL_TYPE_ERROR,
    CL_TYPE_SYMBOL,
    CL_TYPE_OBJECT,
    CL_TYPE_ANY,
    CL_TYPE_TYPE,
    CL_TYPE_THREAD,
    CL_TYPE_CODE,
    CL_TYPE_FUNC_SIG,
    CL_TYPE_PARTIAL_STRUCT_LAYOUT,
    CL_TYPE_STR,
    CL_TYPE_STR_BUFFER,
    CL_TYPE_STR_LIT,
    CL_TYPE_NEVER,
    CL_TYPE_INFER,
    CL_TYPE_DEPENDENT,
    CL_TYPE_TCC_STATE,
    CL_TYPE_RANGE,
    CL_TYPE_TABLE,
    CL_TYPE_NO_COPY,
    CL_TYPE_MUT_STR,
};
typedef uint32_t CLTypeId;
typedef struct CLType CLType;
typedef struct CLTypeValue {
    CLType* type;
    CLValue value;
} CLTypeValue;

// Some API functions may require string slices rather than a null terminated string.
// Creating a CLBytes can be simplified with a macro:
// #define bytes(x) ((CLBytes){ x, strlen(x) })
// NOTE: Returned `CLBytes`s are not always null terminated.
typedef struct CLBytes {
    char* ptr;
    size_t len;
} CLBytes;

// Type layout of a Cyber `str` at runtime.
typedef struct CLstr {
    void* buf;
    uint8_t* ptr;
    uint64_t header;
} CLstr;

typedef struct CLSlice {
    void* buf;
    void* ptr;
    uint64_t len;
    uint64_t header;
} CLSlice;

// Type layout of a span (`[&]T`, `[&const]T`) at runtime. A span borrows its elements: it is not released.
typedef struct CLSpan {
    void* ptr;
    uint64_t len;
} CLSpan;

// A host function is bound to a runtime function symbol declared with `#[bind]`.
typedef CLRet (*CLHostFn)(CLThread* t);

typedef struct CLConstEvalContext {
    CLFunc* func;
    CLValue* args;
    CLNode* node;
} CLConstEvalContext;

typedef CLTypeValue (*CLConstEvalFn)(CLUnit* unit, CLConstEvalContext* ctx);

typedef struct CLBuiltinContext {
    CLFunc* func;
    CLNode* args;
    CLNode* node;
} CLBuiltinContext;

typedef bool (*CLBuiltinFn)(CLUnit* unit, CLBuiltinContext* ctx, CLExprResult* res);
typedef CLTypeValue (*CLBuiltinEvalFn)(CLUnit* unit, CLBuiltinContext* ctx);

typedef struct CLResolverParams {
    /// Chunk that invoked the resolver.
    /// If `CL_NULLID`, then the invoker did not originate from another chunk module.
    uint32_t chunkId;

    /// The current URI.
    /// If it's the empty string, then the invoker did not originate from another chunk module.
    CLBytes curUri;

    /// The unresolved URI.
    CLBytes uri;

    // Buffer that the resolver writes the resolved URI to.
    char* buf;
    size_t bufLen;
} CLResolverParams;

// Resolves the module specifier `params.uri`, which the module `params.curUri` imports, to the URI of a module.
// Write the resolved URI to `params.buf`, set `*res_uri_len` to its length in bytes, and return true. The buffer holds
// `params.bufLen` bytes, and no null terminator is needed.
// Return false if the URI cannot be resolved or does not fit in the buffer.
// Most embedders do not need a resolver and can rely on the default resolver, which copies `params.uri` to
// `params.buf` without any change.
typedef bool (*CLResolverFn)(CLVM* vm, CLResolverParams params, size_t* res_uri_len);

typedef bool (*CLDlResolverFn)(CLVM* vm, CLBytes uri, CLBytes* out);

// Callback invoked after all symbols in the module's src are loaded.
// This could be used to inject symbols not declared in the module's src.
typedef void (*CLModuleOnLoadFn)(CLVM* vm, CLSym* mod);

// Callback invoked just before the module is destroyed.
// This could be used to cleanup (eg. release) injected symbols from `CLModuleOnLoadFn`.
typedef void (*CLModuleOnDestroyFn)(CLVM* vm, CLSym* mod);

typedef enum {
    // Invokes a runtime VM host function.
    CL_BIND_FUNC_VM,

    // Parameters are const evaluated and returns a const value.
    CL_BIND_FUNC_CONST_EVAL,

    // Matching and sema is done by a compiler hook.
    CL_BIND_FUNC_BUILTIN,

    // Compile the function with the declaration body.
    CL_BIND_FUNC_DECL,
} CLBindFuncKind;

typedef struct CLBindFunc {
    // The function that `kind` asks for: a `CLHostFn` for `CL_BIND_FUNC_VM`, a `CLConstEvalFn` for
    // `CL_BIND_FUNC_CONST_EVAL`, a `CLBuiltinFn` for `CL_BIND_FUNC_BUILTIN`. Not used for `CL_BIND_FUNC_DECL`.
    const void* ptr;
    // Optional function that evaluates a call at compile time: a `CLBuiltinEvalFn` for `CL_BIND_FUNC_BUILTIN`, a
    // `CLConstEvalFn` for `CL_BIND_FUNC_VM` and `CL_BIND_FUNC_DECL`. Not used for `CL_BIND_FUNC_CONST_EVAL`.
    const void* ptr2;
    CLBindFuncKind kind;
} CLBindFunc;

typedef struct CLBindGlobal {
    void* ptr;
} CLBindGlobal;

typedef enum {
    // Use the provided declaration with a predefined or generated type id.
    CL_BIND_TYPE_DECL,

    CL_BIND_TYPE_CREATE,
    CL_BIND_TYPE_ALIAS,
} CLBindTypeKind;

// Creates the type of a `#[bind]` declaration. NULL fails the compile.
typedef CLType* (*CLCreateTypeFn)(CLVM* vm, CLSym* ctx_chunk, CLNode* decl);
typedef CLSym* (*CLResolveAliasFn)(CLVM* vm, CLSym* sym);

// Result given to Cyber when binding a `#[bind]` type.
typedef struct CLBindType {
    union {
        struct {
            // If `CL_NULLID`, a new type id is generated.
            CLTypeId type_id;
        } decl;
        struct {
            // Pointer to callback.
            CLCreateTypeFn create_fn;
        } create;     
        struct {
            // Pointer to callback.
            CLResolveAliasFn resolve_fn;
        } alias;     
    } data;
    // `CLBindTypeKind`.
    uint8_t type;
} CLBindType;

size_t cl_strlen(const char* s);

#define CL_BITCAST(type, x) (((union {typeof(x) src; type dst;})(x)).dst)
#define CL_BYTES(str) ((CLBytes){ .ptr = str, .len = cl_strlen(str) })
// Type bindings for `cl_mod_add_type`.
#define CL_BIND_DECL_TYPE(id) ((CLBindType){ .data = { .decl = { .type_id = id }}, .type = CL_BIND_TYPE_DECL })
#define CL_BIND_CREATE_TYPE(fn) ((CLBindType){ .data = { .create = { .create_fn = fn }}, .type = CL_BIND_TYPE_CREATE })
#define CL_BIND_ALIAS_TYPE(fn) ((CLBindType){ .data = { .alias = { .resolve_fn = fn }}, .type = CL_BIND_TYPE_ALIAS })
#define CL_BIND_FUNC(host_ptr) ((CLBindFunc){.kind = CL_BIND_FUNC_VM, .ptr = host_ptr})
#define CL_BIND_GLOBAL(val_ptr) ((CLBindGlobal){.ptr = val_ptr})

typedef struct CLLoaderResult {
    CLBytes src;

    // Whether `src` should be managed by the compiler (frees automatically). Defaults to false.
    bool manage_src;
} CLLoaderResult;

// Given the resolved import specifier of the module, return the module source code.
// Return the same source for the same module. The loader can be called again for a module: when the compile that was
// the first to load it fails, the next `use` of the module calls the loader again.
typedef bool (*CLModuleLoaderFn)(CLVM* vm, CLSym* mod, CLBytes resolved_uri, CLLoaderResult* res);

// Handler for printing. The builtin `print` would invoke this.
// The default behavior is a no-op.
typedef void (*CLPrintFn)(CLThread* t, CLBytes str);

// Handler for printing errors.
// The default behavior is a no-op.
typedef void (*CLPrintErrorFn)(CLThread* t, CLBytes str);

// Handler for compiler logs as well as `core.log`.
// The default behavior is a no-op.
typedef void (*CLLogFn)(CLVM*, CLBytes str);

typedef void (*CLGlobalLogFn)(CLBytes str);

// Deprecated: temporary used during the transition to VM logger.
extern CLGlobalLogFn cl_logger;

// Whether library was compiled with `Trace`.
extern bool CL_TRACE;

// Only `CL_VM` is implemented. A compile with `CL_JIT` or `CL_LLVM` fails with the compile error
// 'The JIT backend is not supported. Use the bytecode VM (default).' (or 'The LLVM backend ...').
typedef enum {
    CL_VM = 0,
    CL_JIT,
    CL_LLVM,
} CLBackend;

typedef struct CLEvalConfig {
    /// Compiler options.
    bool single_run;
    bool gen_all_debug_syms;
    CLBackend backend;

    /// Persist main locals / use imports into the VM env. For REPL-like behavior.
    bool persist_main;

    /// Reject raw pointers (`Ptr[T]`, `PtrSpan[T]`) in every chunk that is not a standard module.
    /// An expression of such a type is a compile error, so an untrusted script cannot build or dereference
    /// an arbitrary address. The core library keeps using raw pointers internally. Default false.
    bool deny_raw_ptrs;

    /// Reject `spawn` in every chunk that is not a standard module: a call is a compile error. A script then
    /// runs on the thread of the eval only, and so does every host function it calls. Default false.
    bool deny_spawn;

    /// Reject C FFI in every chunk that is not a standard module: `#[extern]` on a function, a global or a
    /// function type, and `use c` (`#c.bind_lib`, `#c.include`, `#c.flag`) are compile errors. A script then
    /// reaches native code only through host functions. Creating a `cy.VM` also panics, because a nested VM would
    /// not get the host's loader or these options. Default false.
    bool deny_ffi;
} CLEvalConfig;

typedef struct CLEvalResult {
    CLValue* res;
    CLTypeId res_t;
} CLEvalResult;

typedef struct CLCompileConfig {
    /// Whether this process intends to perform eval once and exit.
    /// In that scenario, the compiler can skip generating the final release ops for the main block.
    bool single_run;

    bool skip_codegen;

    /// By default, debug syms are only generated for insts that can potentially fail.
    bool gen_all_debug_syms;

    CLBackend backend;

    bool emit_source_map;

    /// Persist main locals / use imports into the VM env. For REPL-like behavior.
    bool persist_main;

    /// See `CLEvalConfig.deny_raw_ptrs`.
    bool deny_raw_ptrs;

    /// See `CLEvalConfig.deny_spawn`.
    bool deny_spawn;

    /// See `CLEvalConfig.deny_ffi`.
    bool deny_ffi;
} CLCompileConfig;

typedef struct CLValidateConfig {
    /// Compiler options.
    bool stub;
} CLValidateConfig;

// A Zig `std.mem.Allocator`. A C host passes its memory functions with `CLMemFuncs` instead.
typedef struct CLAllocator {
    void* ptr;
    const void* vtable;
} CLAllocator;

// The memory functions of a C host for `cl_vm_init_mem`.
// Both functions must be safe to call from several threads at once: the threads a script spawns allocate too.
typedef struct CLMemFuncs {
    // Passed back as the first argument of both functions.
    void* ctx;

    // Returns `size` bytes aligned to `align`, or NULL. `size` is not zero. `align` is a power of two and can be
    // larger than the alignment `malloc` guarantees.
    void* (*alloc)(void* ctx, size_t size, size_t align);

    // Frees a block returned by `alloc`. `size` and `align` are the values the block was allocated with.
    void (*free)(void* ctx, void* ptr, size_t size, size_t align);
} CLMemFuncs;

typedef struct CLFieldInit {
    CLBytes name;
    CLValue value;
} CLFieldInit;

// -----------------------------------
// [ Top level ]
// -----------------------------------
CLBytes cl_full_version(void);
CLBytes cl_version(void);
CLBytes cl_build(void);
CLBytes cl_commit(void);
CLBytes clResultName(CLResultCode code);

// -----------------------------------
// [ VM ]
// -----------------------------------

// The functions that create a VM return NULL when an allocation fails. Nothing is left allocated then.

// Create a new VM with `malloc` as the allocator.
CLVM* cl_vm_init(void);

// Create a new VM with a Zig allocator.
CLVM* cl_vm_initx(CLAllocator allocator);

// Create a new VM that takes all of its memory from the functions of the host, including the `CLVM` object.
// `cl_vm_deinit` returns every block.
// To bound the memory of a script, use `cl_vm_set_memory_limit` and not an `alloc` that returns NULL. A limit only
// ends the script, with an `OutOfMemory` panic. An `alloc` that returns NULL during an eval fails that eval (see
// `cl_vm_eval`). If it returns NULL while the VM is created, every block is returned and `cl_vm_init_mem` returns
// NULL.
CLVM* cl_vm_init_mem(CLMemFuncs funcs);

// Deinitializes the VM and frees all memory associated with it. Any operation on `vm` afterwards is undefined.
void cl_vm_deinit(CLVM* vm);

// Returns the allocator that the VM allocates with. It wraps the allocator given to `cl_vm_initx` and counts every
// byte for `cl_vm_memory_used`, so memory taken from it must be returned to it and not to the host's allocator.
// `cl_vm_deinit` frees it.
CLAllocator cl_vm_allocator(CLVM* vm);
CLThread* cl_vm_main_thread(CLVM* vm);

CLResolverFn cl_vm_resolver(CLVM* vm);
void cl_vm_set_resolver(CLVM* vm, CLResolverFn resolver);
// Returns the resolved uri, which must be freed with `cl_vm_freeb`. Returns the null string when the uri does not
// resolve or there is no memory.
CLBytes cl_vm_resolve(CLVM* vm, CLBytes uri);

// This is only relevant for binding dynamic libs.
void cl_vm_set_dl_resolver(CLVM* vm, CLDlResolverFn resolver);

// The default module resolver. It copies `params.uri` to `params.buf`, and returns false when the URI is longer than
// `params.bufLen`.
bool cl_default_resolver(CLVM* vm, CLResolverParams params, size_t* res_uri_len);

CLModuleLoaderFn cl_vm_get_loader(CLVM* vm);
void cl_vm_set_loader(CLVM* vm, CLModuleLoaderFn loader);

// The default module loader. It loads the modules that have a `cl_mod_bind_*` function, such as `core` and `math`.
bool cl_default_loader(CLVM* vm, CLSym* mod, CLBytes resolved_uri, CLLoaderResult* res);

CLPrintFn cl_vm_printer(CLVM* vm);
void cl_vm_set_printer(CLVM* vm, CLPrintFn print);
CLPrintErrorFn cl_vm_eprinter(CLVM* vm);
void cl_vm_set_eprinter(CLVM* vm, CLPrintErrorFn print);
CLLogFn cl_vm_logger(CLVM* vm);
void cl_vm_set_logger(CLVM* vm, CLLogFn log);

CLEvalConfig clDefaultEvalConfig(void);
CLCompileConfig clDefaultCompileConfig(void);

// Resets the compiler and runtime state. When it runs out of memory, the old state is gone and the reset is not
// finished: `cl_vm_reset_pending` is then true and the next `cl_vm_eval` or `cl_vm_validate` resets again.
void cl_vm_reset(CLVM* vm);

/// Whether the next `cl_vm_eval` or `cl_vm_validate` starts from a reset VM, like after `cl_vm_reset`. The persisted
/// locals, declarations and `use` imports of earlier evals are then gone. True in these cases:
/// - The first compile of the VM, or the first since a reset, failed.
/// - An allocation failed in the compiler or while main locals were carried over.
/// A compile error in a later eval keeps the session and leaves this false. Call it after an eval that did not
/// return `CL_SUCCESS` to know whether the session has to be set up again.
bool cl_vm_reset_pending(CLVM* vm);

// Evaluates the source code and returns the result code.
// Subsequent evals will reuse the same compiler and runtime state.
// On `CL_SUCCESS`, `res` holds the value that `fn main() -> T` returned. For a source without `main`, it holds the
// value of the last statement if `persist_main` is on and that statement is a bare expression. `res->res_t` is
// `CL_TYPE_VOID` when there is no value.
// On any other result code `res` is not set.
// When the allocator of the VM fails during an eval, the eval returns an error and the VM can be used again:
// - In the compiler: `CL_ERROR_COMPILE`. The summary names `OutOfMemory` or `WriteFailed`, or it is empty without
//   memory for the report. The compiler was stopped at an arbitrary point, so the next eval starts from a reset
//   VM, like `cl_vm_reset`: persisted locals and declarations of earlier evals are gone.
// - In the script: `CL_ERROR_PANIC` with `panic: OutOfMemory`. Without memory for a panic's own message or
//   stack trace, the message is `OutOfMemory` and the trace is empty.
// - In the bookkeeping after the run (the result, the persisted locals): `CL_ERROR_UNKNOWN`, with no summary.
CLResultCode cl_vm_eval(CLVM* vm, CLBytes src, CLEvalResult* res);

// Like `cl_vm_eval`, but accepts a `uri` and EvalConfig.
//
// The VM owns the value in `res`. The next eval, `cl_vm_reset`, `cl_vm_deinit` or `cl_vm_release_result` releases
// it, and `res->res` is not valid after that.
CLResultCode cl_vm_evalx(CLVM* vm, CLBytes uri, CLBytes src, CLEvalConfig config, CLEvalResult* res);

// -----------------------------------
// [ Suspended evals and host futures ]
// -----------------------------------
//
// `Future[T].await()` on the main thread makes the eval return `CL_AWAIT` when the future is not completed and no
// spawned thread completes it. The eval is then suspended: its stack, its locals and the fuel that is left stay as
// they are. The host completes the future and calls `cl_vm_resume`. It repeats this as often as the eval awaits:
//
//     CLResultCode r = cl_vm_evalx(vm, uri, src, config, &res);
//     while (r == CL_AWAIT) {
//         CLFuture* f = cl_vm_pending_future(vm);
//         int64_t n = answer(cl_future_tag(f));
//         cl_future_complete(vm, f, &n);
//         r = cl_vm_resume(vm, &res);
//     }
//
// The await can be at any call depth and in the body of a generator. It cannot be inside a function that a
// host function called (`panic: Cannot await across a host call.`) or in a spawned thread.
//
// An await inside a fiber suspends the fiber and not the eval: the script goes on in the context that resumed the
// fiber. The eval is suspended when the root context (the code outside of any fiber) waits: with an `await` of its
// own, with `Future.wait_any`, or with `Fiber.wait_ready()`, which waits for the futures of all suspended fibers.
//
// While an eval is suspended, `cl_vm_eval*`, `cl_vm_validate` and `cl_vm_compile*` return `CL_ERROR_SUSPENDED`.
// `cl_vm_reset` and `cl_vm_deinit` abandon the suspended eval first.
//
// Call all of these functions from the thread that runs the evals of the VM. Do not complete a future from another
// thread.

// Creates a pending future for a host function to return. `future_t` is a `Future[T]` type. Get it with
// `cl_find_type(vm, CL_BYTES("Future[int]"))` once a script has named that type, as the declaration of the host
// function does. Call `cl_future_new` from a host function on the main thread, and write the result to the return
// slot:
//
//     CLValue* ret = cl_thread_ret(t, sizeof(CLValue));
//     CLFuture* f = cl_future_new(t, future_t, request_id);
//     *ret = (CLValue)(uintptr_t)f;
//
// The return slot is a `CLValue` (8 bytes on every target) and owns the reference.
// Returns `NULL` if `future_t` is not a `Future[T]` type or the allocator fails.
//
// `tag` is the host's own number for the request behind the future, read back with `cl_future_tag`. Use it to
// find the request of the future that a suspended eval waits for. Do not compare future pointers for that:
// a pending future that the script drops is freed like any other object, and the next `cl_future_new` can
// return the same address. Futures that the host did not create have the tag 0, so give no request that tag.
//
// The host does not have to keep the pointer: `cl_vm_pending_future` and `cl_vm_pending_futures` hand out the
// futures to complete, and those are alive. Keep the pointer only to complete a future that the eval is not waiting
// for at that moment, and then retain the future: `cl_thread_retain(t, (CLValue)(uintptr_t)f)`.
// Give the reference back with `cl_thread_release` after completing the future, or when the eval ends with
// `CL_SUCCESS`. When the eval ends with `CL_ERROR_PANIC` or `CL_ERROR_INTERRUPT`, or is dropped with
// `cl_vm_abandon` or `cl_vm_reset`, the heap of the eval is freed together with every future in it, retained
// or not. The host must then forget its pointers and not release them.
CLFuture* cl_future_new(CLThread* t, CLType* future_t, uint64_t tag);

// Returns the tag that `cl_future_new` gave the future. It is 0 for a future that the host did not create: the
// future of a spawned thread or of the script's own `FutureResolver`.
uint64_t cl_future_tag(CLFuture* future);

// Completes a pending future with a value. `value` points to a `T`, which is copied. Its size is the
// `sizeof` of the type as host functions return it: 8 bytes for an `int`, a `CLstr` for a `str`, a `CLSlice` for a
// `[]T`. The future takes ownership of the value, as a return slot does: do not release it afterwards.
// For a `Future[!U]`, `value` points to the `U`. `value` is not read when the type has no size (`void`).
// Returns false and takes nothing if the future is already completed or was created by `spawn`.
bool cl_future_complete(CLVM* vm, CLFuture* future, const void* value);

// Completes a pending `Future[!U]` with an error value from `cl_error`.
// Returns false if the future is already completed, was created by `spawn`, or is not a `Future[!U]`. Also returns
// false for a `Future[E!U]` whose error set `E` does not have the name of the error, because a `switch` on `E` needs
// no `else`.
bool cl_future_complete_error(CLVM* vm, CLFuture* future, int64_t err);

// Returns the future that the suspended eval waits for, or `NULL` when no eval is suspended. The pointer is borrowed:
// it is valid until `cl_vm_resume` or `cl_vm_abandon`. `cl_future_tag` tells which request the future belongs to.
// A script can also wait for a future of its own (`FutureResolver`), which the host does not know. While
// `cl_vm_next_timer` returns 0 or more, a sleeping fiber can still complete such a future: resume the eval at the
// timer. Without timers nothing completes it: abandon the eval.
CLFuture* cl_vm_pending_future(CLVM* vm);

// Writes the futures that the suspended eval waits for to `out`, at most `cap` of them, and returns how many there
// are. Returns 0 when no eval is suspended. `out` can be `NULL`. The futures depend on what the script waits with:
// - `await`: one future.
// - `Future.wait_any`: the whole list, in the order of the list.
// - `Fiber.wait_ready`: the futures that the suspended fibers await, in no particular order. Identify them by their
//   tags.
// Completing any one of them lets `cl_vm_resume` continue. More than one can be completed before the resume.
// The pointers are borrowed like the one of `cl_vm_pending_future`, which returns the first of this list.
size_t cl_vm_pending_futures(CLVM* vm, CLFuture** out, size_t cap);

// Returns the nanoseconds until the next timer that can wake the suspended eval is due. Returns 0 when one is due
// already and -1 when there is none. Call it for an eval that returned `CL_AWAIT`.
//
// A timer wakes the eval when a fiber awaits its future (`time.after`, `time.sleep` in a fiber) or when it is the
// deadline of a scope with fibers. A timer future that is only held in a variable does not wake it. A plain `await`
// of the root context runs no fiber while it waits, so the result is then -1.
//
// The VM completes the futures of timers itself, so they are not among `cl_vm_pending_futures`. An eval that waits
// only for timers sleeps in the VM instead of returning `CL_AWAIT`. When an eval waits for other futures and for
// timers, resume it by this time at the latest, even if the host completed none of its futures: the sleeping fibers
// go on then.
int64_t cl_vm_next_timer(CLVM* vm);

// Waits up to `ns` nanoseconds for what the VM completes itself while the eval is suspended: the sockets that its
// fibers wait for (`net` in a fiber) and the spawned threads that they await. Returns at once when such a future is
// completed. Without sockets it sleeps for at most `ns`, and a spawned thread that makes progress ends the sleep early.
// Only the library without threads (WebAssembly) always sleeps the whole `ns`.
// A host that has nothing of its own to wait for calls this instead of sleeping until `cl_vm_next_timer`, and then
// resumes the eval. A host with its own event loop resumes the eval by `cl_vm_next_timer`, which is at most 100 ms
// while fibers wait for sockets.
void cl_vm_wait(CLVM* vm, int64_t ns);

// Continues the suspended eval. The result code and `res` follow the rules of `cl_vm_evalx`, including another
// `CL_AWAIT`, which is also the result when the pending future was not completed.
// An interrupt request that arrived while the eval was suspended is cleared, as at the start of an eval: only a
// request after this call stops the eval. Use `cl_vm_abandon` to stop a suspended eval.
// The fuel is not refilled: it counts the checkpoints of the whole eval.
// Returns `CL_ERROR_UNKNOWN` when no eval is suspended.
CLResultCode cl_vm_resume(CLVM* vm, CLEvalResult* res);

// Drops the suspended eval. The outcome is that of `cl_vm_interrupt`: the main locals are gone (also the
// persisted ones of `persist_main`), the declarations stay, and the VM takes the next eval.
// `cl_thread_panic_summary` names the abandoned `await`. Does nothing when no eval is suspended.
void cl_vm_abandon(CLVM* vm);

// Asks the running eval to stop at its next checkpoint (a loop back edge or a call).
// Safe to call from another thread. The eval returns `CL_ERROR_INTERRUPT` after unwinding like a panic,
// and the VM can be used again. Each eval clears an earlier request when it starts.
// When C called back a Cyber function (an `#[extern]` function with a body), a stop in that function cannot unwind
// the C frames. The callback returns zeroes to C, which runs on with them, and the eval stops when the C function
// returns. A panic in such a callback ends the process with exit code 1 after printing its report.
void cl_vm_interrupt(CLVM* vm);

// Limits each following eval to `fuel` checkpoints (loop back edges and calls). Zero or less removes the limit.
// An eval that runs out returns `CL_ERROR_INTERRUPT`.
void cl_vm_set_fuel(CLVM* vm, int64_t fuel);

// Caps the VM stack of the main thread and of threads it spawns at `bytes` (rounded down to 8-byte slots).
// The default is 128 MiB. A call that needs more stack panics with `Stack overflow.` and the eval returns
// `CL_ERROR_PANIC`; the VM can be used again. Zero or less removes the limit.
void cl_vm_set_stack_limit(CLVM* vm, int64_t bytes);

// Limits the memory of the VM to `bytes`. Zero or less removes the limit, which is the default.
// The limit covers everything the VM holds through its allocator (`cl_vm_memory_used`): the compiler and the
// loaded modules, about 2 MiB for a VM that has run a first eval, as well as the heap and the stacks of its
// threads. A host that wants to give a script N bytes sets `cl_vm_memory_used(vm) + N`.
// The limit is enforced where a script makes the heap or a stack grow: a new object, string or buffer that
// does not fit panics with `OutOfMemory` and the eval returns `CL_ERROR_PANIC`. The panic frees the heap
// and returns its pages and the grown stack, so the VM can be used again under the same limit.
// Memory that the compiler or a host function allocates on its own is counted but not refused. The next growth of
// the heap takes it into account. With a limit below what the VM already holds, a script therefore still compiles
// and runs until its first allocation.
void cl_vm_set_memory_limit(CLVM* vm, int64_t bytes);

// Bytes the VM currently holds through its allocator. Does not include the `CLVM` object itself.
size_t cl_vm_memory_used(CLVM* vm);

// Uses a `uri` to load the source code.
CLResultCode cl_vm_eval_path(CLVM* vm, CLBytes uri, CLEvalConfig config, CLEvalResult* res);

// Compiles the source as a whole program without running it. The VM is reset first, like `cl_vm_reset`:
// persisted locals and declarations from earlier evals are gone. Used by `cyber compile` to dump bytecode.
CLResultCode cl_vm_compile(CLVM* vm, CLBytes uri, CLBytes src, CLCompileConfig config);
CLResultCode cl_vm_compile_path(CLVM* vm, CLBytes uri, CLCompileConfig config);

// Checks the source for compile errors against the current session without running it or resetting the VM.
// The source sees the persisted locals and declarations of earlier evals, and nothing it declares is kept for the
// next eval. A module that this source is the first to load (`use math`) is initialized by the next eval that runs.
// On `CL_ERROR_COMPILE` the report is available from `cl_vm_compile_error_summary`.
// The check uses the options of the last eval (`persist_main`, `deny_raw_ptrs`, `deny_spawn`, `deny_ffi` of its
// `CLEvalConfig`). Before the first eval of the VM they are all off: a `spawn` passes the check on a new VM and is a
// compile error after an eval with `deny_spawn`. Eval a prelude with the session's config first.
CLResultCode cl_vm_validate(CLVM* vm, CLBytes src);

/// Convenience function to return the last error summary.
/// Returns `cl_vm_compile_error_summary` if the last result was a CL_ERROR_COMPILE,
/// or `cl_thread_panic_summary` if the last result was a CL_ERROR_PANIC or a CL_ERROR_INTERRUPT,
/// or the null string.
CLBytes cl_vm_error_summary(CLVM* vm);

/// Returns the compile error summary: the message, the source line and a marker under the reported range,
/// followed by the context the compiler attached (an earlier declaration, the call sites of a template).
/// The compiler stops at its first error, so there is one error per compile.
/// Returns the null string if no compile error is recorded, or if there is no memory for the summary.
/// Must be freed with `cl_vm_freeb`.
/// The text has no terminal escape codes unless `cl_vm_set_error_color` turned them on.
CLBytes cl_vm_compile_error_summary(CLVM* vm);

typedef enum {
    /// `out` is the formatted source. It ends with a new line unless it is empty.
    CL_FORMAT_OK = 0,
    /// The source does not parse. `out` is `line:col: message` (1-based). The author of the source can fix it.
    CL_FORMAT_SYNTAX_ERROR,
    /// The formatter refused its own output: the result did not parse back to the same syntax tree.
    /// The source is not at fault and should be kept as it is. `out` describes the failure.
    CL_FORMAT_INTERNAL_ERROR,
    /// No memory for the result. `out` is the null string.
    CL_FORMAT_NO_MEMORY,
} CLFormatResult;

/// Formats Cyber source the way `cyber fmt` does. Only the parser runs, nothing is compiled or evaluated,
/// and the state of the VM does not change. The VM provides the allocator.
/// `out` is set for every result. Unless it is the null string it must be freed with `cl_vm_freeb`.
/// The message of an error is the null string if there is no memory for it.
CLFormatResult cl_vm_format(CLVM* vm, CLBytes src, CLBytes* out);

/// Whether a compile error summary colors the marker under the reported range with ANSI escape codes.
/// Off by default. Survives `cl_vm_reset`.
void cl_vm_set_error_color(CLVM* vm, bool enabled);

/// The kind of a report. The errors match the title of the summary: `TokenError`, `ParseError` or `CompileError`.
typedef enum {
    CL_REPORT_TOKEN_ERROR = 0,
    CL_REPORT_PARSE_ERROR,
    CL_REPORT_COMPILE_ERROR,
    /// An entry of the chain behind a report, see `cl_vm_compile_report_note`.
    CL_REPORT_NOTE,
} CLReportKind;

typedef struct CLCompileError {
    CLReportKind kind;

    /// The message without the location. Owned by the VM.
    CLBytes msg;

    /// The source that the error is in. Empty if the error does not belong to a source. Owned by the VM.
    CLBytes uri;

    /// Whether `line`, `col` and `len` are set. An error can belong to a source without a position in it.
    bool has_loc;

    /// Starts at 0.
    uint32_t line;

    /// Byte offset in the line. Starts at 0.
    uint32_t col;

    /// Bytes of the reported range on `line`. A range that continues on later lines ends at the end of `line`.
    /// A token or parse error reports a position: `len` is 1.
    uint32_t len;
} CLCompileError;

/// Writes the compile error of the last `cl_vm_eval`, `cl_vm_compile` or `cl_vm_validate` to `out` and
/// returns true. Returns false and zeroes `out` if the last result was not `CL_ERROR_COMPILE`.
/// `msg` and `uri` stay valid until the next eval, compile, validate or reset of the VM.
bool cl_vm_compile_error(CLVM* vm, CLCompileError* out);

/// A compile error or a note of one, with the reported range. See `cl_vm_compile_report`.
typedef struct CLReport {
    CLReportKind kind;

    /// The message without the location. Owned by the VM.
    /// Empty for a note that only names a place: the call that expanded a template.
    CLBytes msg;

    /// The source that the range is in. Empty if the report does not belong to a source. Owned by the VM.
    CLBytes uri;

    /// Whether the fields below are set. A report can belong to a source without a position in it.
    bool has_loc;

    /// Start of the range. `line` starts at 0, `col` is the byte offset in the line.
    uint32_t line;
    uint32_t col;

    /// End of the range, exclusive. A range can end on a later line than it starts.
    uint32_t end_line;
    uint32_t end_col;

    /// The same range as byte offsets in the source.
    /// A token or parse error reports a position: the range is the code point there, or empty at the end of a line.
    uint32_t pos;
    uint32_t end_pos;

    /// Whether the compiler knows an edit that fixes the error: replace the bytes `fix_pos` to `fix_end_pos`
    /// (exclusive) of the source `uri` with `fix_text`. Owned by the VM. Never set for a note.
    bool has_fix;
    uint32_t fix_pos;
    uint32_t fix_end_pos;
    CLBytes fix_text;

    /// What the edit does, for a code action ("Add the missing cases"). Empty when the edit writes a name or a
    /// type over the range: an editor then says "Change to `fix_text`". Owned by the VM.
    CLBytes fix_title;
} CLReport;

/// Sets whether the compiler goes on after a compile error to report more than one. Off by default. The setting is
/// kept across `cl_vm_reset`. When it is on, what happens after an error depends on where the error is:
/// - Syntax: the syntax errors are reported, up to 100. A source with one is not checked further. An error in a token,
///   such as a string without its closing quote, is reported alone, because the source is not parsed then.
/// - A declaration (a signature, the fields of a type, the type of a global or a const, a type alias): it is skipped
///   and the next one is resolved. A declaration that refers to one that failed is not reported again. No body is
///   checked.
/// - A body (the main block, a function, a method): it is checked again without the statement that failed, so the
///   errors of its other statements are reported too. Then the other bodies are checked. A body is checked at most
///   ten times. A statement that failed to declare a local (`x := ...`) ends its block, so the later uses of the
///   local are not reported as undeclared.
/// - A top level compile-time statement, a `use` or a template header: the compile still ends at once.
/// The result is `CL_ERROR_COMPILE` as before and nothing is run. `cl_vm_compile_error` and the summary describe
/// the first error, `cl_vm_compile_report` gives all of them.
void cl_vm_set_error_recovery(CLVM* vm, bool enabled);

// Checks every function of an instance of a template of a module with `cl_mod_lazy_bodies` as soon as a compile
// makes it, instead of when the program reaches it. A method of a type instance is made when it is looked up, with
// the other overloads of its name; a method that implements a trait is made with the type. For the tests of such a
// module: a source that makes the usual instances checks what they make, which no test has to call. Kept across
// `cl_vm_reset`.
void cl_vm_set_check_instances(CLVM* vm, bool enabled);

/// The number of compile errors of the last `cl_vm_eval`, `cl_vm_compile` or `cl_vm_validate`.
/// 0 if the last result was not `CL_ERROR_COMPILE`. At most 1 unless `cl_vm_set_error_recovery` is on.
size_t cl_vm_compile_report_count(CLVM* vm);

/// Writes compile error `idx` to `out` and returns true. Returns false and zeroes `out` if there is no such error.
/// `msg` and `uri` stay valid until the next eval, compile, validate or reset of the VM.
bool cl_vm_compile_report(CLVM* vm, size_t idx, CLReport* out);

/// Writes note `note_idx` of compile error `idx` to `out` and returns true. Returns false and zeroes `out` after the
/// last note. Notes are in the order the summary prints them: context such as `First declared at:` with its place,
/// then the calls that expanded the template the error is in, innermost first. `kind` is `CL_REPORT_NOTE`.
bool cl_vm_compile_report_note(CLVM* vm, size_t idx, size_t note_idx, CLReport* out);

/// Sets whether the compiler records what the names in the main source refer to. Off by default, kept across
/// `cl_vm_reset`. For editor tooling: see `cl_vm_symbol_at`.
/// The functions that read the record (`cl_vm_symbol_at`, `cl_vm_symbol_refs`, `cl_vm_symbol_refs_to`,
/// `cl_vm_members_at`, `cl_vm_names_at`, `cl_vm_symbol_tokens`) answer for the last eval, compile or validate.
/// They find nothing (false or 0) if that one ran with the recording off, before the first compile, after
/// `cl_vm_reset`, and after a compile that failed before it reached its main source (a uri that does not load).
void cl_vm_set_symbol_info(CLVM* vm, bool enabled);

typedef enum {
    /// An expression that is not a name. `detail` is its type.
    CL_SYMBOL_EXPR,
    /// A local or a parameter. It is only visible in the function that declares it.
    CL_SYMBOL_LOCAL,
    /// Something declared outside of a function body: a function, a type, a field, a case, a constant,
    /// a global, a module.
    CL_SYMBOL_DECL,
} CLSymbolKind;

/// What a name or an expression of the main source is, see `cl_vm_symbol_at`.
typedef struct CLSymbolInfo {
    CLSymbolKind kind;

    /// The range of the name or expression, as byte offsets in the main source. `end_pos` is exclusive.
    uint32_t pos;
    uint32_t end_pos;

    /// One line that describes it: the first line of the declaration (`fn add(a int, b int) -> int`),
    /// `name Type` for a local or a field, the type for any other expression. Owned by the VM.
    CLBytes detail;

    /// Whether it has a declaration in a source. A builtin type has none.
    bool has_def;

    /// The source that declares it, as the compiler names it: the resolved uri of the module.
    /// A standard module is embedded and has a name like `core`. Owned by the VM.
    CLBytes def_uri;

    /// The range of the declaration as byte offsets in that source: the name of a local or a field,
    /// otherwise the whole declaration.
    uint32_t def_pos;
    uint32_t def_end_pos;
} CLSymbolInfo;

/// Describes what is at byte offset `pos` of the main source of the last `cl_vm_compile`, `cl_vm_validate` or
/// `cl_vm_eval`, which has to have run with `cl_vm_set_symbol_info` on. The compile may have failed: what was
/// resolved before the error is there. Returns false and zeroes `out` if nothing was recorded at `pos`.
/// A position right after a name counts as the name. Only the main source is recorded, not the modules it uses.
/// `detail` and `def_uri` stay valid until the next call of this function, eval, compile, validate or reset.
bool cl_vm_symbol_at(CLVM* vm, uint32_t pos, CLSymbolInfo* out);

/// Describes the type of what is at byte offset `pos` of the main source, the way `cl_vm_symbol_at` describes a
/// name: `def_uri`, `def_pos` and `def_end_pos` are the declaration of the type and `detail` is its name. The
/// type is that of a local, a parameter, a field or any other expression, or the type that is named at `pos`. A
/// borrow, a pointer, an option and a result lead to the type they hold (`Vec2` for `&Vec2`, `?Vec2`, `!Vec2`).
/// Returns false and zeroes `out` if nothing was recorded at `pos` or the type has no declaration in a source
/// (`int`). Needs `cl_vm_set_symbol_info`. The lifetime of the result is that of `cl_vm_symbol_at`, and a call
/// replaces the result of that function.
bool cl_vm_type_def_at(CLVM* vm, uint32_t pos, CLSymbolInfo* out);

/// A range of a source. `uri` names the source as the compiler does (see `CLSymbolInfo.def_uri`).
typedef struct CLLocation {
    CLBytes uri;

    /// Byte offsets in that source. `end_pos` is exclusive.
    uint32_t pos;
    uint32_t end_pos;
} CLLocation;

/// Finds what implements the trait or the trait method that is named at byte offset `pos` of the main source.
/// For a trait these are the declarations of the types that declare it with `with`. For a method of a trait these
/// are the methods of those types that implement it. Only the types of the last compile are known: those of the
/// main source and of the modules it uses. Returns the number of places and sets `out` to them. Returns 0 and sets
/// `out` to NULL if `pos` is at neither or nothing implements it. Needs `cl_vm_set_symbol_info`.
/// The places are owned by the VM and stay valid until the next call of this function, eval, compile, validate or
/// reset.
size_t cl_vm_implementations_at(CLVM* vm, uint32_t pos, const CLLocation** out);

/// A range of the main source as byte offsets. `end_pos` is exclusive.
typedef struct CLRange {
    uint32_t pos;
    uint32_t end_pos;
} CLRange;

/// Finds every place in the main source that names what is named at byte offset `pos`: the uses and, if it is
/// declared in the main source, the name in its declaration. Returns the number of ranges and sets `out` to
/// them, sorted and without duplicates. Returns 0 and sets `out` to NULL if `pos` is not at a local or a
/// declared name. Uses in other modules are not found: only the main source is recorded.
/// The ranges are owned by the VM and stay valid until the next call of this function or of
/// `cl_vm_symbol_refs_to`, eval, compile, validate or reset.
size_t cl_vm_symbol_refs(CLVM* vm, uint32_t pos, const CLRange** out);

typedef enum {
    /// A local or a parameter.
    CL_ITEM_LOCAL,
    CL_ITEM_FUNCTION,
    CL_ITEM_TYPE,
    CL_ITEM_FIELD,
    /// A case of an enum, a choice or a C union.
    CL_ITEM_CASE,
    CL_ITEM_CONSTANT,
    CL_ITEM_GLOBAL,
    CL_ITEM_MODULE,
    CL_ITEM_OTHER,
    /// A function with a receiver.
    CL_ITEM_METHOD,
} CLItemKind;

/// Where a name comes from. A host can rank the names of a list by it.
typedef enum {
    /// A local or a parameter.
    CL_ORIGIN_LOCAL,
    /// Declared in the main source, or brought into it by a `use`.
    CL_ORIGIN_MAIN,
    /// Declared in another module.
    CL_ORIGIN_MODULE,
    /// A builtin: declared in a module whose names need no `use`.
    CL_ORIGIN_BUILTIN,
} CLItemOrigin;

/// A name that can be written at a place in the source, for completion.
typedef struct CLItem {
    CLBytes name;

    /// One line, like `CLSymbolInfo.detail`.
    CLBytes detail;

    CLItemKind kind;

    CLItemOrigin origin;
} CLItem;

/// Lists the members of the expression that ends at byte offset `pos` of the main source: the fields and
/// methods of its type and the cases of a C union (through `&T` and `^T`), or what a module or a type declares when the expression names
/// one (`math`, `Color`). For a value, a function of its type is listed if it has a receiver or its
/// first parameter takes the value (`fn P::twice(p P)`). Returns the number of items and sets `out` to them, sorted by name. Returns 0 and sets `out` to NULL if no
/// expression ends at `pos`.
/// To complete `v.` the host compiles the source without the `.` and asks at the end of `v`.
/// Needs `cl_vm_set_symbol_info`. Private members of other modules, hooks and operators are left out.
/// The items are owned by the VM and stay valid until the next call of this function or of `cl_vm_names_at`,
/// eval, compile, validate or reset.
size_t cl_vm_members_at(CLVM* vm, uint32_t pos, const CLItem** out);

/// Lists the names that can be used at byte offset `pos` of the main source: the locals and parameters that
/// the function around `pos` declares before it, what the main source declares and uses, and the builtins.
/// A name that is declared more than once is listed as the innermost declaration. Blocks are not told apart:
/// a local of a block that ended before `pos` is listed too.
/// The result, the need for `cl_vm_set_symbol_info` and the lifetime of the items are those of `cl_vm_members_at`.
size_t cl_vm_names_at(CLVM* vm, uint32_t pos, const CLItem** out);

/// Finds every place in the main source that names the symbol declared at byte offset `def_pos` of the source
/// `def_uri`. `cl_vm_symbol_at` reports a declaration in this form (`def_uri`, `def_pos`). To find the uses of a
/// symbol in the other sources of a project, compile each of them as the main source and call this.
/// The name in the declaration is included when the main source is the one that declares the symbol.
/// The result and its lifetime are those of `cl_vm_symbol_refs`. A call replaces the result of that function.
size_t cl_vm_symbol_refs_to(CLVM* vm, CLBytes def_uri, uint32_t def_pos, const CLRange** out);

/// A name of the main source and what it is. `kind` is a `CLItemKind`.
typedef struct CLToken {
    uint32_t pos;
    uint32_t end_pos;
    uint32_t kind;
} CLToken;

/// Lists the names of the main source that the last compile resolved, with what each one is, for highlighting
/// by meaning. Sorted by position, one entry per name, no overlaps. Keywords, literals, and names that did not
/// resolve or were not reached are not listed. Needs `cl_vm_set_symbol_info`.
/// The tokens are owned by the VM and stay valid until the next call of this function, eval, compile,
/// validate or reset.
size_t cl_vm_symbol_tokens(CLVM* vm, const CLToken** out);

typedef enum {
    /// `x := expr`: the type inferred for `x`. The range is the name, `detail` is the type.
    CL_HINT_LOCAL_TYPE = 0,
    /// A `return`, `break` or `continue` that waits for the fibers of a `scope` block before it leaves the block.
    /// The range is the statement, `detail` is the keyword.
    CL_HINT_SCOPE_EXIT = 1,
    /// A local (`x := ...`, `var x T = ...`) that is never used. The range is the name, `detail` is the name.
    /// A name that starts with `_` is not listed.
    CL_HINT_UNUSED_LOCAL = 2,
    /// A `use` whose module is never named. The range is the statement, `detail` is the name of the module. For an
    /// item of `use { a, b } from 'mod'` that is never named, the range and `detail` are the item.
    CL_HINT_UNUSED_USE = 3,
    /// An argument of a call to a function with two or more parameters. The range is the argument, `detail` is
    /// the name of its parameter in the function that the call picked out of the overloads. Not listed when the
    /// argument is a name that ends in the parameter's name (`width`, `self.width`, `old_width`).
    CL_HINT_PARAM_NAME = 4,
    /// A string literal passed as the pattern of `regex.compile` or the grammar of `peg.compile`, for an editor
    /// to compile ahead of the run. A literal with an interpolation is not listed. The range is the literal with its
    /// quotes, `detail` is the module (`regex` or `peg`).
    CL_HINT_PATTERN_LITERAL = 5,
    /// The `else` of a `switch` on a value of an error set, when it takes 1 to 3 names of the set. A name that is
    /// added to the set later goes to this `else` too, without a compile error. The range is the `else` keyword,
    /// `detail` is the names that no `case` names, as dot literals (`.Busy, .Denied`).
    CL_HINT_SWITCH_ELSE = 6,
} CLHintKind;

/// A note on the main source for an editor, see `cl_vm_symbol_hints`. `kind` is a `CLHintKind`.
typedef struct CLHint {
    uint32_t pos;
    uint32_t end_pos;
    uint32_t kind;
    CLBytes detail;
} CLHint;

/// Lists notes on the main source of the last compile: inferred types of locals, statements that wait for the
/// fibers of a `scope` block, the parameter names at the arguments of calls, the pattern literals of `regex.compile`
/// and `peg.compile`, the `else` of a `switch` on an error set, and, when the compile succeeded, the locals and `use`s
/// that are never used. A failed compile did not reach every use, so it lists no unused ones.
/// Sorted by position. Needs `cl_vm_set_symbol_info`.
/// The notes are owned by the VM and stay valid until the next call of this function, eval, compile, validate or
/// reset.
size_t cl_vm_symbol_hints(CLVM* vm, const CLHint** out);

// Allocate memory with the allocator of the VM. `cl_vm_init` uses `malloc`, `cl_vm_initx` and `cl_vm_init_mem` use what
// the host passed.
// Memory that is handed over to the VM must come from `cl_vm_allocb`, because the VM frees it with its own allocator:
// the source of a `CLLoaderResult` with `manage_src`, and the path that a `CLDlResolverFn` returns. The VM frees them
// by the `len` of what it is given, so `len` must be the size that was passed to `cl_vm_allocb`.
// `cl_vm_alloc` is for buffers of the host, such as those a WASM host shares with the library. It aligns the block to
// 8 bytes and returns only the pointer, so that a WASM caller receives a plain return value.
// `cl_vm_alloc` returns NULL and `cl_vm_allocb` the null string when the allocation fails.
void* cl_vm_alloc(CLVM* vm, size_t size);
CLBytes cl_vm_allocb(CLVM* vm, size_t size);

// Frees a block from `cl_vm_alloc`. `size` must be the size that was passed to `cl_vm_alloc`, with every allocator: the
// VM subtracts it from `cl_vm_memory_used`, which the memory limit is checked against, and passes it to the `free` of
// the host.
void cl_vm_free(CLVM* vm, void* ptr, size_t size);
// Frees bytes from `cl_vm_allocb` or from a function that returns bytes to free. `len` must be the length that was
// returned.
void cl_vm_freeb(CLVM* vm, CLBytes bytes);

/// Some API callbacks use this to report errors. The VM copies `msg`. Without memory for the copy, the error is
/// reported with an empty message.
void clReportApiError(CLVM* vm, CLBytes msg);

// Attach a userdata pointer inside the VM.
void* cl_vm_user_data(CLVM* vm);
void cl_vm_set_user_data(CLVM* vm, void* data);

void cl_vm_dump_bytecode(CLVM* vm);

// Verbose flag. In a debug build, this would print more logs.
extern bool clVerbose;

// Silent flag. Whether to print errors.
extern bool clSilent;

// -----------------------------------
// [ Threads ]
// -----------------------------------

CLVM* cl_thread_vm(CLThread* t);
CLAllocator cl_thread_allocator(CLThread* t);
// Whether the eval that runs on `t` is asked to stop: `cl_vm_interrupt` was called, or the eval is stopping.
// A host function that blocks for long (a wait, a long computation) calls this from time to time and returns early
// when it is true. The VM then stops at its next checkpoint and throws the result of the host function away, so the
// function only has to return some value of its return type. `cl_thread_interrupted` may be called from another
// thread while the host function runs.
bool cl_thread_interrupted(CLThread* t);

// A cleanup for a resource of the host that a script value stands in for, such as a running program.
typedef void (*CLCleanupFn)(void* ctx);
// Registers `fn(ctx)` to run when the values of the eval are freed without a call of their `@deinit`. This happens
// when the eval ends with a panic or an interrupt (`CL_ERROR_PANIC`, `CL_ERROR_INTERRUPT`, also for the locals that
// `persist_main` kept), and when the VM is deinited. The cleanup runs once and is then forgotten.
// Returns an id for `cl_vm_remove_cleanup`, or 0 without memory. A host function on any thread of the VM may call
// this. A panic on a spawned thread does not run the cleanup: use `cl_thread_add_cleanup` for a value of that thread.
uint64_t cl_vm_add_cleanup(CLVM* vm, CLCleanupFn fn, void* ctx);
// Like `cl_vm_add_cleanup`, for a value of the thread `t`. The cleanup also runs when `t` is a spawned thread that
// panics. If it is still registered when `t` ends, it is kept like one from `cl_vm_add_cleanup`. The returned id is
// for `cl_vm_remove_cleanup`.
uint64_t cl_thread_add_cleanup(CLThread* t, CLCleanupFn fn, void* ctx);
// Forgets a cleanup. Call it when the value was released as usual. Does nothing for an id that ran or was removed.
void cl_vm_remove_cleanup(CLVM* vm, uint64_t id);

typedef struct CLStackFrame {
    // Name identifier (e.g. function name, or "main")
    CLBytes name;
    // Starts at 0.
    uint32_t line;
    // Starts at 0.
    uint32_t col;
    // Where the line starts in the source file.
    uint32_t line_pos;
    uint32_t chunk;
} CLStackFrame;

typedef struct CLStackTrace {
    CLStackFrame* frames;
    size_t frames_len;
} CLStackTrace;

CLStackTrace cl_thread_panic_trace(CLThread* t);

/// Returns runtime panic summary, or the null string if the thread's last run did not panic or if there is no
/// memory for the summary. Must be freed with `cl_vm_freeb`.
CLBytes cl_thread_panic_summary(CLThread* t);

/// Return and parameters for host functions.
/// The parameters are read one by one in the order they are declared, each with the function of its type
/// (`cl_thread_str`, `cl_thread_int`, ..., or `cl_thread_param` with its size). Every call moves on to the next
/// parameter, so reading out of order or with another type returns the bytes of another parameter.
/// `cl_thread_ret` returns the slot for the return value and may be called before or after the parameters are
/// read, but not in between: it starts the parameters over from the first.
void* cl_thread_ret(CLThread* t, size_t size);
CLRet cl_thread_ret_panic(CLThread* t, CLBytes msg);
void* cl_thread_param(CLThread* t, size_t size);
// Reads a `str` parameter. The caller lends it: it stays valid until the host function returns, and the host function
// does not release it. A string that the host keeps longer is copied (`cl_str_init` of its bytes).
CLstr cl_thread_str(CLThread* t);
void* cl_thread_ptr(CLThread* t);
double cl_thread_float(CLThread* t);
float cl_thread_f32(CLThread* t);
int64_t cl_thread_int(CLThread* t);
int32_t cl_thread_i32(CLThread* t);
int16_t cl_thread_i16(CLThread* t);
int8_t cl_thread_i8(CLThread* t);
uint64_t cl_thread_r64(CLThread* t);
uint32_t cl_thread_r32(CLThread* t);
uint16_t cl_thread_r16(CLThread* t);
uint8_t cl_thread_byte(CLThread* t);
// Reads a `[]T` parameter, which the host function owns and releases with `cl_slice_deinit`.
CLSlice cl_thread_slice(CLThread* t);
// Reads a `[&]T` or `[&const]T` parameter. The elements belong to the caller and are valid until the host function
// returns. `ptr` can be null when `len` is 0.
CLSpan cl_thread_span(CLThread* t);

void cl_thread_release(CLThread* t, CLValue val);
void cl_thread_retain(CLThread* t, CLValue val);

// Releases the value that the last eval returned in its `CLEvalResult`. The result must not be read after this.
// Does nothing when there is no result. A host that counts references (`cl_thread_rc`) calls it first.
void cl_vm_release_result(CLVM* vm);

// Gets the current global reference count.
// NOTE: This will panic if the lib was not built with `Trace`.
// RELATED: `cl_thread_count_objects()`
size_t cl_thread_rc(CLThread* t);

// Logs eval stats about the thread.
void cl_thread_dump_stats(CLThread* t);

// Returns the number of live objects on the thread's heap.
size_t cl_thread_count_objects(CLThread* t);

// TRACE mode: Dump live objects recorded in global object map.
void cl_thread_dump_live_objects(CLThread* t);

void cl_thread_signal_host_panic(CLThread* t);
void cl_thread_signal_host_segfault(CLThread* t);

typedef struct CLMemoryCheck {
    uint32_t num_cyc_objects;
} CLMemoryCheck;

// Counts the objects that a reference cycle keeps alive. The count is valid only when nothing else holds a heap
// object of the thread: after an eval without `persist_main` and `single_run`, once the host released the result
// (`cl_vm_release_result`) and its own references (`cl_thread_retain`). Every object that is left then is in a cycle
// or kept by one. When the host kept no reference, the eval itself already panics for a cycle (docs: Cycle detection).
CLMemoryCheck cl_thread_check_memory(CLThread* t);

typedef struct CLTraceInfo {
    uint32_t num_retains;
    uint32_t num_releases;
} CLTraceInfo;

CLTraceInfo cl_thread_trace_info(CLThread* t);

// -----------------------------------
// [ Modules ]
// -----------------------------------

void cl_mod_set_data(CLSym* mod, void* data);
void* cl_mod_get_data(CLSym* mod);
// Adds a binding from a module loader. Without memory for it, the compile that is loading the module fails.
void cl_mod_add_func(CLSym* mod, CLBytes name, CLBindFunc binding);
void cl_mod_add_type(CLSym* mod, CLBytes name, CLBindType binding);
void cl_mod_add_global(CLSym* mod, CLBytes name, CLBindGlobal binding);
void cl_mod_on_destroy(CLSym* mod, CLModuleOnDestroyFn on_destroy);
void cl_mod_on_load(CLSym* mod, CLModuleOnLoadFn on_load);
void cl_mod_set_fallback_func(CLSym* mod, CLBindFunc binding);
// Makes the compiler check and generate the body of a function of the module only when the program reaches the
// function (a call, a function value, a trait object of the type that implements it). This holds for the instances
// of the module's templates too, also with error recovery (`cl_vm_set_error_recovery`), which checks every other
// body. A large library then costs only what a script uses. An error in a body that the program does not reach is not
// reported. The standard modules are loaded this way.
void cl_mod_lazy_bodies(CLSym* mod);
// Marks the module as part of the standard library, like the modules of the CLI. Do not use it for a script's own
// modules, because the compiler trusts such a module as it trusts core:
// - Its source may call the internals of core (the `@` functions, such as the fiber helpers `@in_fiber` and
//   `@await_fd`).
// - `deny_spawn` and `deny_ffi` do not check its source.
// - The compiler assumes that its calls run no code of the script, so the borrows that they take are not marked at
//   run time.
// The bodies of the module are also checked lazily (`cl_mod_lazy_bodies`), and parsed only when they are reached: a
// syntax error in a body that the program does not reach is reported only with error recovery. A body is the lines
// deeper than its declaration, with the lines inside open brackets: a line that continues an expression (after a
// binary operator, before an `else`) is not part of it at or below the indent of the declaration.
void cl_mod_std(CLSym* mod);

// Each module binding registers the relevant functions and returns the source that should be returned to the module loader.
// Source returned is static memory. When returning the source to the module loader either `manage_src` should be false or it should be duplicated with `cl_vm_allocb` .
typedef CLBytes (*CLModuleBindFn)(CLVM* vm, CLSym* mod);
CLBytes cl_mod_bind_core(CLVM* vm, CLSym* mod);
CLBytes cl_mod_bind_cy(CLVM* vm, CLSym* mod);
CLBytes cl_mod_bind_c(CLVM* vm, CLSym* mod);
CLBytes cl_mod_bind_io(CLVM* vm, CLSym* mod);
CLBytes cl_mod_bind_meta(CLVM* vm, CLSym* mod);
CLBytes cl_mod_bind_math(CLVM* vm, CLSym* mod);
CLBytes cl_mod_bind_test(CLVM* vm, CLSym* mod);
CLBytes cl_mod_bind_time(CLVM* vm, CLSym* mod);
CLBytes cl_mod_bind_json(CLVM* vm, CLSym* mod);
CLBytes cl_mod_bind_peg(CLVM* vm, CLSym* mod);
CLBytes cl_mod_bind_regex(CLVM* vm, CLSym* mod);
CLBytes cl_mod_bind_toon(CLVM* vm, CLSym* mod);
CLBytes cl_mod_bind_path(CLVM* vm, CLSym* mod);
CLBytes cl_mod_bind_random(CLVM* vm, CLSym* mod);
CLBytes cl_mod_bind_retry(CLVM* vm, CLSym* mod);
CLBytes cl_mod_bind_encoding(CLVM* vm, CLSym* mod);
CLBytes cl_mod_bind_hash(CLVM* vm, CLSym* mod);
CLBytes cl_mod_bind_url(CLVM* vm, CLSym* mod);
CLBytes cl_mod_bind_term(CLVM* vm, CLSym* mod);
CLBytes cl_mod_bind_diff(CLVM* vm, CLSym* mod);
CLBytes cl_mod_bind_log(CLVM* vm, CLSym* mod);
CLBytes cl_mod_bind_crypto(CLVM* vm, CLSym* mod);
CLBytes cl_mod_bind_glob(CLVM* vm, CLSym* mod);
CLBytes cl_mod_bind_csv(CLVM* vm, CLSym* mod);
CLBytes cl_mod_bind_binary(CLVM* vm, CLSym* mod);
CLBytes cl_mod_bind_cbor(CLVM* vm, CLSym* mod);
CLBytes cl_mod_bind_numeric(CLVM* vm, CLSym* mod);
CLBytes cl_mod_bind_compress(CLVM* vm, CLSym* mod);
CLBytes cl_mod_bind_tls(CLVM* vm, CLSym* mod);
CLBytes cl_mod_bind_toml(CLVM* vm, CLSym* mod);
CLBytes cl_mod_bind_xml(CLVM* vm, CLSym* mod);

// -----------------------------------
// [ Symbols ]
// -----------------------------------

// Expand type template for given arguments.
// Returns `NULL` if the expansion fails. During a compile (called from a module loader or a `CLCreateTypeFn`)
// the compile then fails with that error.
CLType* clExpandTypeTemplate(CLVM* vm, CLSym* type_t, const CLType* param_types, const CLValue* args, size_t nargs);

// Find and return the type from a given type specifier (a symbol name in main, then in the builtins).
// Returns `NULL` before the first compile, if the symbol could not be found or the symbol is not a type.
// Returns `NULL` for a template expansion that doesn't already exist. Use `clExpandTypeTemplate` to create one.
// Also `NULL` if the allocator of the VM fails.
// If a type is returned, the type specifier is memoized to return the same result.
CLType* cl_find_type(CLVM* vm, CLBytes spec);

// -----------------------------------
// [ Values ]
// -----------------------------------

// Returns a short description of a value given its type id: the name of the type in backticks, then the value.
// Structs, containers and pointers to objects show what they hold, at most 3 levels deep and 10 elements for each
// container. A long string is cut. A value of a type without a text form, such as a function, shows only the type name.
// The description of a `void` is empty.
// Must be freed with `cl_vm_freeb`. Returns the null string when there is no memory.
CLBytes cl_value_desc(CLVM* vm, CLTypeId val_t, CLValue* val);

// Symbol value, or -1 when there is no memory for a new symbol.
int64_t cl_symbol(CLVM* vm, CLBytes str);
int64_t cl_error(CLVM* vm, CLBytes str);

// The functions below that create a value in a host function (`cl_str_init`, `cl_astr_init`, `cl_ustr_init`,
// `cl_slice_init`, `cl_new_func_union`, `cl_lift`, `cl_array_empty`, `cl_map_empty`) do not abort when they
// cannot allocate. They return an empty string, an empty slice or the value 0. The host function must not use that
// value or store it in another value. It frees what it holds and returns as soon as it can. Whatever it returns, the
// call then ends with `panic: OutOfMemory`, unless it returned a panic from `cl_thread_ret_panic`, which is kept.

// `cl_str_init` is the recommended way to initialize a new string.
// `cl_astr_init` takes an ASCII string and `cl_ustr_init` a UTF-8 string. Neither checks the bytes.
CLstr cl_str_init(CLThread* t, CLBytes str);
CLstr cl_astr_init(CLThread* t, CLBytes str);
CLstr cl_ustr_init(CLThread* t, CLBytes str);
void cl_str_deinit(CLThread* t, CLstr* str);
CLBytes cl_str_bytes(CLstr str);
CLBytes cl_object_string(CLThread* t, CLValue val);  // Conversion from value to a basic string description. The null string when there is no memory.

// Initializes a new slice with undefined elements.
CLSlice cl_slice_init(CLThread* t, size_t num_elems, size_t elem_size);
// Releases a slice that a host function owns, such as a `[]T` param from `cl_thread_slice`.
// `elem_t` is the element type, or NULL when the elements are not managed.
// The elements are destructed only when this slice holds the last reference to the buffer.
void cl_slice_deinit(CLThread* t, CLType* elem_t, CLSlice* s);

// Functions. `cl_vm_ensure_func_sig` returns NULL when there is no memory.
CLFuncSig* cl_vm_ensure_func_sig(CLVM* vm, const CLType* params, size_t nparams, CLType* ret_t);
CLValue cl_new_func_union(CLThread* t, CLType* union_t, CLHostFn func);

// Types.
CLType* cl_type_from_id(CLVM* vm, CLTypeId id);
CLTypeId cl_type_id(CLType* type);

// Consumes and lifts a value (given as a pointer to the value) to the heap.
CLValue cl_lift(CLThread* t, CLType* type, void* value);

// Creates an empty array value.
// Expects an array type `Array[T]` as `array_t` which can be obtained from `clExpandTypeTemplate` or `cl_find_type`.
CLValue cl_array_empty(CLThread* t, CLType* array_t);

// Creates an empty map value. Expects a map type `Map[K, V]` as `map_t`.
CLValue cl_map_empty(CLThread* t, CLType* map_t);

#ifdef __cplusplus
} // extern "C"
#endif // __cplusplus

#endif // !CYBER_H