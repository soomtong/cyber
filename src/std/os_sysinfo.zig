//! What the system says about itself: time since boot, memory, load, disk space and the user, for `os.uptime`,
//! `os.memory`, `os.process_memory`, `os.load_avg`, `os.disk_usage` and `os.user`.
//!
//! `_sys_info(op, path, out)` writes its numbers to `out` and returns 0, -1 when the system does not tell, or the code
//! of the error: `errno` on POSIX and `GetLastError` on Windows. Linux reads `/proc` and makes system calls without
//! libc, so a static build gives the same answers.

const std = @import("std");
const builtin = @import("builtin");
const C = @import("../capi.zig");
const win_path = @import("win_path.zig");

const is_wasm = builtin.target.cpu.arch.isWasm();
const os_tag = builtin.os.tag;
const linux = std.os.linux;

const Op = enum(i64) { uptime = 0, memory = 1, rss = 2, disk = 3, ids = 4, load = 5 };

const IntSpan = extern struct { ptr: [*]i64, len: u64 };

/// `fn _sys_info(op int, path str, out [&]int) -> int`.
pub fn sysInfo(t: *C.Thread) anyerror!C.Ret {
    const ret = C.thread_ret(t, i64);
    const op_n = C.thread_int(t);
    const path = C.str_bytes(C.thread_param(t, C.str));
    const out_span = C.thread_param(t, IntSpan);
    if (out_span.len < 3 or op_n < 0 or op_n > @intFromEnum(Op.load)) return C.thread_ret_panic(t, "Bad request.");
    const out = out_span.ptr[0..@intCast(out_span.len)];
    if (comptime is_wasm) {
        ret.* = -1;
        return C.RetOk;
    }
    const op: Op = @enumFromInt(op_n);
    if (std.mem.indexOfScalar(u8, path, 0) != null) {
        // EINVAL, and ERROR_INVALID_NAME on Windows: both are `error.InvalidArgument`.
        ret.* = if (os_tag == .windows) 123 else 22;
        return C.RetOk;
    }
    ret.* = switch (os_tag) {
        .linux => try linuxInfo(C.thread_allocator(t), op, path, out),
        .macos => try macosInfo(C.thread_allocator(t), op, path, out),
        .windows => try windowsInfo(C.thread_allocator(t), op, path, out),
        else => -1,
    };
    return C.RetOk;
}

/// `fn _user_name() -> str`: the name of the user that runs the process in the user database, or `''`.
pub fn userName(t: *C.Thread) anyerror!C.Ret {
    const ret = C.thread_ret(t, C.str);
    var buf: [256]u8 = undefined;
    const name = try lookupUserName(C.thread_allocator(t), &buf);
    ret.* = C.str_init(t, name);
    return C.RetOk;
}

/// The name of the user in the user database, copied to `buf`, or `""`.
fn lookupUserName(alloc: std.mem.Allocator, buf: *[256]u8) ![]const u8 {
    if (comptime is_wasm or os_tag == .windows or !builtin.link_libc) return "";
    var size: usize = 1024;
    while (size <= 1 << 20) : (size *= 4) {
        const db = try alloc.alloc(u8, size);
        defer alloc.free(db);
        var pw: std.c.passwd = undefined;
        var res: ?*std.c.passwd = null;
        const rc = std.c.getpwuid_r(std.c.getuid(), &pw, db.ptr, db.len, &res);
        if (rc == @intFromEnum(std.c.E.RANGE)) continue;
        if (rc != 0 or res == null) return "";
        const name = std.mem.span(pw.name orelse return "");
        if (name.len > buf.len) return "";
        @memcpy(buf[0..name.len], name);
        return buf[0..name.len];
    }
    return "";
}

fn clampInt(v: u64) i64 {
    return if (v > std.math.maxInt(i64)) std.math.maxInt(i64) else @intCast(v);
}

fn mulInt(a: u64, b: u64) i64 {
    const r = std.math.mul(u64, a, b) catch return std.math.maxInt(i64);
    return clampInt(r);
}

