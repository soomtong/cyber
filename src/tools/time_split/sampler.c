// Samples the stack of the main thread about every 0.13 ms from inside the process, for time_split.py. macOS on arm64.
//
// It is loaded with DYLD_INSERT_LIBRARIES and appends one line per sample to the file $SAMPLER_OUT: the functions from
// the innermost to the outermost, each followed by `;`. After `execBytecode` at the top there is a field `+<hex>` with
// the offset of the instruction. The second function comes from the link register and has a `~`, because it can repeat
// the next one. A process that a signal ends writes nothing.
#include <dlfcn.h>
#include <mach/mach.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#define DEPTH 48
#define MAX_SAMPLES 400000

static uintptr_t (*samples)[DEPTH];
static int count;
static volatile int stop;
static int full;
static mach_port_t target;
static pthread_t sampler;
static uintptr_t stack_low, stack_high;

// Removes the pointer authentication bits.
static uintptr_t address(uintptr_t p) { return p & 0x0000007fffffffffULL; }

// Nothing here may allocate or lock: the main thread can be stopped while it holds the lock of the allocator.
static void take(void) {
    if (count == MAX_SAMPLES) {
        full = 1;
        return;
    }
    if (thread_suspend(target) != KERN_SUCCESS) return;
    arm_thread_state64_t state;
    mach_msg_type_number_t size = ARM_THREAD_STATE64_COUNT;
    if (thread_get_state(target, ARM_THREAD_STATE64, (thread_state_t)&state, &size) == KERN_SUCCESS) {
        uintptr_t* out = samples[count++];
        int i = 0;
        out[i++] = address(arm_thread_state64_get_pc(state));
        out[i++] = address(arm_thread_state64_get_lr(state));
        uintptr_t fp = arm_thread_state64_get_fp(state);
        while (i < DEPTH - 1 && fp >= stack_low && fp < stack_high - 16 && (fp & 7) == 0) {
            uintptr_t next = ((uintptr_t*)fp)[0];
            uintptr_t ret = address(((uintptr_t*)fp)[1]);
            if (ret == 0) break;
            out[i++] = ret;
            if (next <= fp) break;
            fp = next;
        }
    }
    thread_resume(target);
}

static void* run(void* arg) {
    (void)arg;
    struct timespec pause = {0, 80000};
    while (!stop) {
        nanosleep(&pause, NULL);
        take();
    }
    return NULL;
}

__attribute__((constructor)) static void start(void) {
    // Programs that the script starts are not sampled.
    unsetenv("DYLD_INSERT_LIBRARIES");
    if (getenv("SAMPLER_OUT") == NULL) return;
    samples = calloc(MAX_SAMPLES, sizeof(*samples));
    if (samples == NULL) return;
    target = mach_thread_self();
    stack_high = (uintptr_t)pthread_get_stackaddr_np(pthread_self());
    stack_low = stack_high - pthread_get_stacksize_np(pthread_self());
    if (pthread_create(&sampler, NULL, run, NULL) != 0) samples = NULL;
}

__attribute__((destructor)) static void finish(void) {
    if (samples == NULL) return;
    stop = 1;
    pthread_join(sampler, NULL);
    if (full) fprintf(stderr, "sampler: only the first %d samples are kept\n", MAX_SAMPLES);
    FILE* f = fopen(getenv("SAMPLER_OUT"), "a");
    if (f == NULL) return;
    for (int k = 0; k < count; k++) {
        // The link register can be 0, so only a 0 after it ends the stack.
        for (int i = 0; i < DEPTH && (i < 2 || samples[k][i] != 0); i++) {
            Dl_info info;
            const char* name = "?";
            uintptr_t pc = samples[k][i];
            if (pc != 0 && dladdr((void*)pc, &info) != 0 && info.dli_sname != NULL) name = info.dli_sname;
            fprintf(f, "%s%s;", i == 1 ? "~" : "", name);
            if (i == 0 && strcmp(name, "execBytecode") == 0) fprintf(f, "+%lx;", pc - (uintptr_t)info.dli_saddr);
        }
        fputc('\n', f);
    }
    fclose(f);
}
