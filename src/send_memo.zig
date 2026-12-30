//! The memo of the boxes that one transfer of `spawn` has copied (`docs/decisions/project_box_send.md`).
//!
//! A transfer is the arguments of one `spawn` or the result of one spawned thread. Within it, a box `^T` that is seen
//! again gets the copy made the first time, so two references to one object still share one object on the other
//! thread, and a ring of boxes ends. The memo belongs to the thread that runs the transfer, which is the only thread
//! that touches it: the spawning thread for the arguments, the receiving thread for a result. Transfers can nest on
//! one thread (a `@send` of the program that spawns and awaits), so each has its own table on a stack.
//!
//! The memo holds no reference to the originals. Instead the heap of the running thread forgets an object when it
//! frees it (`Heap.send_memo`), so a box that a `@send` of the program made, sent and freed cannot be taken for a later
//! box at the same address. The originals of a result live in the heap of the finished thread, which frees nothing
//! during the transfer.
//!
//! A transfer of arguments makes objects in the heap of the new thread, which has not started yet. A `@send` of the
//! program can drop such a copy again (`_ = dst.send(&self.a)`), and then the running thread releases it. The table
//! keeps those objects (`foreign`), so that the running heap frees them in the heap of `dst`, and in a build with traces
//! counts them there (`Heap.traceOwner`). Byte buffers need no entry: the running heap does not know them
//! (`Heap.free_byte_buffer`).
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

    fn deinit(self: *Table, alloc: std.mem.Allocator) void {
        self.copies.deinit(alloc);
        self.origs.deinit(alloc);
        self.foreign.deinit(alloc);
    }
};

pub const SendMemo = struct {
    tables: std.ArrayListUnmanaged(Table) = .empty,

    pub fn depth(self: *const SendMemo) usize {
        return self.tables.items.len;
    }

    /// Starts a transfer to `dst` on `thread`.
    pub fn enter(self: *SendMemo, thread: *cy.Thread, to: *cy.Thread) !void {
        try self.tables.append(thread.alloc, .{ .dst = to });
        thread.heap.send_memo = self;
        thread.heap.c.sending = 1;
    }

    /// Ends the transfer that `enter` started last.
    pub fn exit(self: *SendMemo, thread: *cy.Thread) void {
        var table = self.tables.pop() orelse return;
        table.deinit(thread.alloc);
        if (self.tables.items.len == 0) {
            thread.heap.send_memo = null;
            thread.heap.c.sending = 0;
        }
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
        thread.heap.send_memo = null;
        thread.heap.c.sending = 0;
    }

    pub fn deinit(self: *SendMemo, thread: *cy.Thread) void {
        self.clear(thread);
        self.tables.deinit(thread.alloc);
        self.tables = .empty;
    }
};