/// A load average as millionths, so that it passes as an int.
fn loadMicros(v: f64) i64 {
    if (!(v >= 0)) return 0;
    return @intFromFloat(@round(@min(v, 1e12) * 1_000_000));
}

// Linux.

fn linuxErr(rc: usize) ?i64 {
    const e = linux.errno(rc);
    return if (e == .SUCCESS) null else @intFromEnum(e);
}

/// Reads a small file of `/proc` into `buf`: the bytes read, the negated error code, or `no_proc`.
const no_proc: i64 = std.math.minInt(i64);

/// The code that `_sys_info` returns for a failed `readProc`.
fn procErr(n: i64) i64 {
    return if (n == no_proc) -1 else -n;
}

fn readProc(path: [*:0]const u8, buf: []u8) i64 {
    const fd_rc = linux.open(path, .{ .ACCMODE = .RDONLY, .CLOEXEC = true }, 0);
    if (linuxErr(fd_rc)) |e| {
        // Without `/proc`, as in a chroot, the system does not tell.
        if (e == @intFromEnum(linux.E.NOENT)) return no_proc;
        return -e;
    }
    const fd: linux.fd_t = @intCast(fd_rc);
    defer _ = linux.close(fd);
    var n: usize = 0;
    while (n < buf.len) {
        const rc = linux.read(fd, buf[n..].ptr, buf.len - n);
        if (linuxErr(rc)) |e| {
            if (e == @intFromEnum(linux.E.INTR)) continue;
            return -e;
        }
        if (rc == 0) break;
        n += rc;
    }
    return @intCast(n);
}

/// The number in kB after `key` in `/proc/meminfo`, as bytes.
fn meminfoField(text: []const u8, key: []const u8) ?u64 {
    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |line| {
        if (!std.mem.startsWith(u8, line, key)) continue;
        const rest = std.mem.trim(u8, line[key.len..], " \t");
        const end = std.mem.indexOfScalar(u8, rest, ' ') orelse rest.len;
        const kb = std.fmt.parseInt(u64, rest[0..end], 10) catch return null;
        return std.math.mul(u64, kb, 1024) catch std.math.maxInt(i64);
    }
    return null;
}

/// `struct statfs` of the 64-bit Linux ABIs.
const LinuxStatfs = extern struct {
    type: i64,
    bsize: i64,
    blocks: u64,
    bfree: u64,
    bavail: u64,
    files: u64,
    ffree: u64,
    fsid: [2]i32,
    namelen: i64,
    frsize: i64,
    flags: i64,
    spare: [4]i64,
};

