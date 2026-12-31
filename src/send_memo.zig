//! The memo of the boxes that one transfer of `spawn` has copied (`docs/decisions/project_box_send.md`).
//!
//! A transfer is the arguments of one `spawn` or the result of one spawned thread. Within it, a box `^T` that is seen
//! again gets the copy made the first time, so two references to one object still share one object on the other
//! thread, and a ring of boxes ends. The memo belongs to the thread that runs the transfer, which is the only thread
//! that touches it: the spawning thread for the arguments, the receiving thread for a result. Transfers can nest on
//! one thread (a `@send` of the program that spawns and awaits), so each has its own table on a stack.
//!
//! The memo holds no reference to the originals. Instead the heap of the running thread forgets an object when it
//! frees it (`Heap.foreignFree`), so a box that a `@send` of the program made, sent and freed cannot be taken for a later
//! box at the same address. The originals of a result live in the heap of the finished thread, which frees nothing
//! during the transfer.
//!
//! A transfer of arguments makes objects in the heap of the new thread, which has not started yet. A `@send` of the
//! program can drop such a copy again (`_ = dst.send(&self.a)`), and then the running thread releases it. The table
//! keeps those objects (`foreign`), so that the running heap frees them in the heap of `dst`, and in a build with traces
//! counts them there (`Heap.traceOwner`). Byte buffers need no entry: the running heap does not know them
//! (`Heap.free_byte_buffer`).
//!
//! The end of a transfer of arguments checks what the `@send` of the program did with the copies
//! (`docs/decisions/project_send_verify.md`): it counts the references to each copy in the value that it sends (`mark`)
//! and compares them with the reference counts (`verifyEnd`).
//!
//! A transfer of a result runs on the thread that receives it, so what a `@send` of the program makes is already in the
//! right heap. What is wrong is to keep an object of the finished thread, in the value or anywhere else, or to change
//! one (N-303). The table then names that thread (`src`). Before the copy it records the reference count of each
//! object that the original reaches (`src_objs`), and after the copy it walks the original again: a count that changed,
//! an object that was not there, or one that went missing means that the `@send` kept or changed it.
const std = @import("std");
const cy = @import("cyber.zig");

pub const Entry = struct {
    copy: *cy.HeapObject,
    type_id: cy.TypeId,
};

pub const Map = std.AutoHashMapUnmanaged(*cy.HeapObject, Entry);

/// The copies of one transfer to `dst`.
pub const Table = struct {
    dst: *cy.Thread,
    /// From an original to its copy.
    copies: Map = .empty,
    /// From a copy to its original. A copy of a result is in the heap of the running thread, and a `@send` of the
    /// program can drop it again during the transfer (`forget`).
    origs: std.AutoHashMapUnmanaged(*cy.HeapObject, *cy.HeapObject) = .empty,
    /// The objects that this transfer made in the heap of `dst`, when `dst` is not the running thread.
    foreign: std.AutoHashMapUnmanaged(*cy.HeapObject, void) = .empty,
    /// The references to each object in the value that the transfer sends, while it is checked (`mark`).
    refs: std.AutoHashMapUnmanaged(*cy.HeapObject, u32) = .empty,
    verifying: bool = false,
    /// The byte buffers of `dst` in the value that the transfer sends (`markBuffer`).
    bufs: std.AutoHashMapUnmanaged([*]align(8) u8, void) = .empty,
    /// The number of byte buffers of `dst` when the transfer started.
    dst_buffers: usize = 0,
    /// The value holds an object or a buffer of another heap than `dst`.
    mixed: bool = false,
    /// For the transfer of a result: the finished thread that it comes from (`setSource`).
    src: ?*cy.Thread = null,
    /// The objects that the original of a result reaches, with their reference counts before the copy.
    src_objs: std.AutoHashMapUnmanaged(*cy.HeapObject, u32) = .empty,
    /// The second walk of the original, after the copy, runs (`compareSource`).
    src_compare: bool = false,
    /// The original changed: a count, an object or a byte buffer is not as it was.
    src_changed: bool = false,

    fn deinit(self: *Table, alloc: std.mem.Allocator) void {
        self.copies.deinit(alloc);
        self.origs.deinit(alloc);
        self.foreign.deinit(alloc);
        self.refs.deinit(alloc);
        self.bufs.deinit(alloc);
        self.src_objs.deinit(alloc);
    }
};