fn linuxInfo(alloc: std.mem.Allocator, op: Op, path: []const u8, out: []i64) !i64 {
    switch (op) {
        .uptime => {
            var ts: linux.timespec = undefined;
            if (linuxErr(linux.clock_gettime(.BOOTTIME, &ts))) |e| return e;
            out[0] = ts.sec;
        },
        .memory => {
            var buf: [8192]u8 = undefined;
            const n = readProc("/proc/meminfo", &buf);
            if (n < 0) return procErr(n);
            const text = buf[0..@intCast(n)];
            const total = meminfoField(text, "MemTotal:") orelse return -1;
            // `MemAvailable` came in Linux 3.14. Before it, free memory and the page cache are the nearest.
            const avail = meminfoField(text, "MemAvailable:") orelse
                (meminfoField(text, "MemFree:") orelse 0) +| (meminfoField(text, "Cached:") orelse 0);
            out[0] = clampInt(total);
            out[1] = clampInt(@min(avail, total));
        },
        .rss => {
            var buf: [256]u8 = undefined;
            const n = readProc("/proc/self/statm", &buf);
            if (n < 0) return procErr(n);
            var fields = std.mem.tokenizeAny(u8, buf[0..@intCast(n)], " \n");
            _ = fields.next() orelse return -1;
            const pages = std.fmt.parseInt(u64, fields.next() orelse return -1, 10) catch return -1;
            out[0] = mulInt(pages, std.heap.pageSize());
        },
        .disk => {
            // `LinuxStatfs` is the `struct statfs` of these. 32-bit ones need `statfs64`, and s390x and mips64 order it
            // otherwise.
            switch (comptime builtin.cpu.arch) {
                .x86_64, .aarch64, .riscv64, .loongarch64 => {},
                else => return -1,
            }
            const pathz = try alloc.dupeSentinel(u8, path, 0);
            defer alloc.free(pathz);
            var st: LinuxStatfs = undefined;
            while (true) {
                const rc = linux.syscall2(.statfs, @intFromPtr(pathz.ptr), @intFromPtr(&st));
                if (linuxErr(rc)) |e| {
                    if (e == @intFromEnum(linux.E.INTR)) continue;
                    return e;
                }
                break;
            }
            // As `statvfs` and `df`: the blocks count in fragments, and a file system without them gives 0.
            const unit: u64 = @intCast(if (st.frsize > 0) st.frsize else @max(st.bsize, 0));
            out[0] = mulInt(st.blocks, unit);
            out[1] = mulInt(st.bfree, unit);
            out[2] = mulInt(st.bavail, unit);
        },
        .ids => {
            out[0] = linux.getuid();
            out[1] = linux.getgid();
        },
        .load => {
            var buf: [256]u8 = undefined;
            const n = readProc("/proc/loadavg", &buf);
            if (n < 0) return procErr(n);
            var fields = std.mem.tokenizeScalar(u8, buf[0..@intCast(n)], ' ');
            for (0..3) |i| {
                const v = std.fmt.parseFloat(f64, fields.next() orelse return -1) catch return -1;
                out[i] = loadMicros(v);
            }
        },
    }
    return 0;
}

// macOS.

const mac = struct {
    extern "c" fn sysctlbyname(name: [*:0]const u8, oldp: ?*anyopaque, oldlenp: ?*usize, newp: ?*anyopaque, newlen: usize) c_int;
    extern "c" fn mach_host_self() u32;
    extern "c" fn host_page_size(host: u32, size: *usize) c_int;
    extern "c" fn mach_port_deallocate(task: u32, name: u32) c_int;
    extern "c" fn host_statistics64(host: u32, flavor: c_int, info: *anyopaque, count: *u32) c_int;
    extern "c" var mach_task_self_: u32;
    extern "c" fn task_info(task: u32, flavor: c_int, info: *anyopaque, count: *u32) c_int;
    extern "c" fn getloadavg(loads: [*]f64, n: c_int) c_int;
    extern "c" fn getuid() u32;
    extern "c" fn getgid() u32;
    const statfs = switch (builtin.cpu.arch) {
        .x86_64 => @extern(*const fn ([*:0]const u8, *Statfs) callconv(.c) c_int, .{ .name = "statfs$INODE64" }),
        else => @extern(*const fn ([*:0]const u8, *Statfs) callconv(.c) c_int, .{ .name = "statfs" }),
    };

    const HOST_VM_INFO64 = 4;
    const MACH_TASK_BASIC_INFO = 20;

    const VmStatistics64 = extern struct {
        free_count: u32,
        active_count: u32,
        inactive_count: u32,
        wire_count: u32,
        zero_fill_count: u64,
        reactivations: u64,
        pageins: u64,
        pageouts: u64,
        faults: u64,
        cow_faults: u64,
        lookups: u64,
        hits: u64,
        purges: u64,
        purgeable_count: u32,
        speculative_count: u32,
        decompressions: u64,
        compressions: u64,
        swapins: u64,
        swapouts: u64,
        compressor_page_count: u32,
        throttled_count: u32,
        external_page_count: u32,
        internal_page_count: u32,
        total_uncompressed_pages_in_compressor: u64,
    };

    const TaskBasicInfo = extern struct {
        virtual_size: u64,
        resident_size: u64,
        resident_size_max: u64,
        user_time: [2]i32,
        system_time: [2]i32,
        policy: i32,
        suspend_count: i32,
    };

    const Statfs = extern struct {
        bsize: u32,
        iosize: i32,
        blocks: u64,
        bfree: u64,
        bavail: u64,
        files: u64,
        ffree: u64,
        fsid: [2]i32,
        owner: u32,
        type: u32,
        flags: u32,
        fssubtype: u32,
        fstypename: [16]u8,
        mntonname: [1024]u8,
        mntfromname: [1024]u8,
        flags_ext: u32,
        reserved: [7]u32,
    };

    const Timeval = extern struct { sec: i64, usec: i32 };
};

fn cErrno() i64 {
    return @intFromEnum(std.c.errno(@as(c_int, -1)));
}

fn macosInfo(alloc: std.mem.Allocator, op: Op, path: []const u8, out: []i64) !i64 {
    if (comptime os_tag != .macos) unreachable;
    switch (op) {
        .uptime => {
            var boot: mac.Timeval = undefined;
            var len: usize = @sizeOf(mac.Timeval);
            if (mac.sysctlbyname("kern.boottime", &boot, &len, null, 0) != 0) return cErrno();
            var now: std.c.timespec = undefined;
            if (std.c.clock_gettime(std.c.CLOCK.REALTIME, &now) != 0) return cErrno();
            out[0] = @max(now.sec - boot.sec, 0);
        },
        .memory => {
            var total: u64 = 0;
            var len: usize = @sizeOf(u64);
            if (mac.sysctlbyname("hw.memsize", &total, &len, null, 0) != 0) return cErrno();
            const host = mac.mach_host_self();
            defer _ = mac.mach_port_deallocate(mac.mach_task_self_, host);
            var vm: mac.VmStatistics64 = undefined;
            var count: u32 = @sizeOf(mac.VmStatistics64) / @sizeOf(u32);
            if (mac.host_statistics64(host, mac.HOST_VM_INFO64, &vm, &count) != 0) return -1;
            // The counts are in pages of the kernel, which are 16 KiB on Apple silicon also for an x86_64 process.
            var page: usize = 0;
            if (mac.host_page_size(host, &page) != 0 or page == 0) page = std.heap.pageSize();
            // As psutil: the free pages and the inactive ones, which the system takes back first.
            const pages = @as(u64, vm.free_count) + vm.inactive_count;
            out[0] = clampInt(total);
            out[1] = @min(mulInt(pages, page), clampInt(total));
        },
        .rss => {
            var info: mac.TaskBasicInfo = undefined;
            var count: u32 = @sizeOf(mac.TaskBasicInfo) / @sizeOf(u32);
            if (mac.task_info(mac.mach_task_self_, mac.MACH_TASK_BASIC_INFO, &info, &count) != 0) return -1;
            out[0] = clampInt(info.resident_size);
        },
        .disk => {
            const pathz = try alloc.dupeSentinel(u8, path, 0);
            defer alloc.free(pathz);
            var st: mac.Statfs = undefined;
            if (mac.statfs(pathz.ptr, &st) != 0) return cErrno();
            out[0] = mulInt(st.blocks, st.bsize);
            out[1] = mulInt(st.bfree, st.bsize);
            out[2] = mulInt(st.bavail, st.bsize);
        },
        .ids => {
            out[0] = mac.getuid();
            out[1] = mac.getgid();
        },
        .load => {
            var loads: [3]f64 = undefined;
            if (mac.getloadavg(&loads, 3) != 3) return -1;
            for (loads, 0..) |v, i| out[i] = loadMicros(v);
        },
    }
    return 0;
}

// Windows.