pub const SendMemo = struct {
    tables: std.ArrayListUnmanaged(Table) = .empty,
    /// The threads that a `spawn` of this thread abandoned, because its `@send` kept or mixed a copy
    /// (`project_send_verify.md`, `Thread.abandonSendTarget`), and their objects that this thread may still hold. The
    /// VM frees the threads at its end. Kept here, because a field of `Thread` would move `Thread.c`, which `vm.h`
    /// mirrors.
    abandoned: std.AutoHashMapUnmanaged(*cy.HeapObject, *cy.Thread) = .empty,
    abandoned_threads: std.ArrayListUnmanaged(*cy.Thread) = .empty,

    pub fn depth(self: *const SendMemo) usize {
        return self.tables.items.len;
    }

    /// Starts a transfer to `dst` on `thread`.
    pub fn enter(self: *SendMemo, thread: *cy.Thread, to: *cy.Thread) !void {
        try self.tables.append(thread.alloc, .{ .dst = to, .dst_buffers = to.heap.buffers.count() });
        thread.updateSending();
    }

    /// Ends the transfer that `enter` started last.
    pub fn exit(self: *SendMemo, thread: *cy.Thread) void {
        var table = self.tables.pop() orelse return;
        table.deinit(thread.alloc);
        thread.updateSending();
    }

    /// The copy that the current transfer made of `obj`, or null.
    pub fn get(self: *SendMemo, obj: *cy.HeapObject, type_id: cy.TypeId) ?*cy.HeapObject {
        if (self.tables.items.len == 0) return null;
        const table = &self.tables.items[self.tables.items.len - 1];
        const entry = table.copies.get(obj) orelse return null;
        if (entry.type_id != type_id) return null;
        return entry.copy;
    }

    pub fn put(self: *SendMemo, alloc: std.mem.Allocator, obj: *cy.HeapObject, copy: *cy.HeapObject, type_id: cy.TypeId) !void {
        if (self.tables.items.len == 0) return;
        const table = &self.tables.items[self.tables.items.len - 1];
        try table.copies.put(alloc, obj, .{ .copy = copy, .type_id = type_id });
        table.origs.put(alloc, copy, obj) catch |err| {
            _ = table.copies.remove(obj);
            return err;
        };
    }

    /// The thread that the current transfer sends to, or null outside of a transfer.
    pub fn dst(self: *const SendMemo) ?*cy.Thread {
        if (self.tables.items.len == 0) return null;
        return self.tables.items[self.tables.items.len - 1].dst;
    }

    /// Records `obj`, which the running thread `t` made in the heap of `thread`, when that is the heap of another thread.
    pub fn addForeign(self: *SendMemo, t: *cy.Thread, thread: *cy.Thread, obj: *cy.HeapObject) !void {
        if (thread == t or self.tables.items.len == 0) return;
        const table = &self.tables.items[self.tables.items.len - 1];
        try table.foreign.put(t.alloc, obj, {});
    }

    /// The thread in whose heap the current transfers made `obj`, or null.
    pub fn foreignOwner(self: *const SendMemo, obj: *cy.HeapObject) ?*cy.Thread {
        var i = self.tables.items.len;
        while (i > 0) {
            i -= 1;
            const table = &self.tables.items[i];
            if (table.foreign.contains(obj)) return table.dst;
        }
        return null;
    }

    /// The thread of another heap that a current transfer sends to and that holds the byte buffer `ptr`, or null. The
    /// running heap `heap` asks for a buffer that it does not hold.
    pub fn bufferOwner(self: *const SendMemo, heap: *const cy.Heap, ptr: [*]align(8) u8) ?*cy.Thread {
        var i = self.tables.items.len;
        while (i > 0) {
            i -= 1;
            const owner = self.tables.items[i].dst;
            if (&owner.heap != heap and owner.heap.buffers.contains(ptr)) return owner;
        }
        return null;
    }

    pub fn top(self: *SendMemo) ?*Table {
        if (self.tables.items.len == 0) return null;
        return &self.tables.items[self.tables.items.len - 1];
    }

    /// Counts a reference to the heap object `obj` in the value that the current transfer sends. Returns whether this
    /// is the first one and `obj` is a copy of the transfer, whose payload holds more references to count.
    pub fn mark(self: *SendMemo, alloc: std.mem.Allocator, obj: *cy.HeapObject) !bool {
        const table = self.top() orelse return false;
        const res = try table.refs.getOrPut(alloc, obj);
        if (res.found_existing) {
            res.value_ptr.* += 1;
            return false;
        }
        res.value_ptr.* = 1;
        if (table.src != null) {
            if (!table.src_compare) {
                try table.src_objs.put(alloc, obj, obj.rc());
                return true;
            }
            const before = table.src_objs.get(obj) orelse {
                table.src_changed = true;
                return false;
            };
            if (before != obj.rc()) table.src_changed = true;
            return true;
        }
        if (!table.foreign.contains(obj)) {
            table.mixed = true;
            return false;
        }
        return true;
    }

    /// Checks that the byte buffer `ptr` of the value that the current transfer sends is in the heap of `dst`.
    pub fn markBuffer(self: *SendMemo, alloc: std.mem.Allocator, ptr: [*]align(8) u8) !void {
        const table = self.top() orelse return;
        if (table.src) |src| {
            if (table.src_compare and !src.heap.buffers.contains(ptr)) table.src_changed = true;
            return;
        }
        if (!table.dst.heap.buffers.contains(ptr)) {
            table.mixed = true;
            return;
        }
        try table.bufs.put(alloc, ptr, {});
    }

    /// Names the finished thread that the current transfer of a result comes from, and starts the first walk of the
    /// original, which records what it reaches (`mark`).
    pub fn setSource(self: *SendMemo, src: *cy.Thread) void {
        const table = self.top() orelse return;
        table.src = src;
        table.verifying = true;
    }

    /// Starts the second walk of the original of a result, after the copy.
    pub fn compareSource(self: *SendMemo, alloc: std.mem.Allocator) void {
        const table = self.top() orelse return;
        // The objects that the second walk sees, counted in `refs` again.
        if (table.refs.count() != table.src_objs.count()) table.src_changed = true;
        table.refs.clearRetainingCapacity();
        _ = alloc;
        table.src_compare = true;
    }

    /// The finished thread whose object `obj` is, while a transfer of a result runs: an object that its original
    /// reaches. A `@send` of the program can retain or release one, which counts and frees in that heap
    /// (`Heap.traceOwner`, `Heap.foreignFree`).
    pub fn sourceOwner(self: *const SendMemo, obj: *cy.HeapObject) ?*cy.Thread {
        var i = self.tables.items.len;
        while (i > 0) {
            i -= 1;
            const table = &self.tables.items[i];
            const src = table.src orelse continue;
            if (table.src_objs.contains(obj)) return src;
        }
        return null;
    }

    /// Like `sourceOwner`, for a free: the object goes back to its heap, and the original changed.
    pub fn takeSource(self: *SendMemo, obj: *cy.HeapObject) ?*cy.Thread {
        var i = self.tables.items.len;
        while (i > 0) {
            i -= 1;
            const table = &self.tables.items[i];
            const src = table.src orelse continue;
            if (table.src_objs.remove(obj)) {
                table.src_changed = true;
                return src;
            }
        }
        return null;
    }

    /// Starts the check of the current transfer of arguments (`mark`, `verifyEnd`).
    pub fn verifyBegin(self: *SendMemo) void {
        const table = self.top() orelse return;
        table.verifying = true;
    }

    pub const Verdict = enum { ok, escaped, mixed, changed };

    /// Ends the check of the current transfer (`project_send_verify.md`). A copy with more references than the value
    /// holds was kept somewhere else.
    pub fn verifyEnd(self: *SendMemo, alloc: std.mem.Allocator) Verdict {
        const table = self.top() orelse return .ok;
        if (!table.verifying) return .ok;
        defer {
            table.refs.clearAndFree(alloc);
            table.bufs.clearAndFree(alloc);
            table.verifying = false;
        }
        if (table.src != null) {
            // The objects that the second walk saw, against those of the first.
            if (table.refs.count() != table.src_objs.count()) table.src_changed = true;
            return if (table.src_changed) .changed else .ok;
        }
        if (table.mixed) return .mixed;
        // A buffer has no reference count: the transfer made more of them than the value holds.
        if (table.dst.heap.buffers.count() != table.dst_buffers + table.bufs.count()) return .escaped;
        var it = table.foreign.keyIterator();
        while (it.next()) |obj| {
            const n = table.refs.get(obj.*) orelse 0;
            if (obj.*.rc() > n) return .escaped;
        }
        return .ok;
    }

    /// Like `foreignOwner`, and forgets `obj`: its heap frees it.
    pub fn takeForeign(self: *SendMemo, obj: *cy.HeapObject) ?*cy.Thread {
        var i = self.tables.items.len;
        while (i > 0) {
            i -= 1;
            const table = &self.tables.items[i];
            if (table.foreign.remove(obj)) return table.dst;
        }
        return null;
    }

    /// Called by the heap of the running thread when it frees `obj` during a transfer: `obj` can be an original that a
    /// `@send` of the program made, or a copy of a result that it dropped.
    pub fn forget(self: *SendMemo, obj: *cy.HeapObject) void {
        for (self.tables.items) |*table| {
            if (table.copies.fetchRemove(obj)) |kv| {
                _ = table.origs.remove(kv.value.copy);
            }
            if (table.origs.fetchRemove(obj)) |kv| {
                _ = table.copies.remove(kv.value);
            }
        }
    }

    /// Drops every table: a panic or a stop of the thread left transfers unfinished, or the thread ends.
    pub fn clear(self: *SendMemo, thread: *cy.Thread) void {
        for (self.tables.items) |*table| {
            table.deinit(thread.alloc);
        }
        self.tables.clearRetainingCapacity();
        thread.updateSending();
    }

    pub fn deinit(self: *SendMemo, thread: *cy.Thread) void {
        self.clear(thread);
        self.tables.deinit(thread.alloc);
        self.tables = .empty;
    }
};