const win = struct {
    const BOOL = std.os.windows.BOOL;
    const HANDLE = std.os.windows.HANDLE;
    extern "kernel32" fn GetTickCount64() callconv(.winapi) u64;
    extern "kernel32" fn GlobalMemoryStatusEx(status: *MemoryStatusEx) callconv(.winapi) BOOL;
    extern "kernel32" fn K32GetProcessMemoryInfo(process: HANDLE, counters: *ProcessMemoryCounters, cb: u32) callconv(.winapi) BOOL;
    extern "kernel32" fn GetCurrentProcess() callconv(.winapi) HANDLE;
    extern "kernel32" fn GetDiskFreeSpaceExW(dir: [*:0]const u16, avail: *u64, total: *u64, free: *u64) callconv(.winapi) BOOL;
    extern "kernel32" fn GetLastError() callconv(.winapi) u32;

    const MemoryStatusEx = extern struct {
        length: u32,
        memory_load: u32,
        total_phys: u64,
        avail_phys: u64,
        total_page_file: u64,
        avail_page_file: u64,
        total_virtual: u64,
        avail_virtual: u64,
        avail_extended_virtual: u64,
    };

    const ProcessMemoryCounters = extern struct {
        cb: u32,
        page_fault_count: u32,
        peak_working_set_size: usize,
        working_set_size: usize,
        quota_peak_paged_pool_usage: usize,
        quota_paged_pool_usage: usize,
        quota_peak_non_paged_pool_usage: usize,
        quota_non_paged_pool_usage: usize,
        pagefile_usage: usize,
        peak_pagefile_usage: usize,
    };
};

fn windowsInfo(alloc: std.mem.Allocator, op: Op, path: []const u8, out: []i64) !i64 {
    if (comptime os_tag != .windows) unreachable;
    switch (op) {
        .uptime => out[0] = clampInt(win.GetTickCount64() / 1000),
        .memory => {
            var st: win.MemoryStatusEx = std.mem.zeroes(win.MemoryStatusEx);
            st.length = @sizeOf(win.MemoryStatusEx);
            if (!win.GlobalMemoryStatusEx(&st).toBool()) return win.GetLastError();
            out[0] = clampInt(st.total_phys);
            out[1] = clampInt(st.avail_phys);
        },
        .rss => {
            var pmc: win.ProcessMemoryCounters = std.mem.zeroes(win.ProcessMemoryCounters);
            pmc.cb = @sizeOf(win.ProcessMemoryCounters);
            if (!win.K32GetProcessMemoryInfo(win.GetCurrentProcess(), &pmc, pmc.cb).toBool()) return win.GetLastError();
            out[0] = clampInt(pmc.working_set_size);
        },
        .disk => {
            // A long path gets the `\\?\` prefix.
            const wpath = win_path.prefixedW(alloc, path, false) catch |err| switch (err) {
                error.OutOfMemory => return err,
                // ERROR_INVALID_NAME
                error.InvalidWtf8 => return 123,
            };
            defer alloc.free(wpath);
            var avail: u64 = 0;
            var total: u64 = 0;
            var free: u64 = 0;
            if (!win.GetDiskFreeSpaceExW(wpath.ptr, &avail, &total, &free).toBool()) {
                const code = win.GetLastError();
                // ERROR_DIRECTORY: it takes only a directory, so ask for the one that holds the file, as CPython's
                // `shutil.disk_usage` does. A path that ends with a separator names a directory, so a file there is
                // `NotADirectory`, as on POSIX.
                if (code != 267 or (path.len > 0 and std.fs.path.isSep(path[path.len - 1]))) return code;
                const dir = std.fs.path.dirnameWindows(path) orelse ".";
                const wdir = win_path.prefixedW(alloc, dir, false) catch |err| switch (err) {
                    error.OutOfMemory => return err,
                    error.InvalidWtf8 => return 123,
                };
                defer alloc.free(wdir);
                if (!win.GetDiskFreeSpaceExW(wdir.ptr, &avail, &total, &free).toBool()) return win.GetLastError();
            }
            out[0] = clampInt(total);
            out[1] = clampInt(free);
            out[2] = clampInt(avail);
        },
        .ids, .load => return -1,
    }
    return 0;
}
