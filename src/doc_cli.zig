//! `cyber doc`. Prints the manual (`docs/docs.md`) and the guide for agents (`docs/agent-guide.md`) that are embedded
//! in the executable, so the text always matches the `cyber` that prints it. `cyber doc --skill` writes the guide as
//! an agent skill (`docs/agent-skill.md` and `docs/decisions/project_agent_skill.md`).

const std = @import("std");
const builtin = @import("builtin");
const build_config = @import("build_config");
const stdx = @import("stdx");
const C = @import("capi.zig");
const cli = @import("cli.zig");

pub const docs_md = @embedFile("docs_md");
pub const agents_md = @embedFile("agents_md");
/// The head of the skill: its frontmatter, the version line and the table of references.
pub const skill_head_md = @embedFile("agent_skill_md");
/// Whole programs for common tasks. This is `references/recipes.md` of the skill.
pub const recipes_md = @embedFile("agent_recipes_md");
/// `docs/api.json` without whitespace: the functions and types of the core and std modules.
pub const api_json = @embedFile("api_json");
/// The module pages of `docs/std`.
const std_docs = @import("std_docs");

pub const usage =
    \\Usage: cyber doc [topic]
    \\       cyber doc --list
    \\       cyber doc --for-agents
    \\       cyber doc --api [module]
    \\       cyber doc --std [module]
    \\       cyber doc --skill [dir]
    \\
    \\Prints the manual of this version of Cyber.
    \\A topic is a section id such as `optionals` or `for-range`, the same id
    \\as the anchor of the section on the docs site. A part of an id also works
    \\when only one section matches it.
    \\
    \\Options:
    \\  --list        List every section id, indented by level.
    \\  --for-agents  Print a short guide for coding agents and the topic index.
    \\  --api [module]
    \\                Print the functions and types of a module with their
    \\                signatures, or list the modules without a module name.
    \\  --std [module]
    \\                Print the page of a standard module: what it is for, what
    \\                goes wrong, and programs that use it. Without a module
    \\                name, list the modules.
    \\  --skill [dir]
    \\                Write the guide for agents as the agent skill `cyber-lang`:
    \\                `<dir>/cyber-lang/` with SKILL.md and references/. The
    \\                directory must exist, and a `cyber-lang` in it is replaced
    \\                only when `cyber doc --skill` wrote it. Without a
    \\                directory, print SKILL.md.
    \\  --source      With `--skill` and no directory: print the SKILL.md of
    \\                skills/cyber-lang in the repository, without a version.
    \\  --help        Print this usage.
    \\
;

pub const Heading = struct {
    level: u8,
    /// The heading text without the `#` marks.
    title: []const u8,
    /// The same id as `docs/gen-docs.cy` gives the section: `basic-types`, `var-declaration`, `wrap-none`.
    id: []const u8,
    /// Byte range of the section in the source: from the heading line to the next heading of the same or a higher level.
    start: usize,
    end: usize,
};

pub const Toc = struct {
    alloc: std.mem.Allocator,
    headings: []Heading,

    pub fn deinit(self: *Toc) void {
        for (self.headings) |h| {
            self.alloc.free(h.id);
        }
        self.alloc.free(self.headings);
    }

    pub fn find(self: *const Toc, id: []const u8) ?*const Heading {
        for (self.headings) |*h| {
            if (std.mem.eql(u8, h.id, id)) return h;
        }
        return null;
    }
};

/// Reads the headings of a Markdown source. Lines inside fenced code blocks are skipped.
pub fn parseToc(alloc: std.mem.Allocator, src: []const u8) !Toc {
    var headings: std.ArrayList(Heading) = .empty;
    errdefer {
        for (headings.items) |h| alloc.free(h.id);
        headings.deinit(alloc);
    }
    var id_counts: std.StringHashMapUnmanaged(u32) = .empty;
    defer id_counts.deinit(alloc);

    var fence: ?u8 = null;
    var pos: usize = 0;
    while (pos < src.len) {
        const line_end = std.mem.indexOfScalarPos(u8, src, pos, '\n') orelse src.len;
        const line = std.mem.trimEnd(u8, src[pos..line_end], "\r");
        const line_start = pos;
        pos = @min(line_end + 1, src.len);

        if (line.len >= 3 and (std.mem.startsWith(u8, line, "```") or std.mem.startsWith(u8, line, "~~~"))) {
            if (fence) |f| {
                if (line[0] == f) fence = null;
            } else {
                fence = line[0];
            }
            continue;
        }
        if (fence != null) continue;

        var level: u8 = 0;
        while (level < line.len and line[level] == '#') level += 1;
        if (level == 0 or level > 6 or level >= line.len or line[level] != ' ') continue;

        const title = std.mem.trim(u8, line[level..], " \t");
        var id = try headingId(alloc, title);
        if (id_counts.getPtr(id)) |count| {
            const numbered = std.fmt.allocPrint(alloc, "{s}-{}", .{ id, count.* }) catch |err| {
                alloc.free(id);
                return err;
            };
            count.* += 1;
            alloc.free(id);
            id = numbered;
        } else {
            // The key is the first occurrence's id, which `headings` owns.
            id_counts.put(alloc, id, 1) catch |err| {
                alloc.free(id);
                return err;
            };
        }
        errdefer alloc.free(id);
        try headings.append(alloc, .{ .level = level, .title = title, .id = id, .start = line_start, .end = src.len });
    }

    // A section ends where the next heading of the same or a higher level starts.
    const items = headings.items;
    for (items, 0..) |*h, i| {
        for (items[i + 1 ..]) |next| {
            if (next.level <= h.level) {
                h.end = next.start;
                break;
            }
        }
    }
    return .{ .alloc = alloc, .headings = try headings.toOwnedSlice(alloc) };
}

/// Returns the id of a heading by the rule of `docs/gen-docs.cy`. Markdown marks such as backticks and the characters
/// `./$[]#` are removed, spaces become `-`, and letters become lower case. `parseToc` adds `-1`, `-2` and so on to a
/// repeated id.
fn headingId(alloc: std.mem.Allocator, title: []const u8) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(alloc);
    for (title) |ch| {
        switch (ch) {
            '`', '*', '.', '/', '$', '[', ']', '#' => {},
            ' ' => try out.append(alloc, '-'),
            else => try out.append(alloc, std.ascii.toLower(ch)),
        }
    }
    return out.toOwnedSlice(alloc);
}

const Lookup = union(enum) {
    found: *const Heading,
    none,
    /// Several ids contain the query and none is equal to it.
    ambiguous: []*const Heading,
};

fn lookup(alloc: std.mem.Allocator, toc: *const Toc, query: []const u8) !Lookup {
    const norm = try headingId(alloc, query);
    defer alloc.free(norm);
    // The id of `.` or of an empty topic is the empty string, which every id contains.
    if (norm.len == 0) return .none;
    if (toc.find(norm)) |h| return .{ .found = h };

    var matches: std.ArrayList(*const Heading) = .empty;
    errdefer matches.deinit(alloc);
    for (toc.headings) |*h| {
        if (std.mem.indexOf(u8, h.id, norm) != null) {
            try matches.append(alloc, h);
        }
    }
    switch (matches.items.len) {
        0 => {
            matches.deinit(alloc);
            return .none;
        },
        1 => {
            const h = matches.items[0];
            matches.deinit(alloc);
            return .{ .found = h };
        },
        else => return .{ .ambiguous = try matches.toOwnedSlice(alloc) },
    }
}

/// Writes the text of a section, without the `[^top](...)` links that only make sense on the site.
fn writeSection(alloc: std.mem.Allocator, out: *std.ArrayList(u8), src: []const u8, h: *const Heading) !void {
    var it = std.mem.splitScalar(u8, src[h.start..h.end], '\n');
    while (it.next()) |line| {
        if (std.mem.startsWith(u8, line, "[^top](")) continue;
        try out.appendSlice(alloc, line);
        try out.append(alloc, '\n');
    }
    // One new line at the end, however many blank lines the section ended with.
    while (out.items.len >= 2 and out.items[out.items.len - 1] == '\n' and out.items[out.items.len - 2] == '\n') {
        out.items.len -= 1;
    }
}

fn writeList(alloc: std.mem.Allocator, out: *std.ArrayList(u8), toc: *const Toc) !void {
    for (toc.headings) |h| {
        if (std.mem.eql(u8, h.id, "table-of-contents")) continue;
        try out.appendNTimes(alloc, ' ', (h.level - 1) * 2);
        try out.appendSlice(alloc, h.id);
        try out.append(alloc, '\n');
    }
}

/// Writes the level 1 sections, each with the ids of its level 2 sections on one line.
fn writeIndex(alloc: std.mem.Allocator, out: *std.ArrayList(u8), toc: *const Toc) !void {
    var first = true;
    for (toc.headings) |h| {
        if (h.level > 2 or std.mem.eql(u8, h.id, "table-of-contents")) continue;
        if (h.level == 1) {
            if (!first) try out.append(alloc, '\n');
            first = false;
            try out.print(alloc, "- {s}:", .{h.id});
        } else {
            try out.print(alloc, " {s}", .{h.id});
        }
    }
    if (!first) try out.append(alloc, '\n');
}

pub fn forAgents(alloc: std.mem.Allocator, out: *std.ArrayList(u8), version: []const u8, toc: *const Toc) !void {
    try out.print(alloc, "<!-- Printed by `cyber doc --for-agents`. Cyber {s} -->\n\n", .{version});
    try out.appendSlice(alloc, agents_md);
    if (!std.mem.endsWith(u8, agents_md, "\n")) try out.append(alloc, '\n');
    try out.appendSlice(alloc,
        \\
        \\## Topics
        \\
        \\Run `cyber doc <id>` to read a section of the manual, `cyber doc --list` for every id.
        \\Each line is a chapter followed by the ids of its sections.
        \\
        \\
    );
    try writeIndex(alloc, out, toc);
}

/// Runs `cyber doc` with the arguments after `doc`. Returns the exit code.
pub fn main(alloc: std.mem.Allocator, args: []const []const u8, version: []const u8) !u8 {
    var toc = try parseToc(alloc, docs_md);
    defer toc.deinit();

    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(alloc);

    const query = switch (parseArgs(args)) {
        .help => return write(usage),
        .for_agents => {
            try forAgents(alloc, &out, version, &toc);
            return write(out.items);
        },
        .list => {
            try writeList(alloc, &out, &toc);
            return write(out.items);
        },
        .index => {
            try out.appendSlice(alloc, usage);
            try out.appendSlice(alloc, "\nTopics:\n");
            try writeIndex(alloc, &out, &toc);
            return write(out.items);
        },
        .skill => |dir| {
            var guide = try parseToc(alloc, agents_md);
            defer guide.deinit();
            if (dir.len == 0) {
                try skillMd(alloc, &out, &guide, version);
                return write(out.items);
            }
            const res = exportSkill(alloc, &toc, &guide, dir, version) catch |err| {
                std.debug.print("error: cannot write the skill in `{s}`: {s}\n", .{ dir, @errorName(err) });
                return 1;
            };
            switch (res) {
                .done => |num_refs| {
                    out.clearRetainingCapacity();
                    try out.print(alloc, "Wrote {s}/{s}: SKILL.md and {} files in references/.\n", .{ dir, skill_dir, num_refs });
                    return write(out.items);
                },
                .no_dir => std.debug.print("error: the directory `{s}` does not exist. Give the skills directory of your agent, such as `.claude/skills`.\n", .{dir}),
                .not_dir => std.debug.print("error: `{s}` is not a directory.\n", .{dir}),
                .in_the_way => |name| std.debug.print("error: `{s}/{s}` was not written by `cyber doc --skill`, so it is left alone. Move it away or give another directory.\n", .{ dir, name }),
            }
            return 1;
        },
        .skill_source => {
            var guide = try parseToc(alloc, agents_md);
            defer guide.deinit();
            try skillMd(alloc, &out, &guide, null);
            return write(out.items);
        },
        .source_alone => {
            std.debug.print("error: `--source` goes with `--skill` and no directory\n\n{s}", .{usage});
            return 2;
        },
        .api => |module| {
            if (!try apiText(alloc, &out, version, module)) {
                std.debug.print("error: no module `{s}`. Run `cyber doc --api` for the list.\n", .{module});
                return 1;
            }
            return write(out.items);
        },
        .std_page => |module| {
            const page = stdPage(module) orelse {
                std.debug.print("error: no page for the module `{s}`. Run `cyber doc --std` for the list.\n", .{module});
                return 1;
            };
            try out.print(alloc, "<!-- docs/std of Cyber {s}. Links are relative to https://github.com/soomtong/cyber/tree/master/docs/std -->\n", .{version});
            try out.appendSlice(alloc, page);
            return write(out.items);
        },
        .topic => |topic| topic,
        .unknown_option => |arg| {
            std.debug.print("error: unknown option `{s}`\n\n{s}", .{ arg, usage });
            return 2;
        },
        .two_topics => |pair| {
            std.debug.print("error: expected one topic, found `{s}` after `{s}`\n\n{s}", .{ pair[1], pair[0], usage });
            return 2;
        },
        .conflict => |pair| {
            std.debug.print("error: `{s}` cannot be used with `{s}`\n\n{s}", .{ pair[1], pair[0], usage });
            return 2;
        },
    };
    switch (try lookup(alloc, &toc, query)) {
        .found => |h| {
            try writeSection(alloc, &out, docs_md, h);
            return write(out.items);
        },
        .none => {
            std.debug.print("error: no section matches `{s}`. Run `cyber doc --list` for every id.\n", .{query});
            return 1;
        },
        .ambiguous => |list| {
            defer alloc.free(list);
            std.debug.print("error: `{s}` matches {} sections. Use one of the ids:\n", .{ query, list.len });
            for (list) |h| {
                std.debug.print("  {s}\n", .{h.id});
            }
            return 1;
        },
    }
}

const Command = union(enum) {
    help,
    for_agents,
    list,
    /// `--api` with the module name, or "" for the list of modules.
    api: []const u8,
    /// `--std` with the module name, or "" for the list of modules.
    std_page: []const u8,
    /// `--skill` with the directory, or "" to print SKILL.md.
    skill: []const u8,
    /// `--skill --source`: the SKILL.md of the repository.
    skill_source,
    /// `--source` without `--skill`, or with a directory.
    source_alone,
    /// No argument: the usage and the topic index.
    index,
    topic: []const u8,
    unknown_option: []const u8,
    two_topics: [2][]const u8,
    /// An option together with a topic or with another option, in the order they were given.
    conflict: [2][]const u8,
};

/// Returns the command that the arguments of `cyber doc` ask for, or the error in them. Every argument is read before
/// one is acted on, so a wrong argument after `--list` is an error too. An unknown option is an error even with
/// `--help`, and `--help` wins over the other errors.
fn parseArgs(args: []const []const u8) Command {
    var help = false;
    var source = false;
    // The topic or the option that says what to print, with the argument that gave it.
    var cmd: ?Command = null;
    var cmd_arg: []const u8 = "";
    var err: ?Command = null;
    for (args) |arg| {
        var next: Command = undefined;
        if (std.mem.eql(u8, arg, "--help") or std.mem.eql(u8, arg, "-h")) {
            help = true;
            continue;
        } else if (std.mem.eql(u8, arg, "--for-agents")) {
            next = .for_agents;
        } else if (std.mem.eql(u8, arg, "--list")) {
            next = .list;
        } else if (std.mem.eql(u8, arg, "--api")) {
            next = .{ .api = "" };
        } else if (std.mem.eql(u8, arg, "--std")) {
            next = .{ .std_page = "" };
        } else if (std.mem.eql(u8, arg, "--skill")) {
            next = .{ .skill = "" };
        } else if (std.mem.eql(u8, arg, "--source")) {
            source = true;
            continue;
        } else if (arg.len > 0 and arg[0] == '-') {
            return .{ .unknown_option = arg };
        } else {
            next = .{ .topic = arg };
        }
        if (cmd) |cur| {
            // `--api json` (or `json --api`): the topic is the module.
            if (cur == .api and cur.api.len == 0 and next == .topic) {
                cmd = .{ .api = next.topic };
                continue;
            }
            if (cur == .topic and next == .api and next.api.len == 0) {
                cmd = .{ .api = cur.topic };
                continue;
            }
            if (cur == .std_page and cur.std_page.len == 0 and next == .topic) {
                cmd = .{ .std_page = next.topic };
                continue;
            }
            if (cur == .topic and next == .std_page and next.std_page.len == 0) {
                cmd = .{ .std_page = cur.topic };
                continue;
            }
            // `--skill dir`: the topic is the directory. The directory comes after the option.
            if (cur == .skill and cur.skill.len == 0 and next == .topic and next.topic.len > 0) {
                cmd = .{ .skill = next.topic };
                continue;
            }
            if (err == null) {
                err = if (cur == .topic and next == .topic)
                    .{ .two_topics = .{ cmd_arg, arg } }
                else
                    .{ .conflict = .{ cmd_arg, arg } };
            }
            continue;
        }
        cmd = next;
        cmd_arg = arg;
    }
    if (help) return .help;
    if (err) |e| return e;
    if (source) {
        const c = cmd orelse return .source_alone;
        if (c == .skill and c.skill.len == 0) return .skill_source;
        return .source_alone;
    }
    return cmd orelse .index;
}

/// The name of the skill, and of its directory inside the directory given to `--skill`.
const skill_dir = "cyber-lang";
/// A file in `skill_dir` that says `cyber doc --skill` wrote it, so a later `--skill` may replace the directory.
const skill_marker = ".cyber-skill";

const SkillRef = struct {
    /// The file in `references/`.
    file: []const u8,
    /// Its `#` heading when it holds more than one section.
    title: []const u8 = "",
    /// The titles of the `##` sections of the guide that it holds, in order.
    sections: []const []const u8,
};

/// The first `##` sections of the guide, in their order. SKILL.md holds them after the intro of the guide. Every other
/// `##` section is in exactly one file of `skill_refs`. Tests check both.
const skill_sections = [_][]const u8{ "Running and checking code", "Principles", "Write this, not that" };
const skill_refs = [_]SkillRef{
    .{ .file = "python.md", .title = "Python and Cyber", .sections = &.{ "Same as Python", "Differences from Python", "Missing features" } },
    .{ .file = "methods.md", .title = "Methods and sorting", .sections = &.{ "Methods that exist", "Sorting" } },
    .{ .file = "modules.md", .sections = &.{"Modules"} },
    .{ .file = "ownership.md", .title = "Errors, Option and ownership", .sections = &.{ "Errors and Option (instead of exceptions)", "Values, references, borrows" } },
    .{ .file = "errors.md", .sections = &.{"Errors whose message does not say the fix"} },
    .{ .file = "examples.md", .sections = &.{"Examples"} },
};

/// The `##` heading of the guide titled `title`.
fn guideHeading(guide: *const Toc, title: []const u8) !*const Heading {
    for (guide.headings) |*h| {
        if (h.level == 2 and std.mem.eql(u8, h.title, title)) return h;
    }
    return error.MissingGuideSection;
}

fn writeGuideSections(alloc: std.mem.Allocator, out: *std.ArrayList(u8), guide: *const Toc, titles: []const []const u8) !void {
    for (titles, 0..) |title, i| {
        if (i > 0) try out.append(alloc, '\n');
        try writeSection(alloc, out, agents_md, try guideHeading(guide, title));
    }
}

/// Writes SKILL.md: `docs/agent-skill.md` with the intro of the guide and `skill_sections` in place of the `{{guide}}`
/// line. `version` is null for skills/cyber-lang/SKILL.md of the repository. That file has the `{{source}}` lines
/// instead of the `{{release}}` lines, so a new version does not change it.
pub fn skillMd(alloc: std.mem.Allocator, out: *std.ArrayList(u8), guide: *const Toc, version: ?[]const u8) !void {
    const release = "{{release}}";
    const source = "{{source}}";
    const version_mark = "{{version}}";
    var lines = std.mem.splitScalar(u8, std.mem.trimEnd(u8, skill_head_md, "\n"), '\n');
    while (lines.next()) |whole| {
        var line = whole;
        if (std.mem.startsWith(u8, line, "<!--")) continue;
        if (std.mem.startsWith(u8, line, release)) {
            if (version == null) continue;
            line = line[release.len..];
        } else if (std.mem.startsWith(u8, line, source)) {
            if (version != null) continue;
            line = line[source.len..];
        }
        if (std.mem.eql(u8, line, "{{guide}}")) {
            // The text between the `#` heading of the guide and its first `##` section.
            const first = guide.headings[0];
            const intro_start = std.mem.indexOfScalarPos(u8, agents_md, first.start, '\n') orelse return error.MissingGuideSection;
            const intro_end = for (guide.headings) |h| {
                if (h.level == 2) break h.start;
            } else return error.MissingGuideSection;
            try out.appendSlice(alloc, std.mem.trim(u8, agents_md[intro_start..intro_end], "\n"));
            try out.appendSlice(alloc, "\n\n");
            try writeGuideSections(alloc, out, guide, &skill_sections);
            continue;
        }
        var rest = line;
        while (std.mem.indexOf(u8, rest, version_mark)) |i| {
            try out.appendSlice(alloc, rest[0..i]);
            try out.appendSlice(alloc, version orelse "source");
            rest = rest[i + version_mark.len ..];
        }
        try out.appendSlice(alloc, rest);
        try out.append(alloc, '\n');
    }
}

/// Writes one file of `references/`. A reference of one section has the `##` heading of the section as its `#`
/// heading.
fn refMd(alloc: std.mem.Allocator, out: *std.ArrayList(u8), guide: *const Toc, ref: SkillRef) !void {
    if (ref.sections.len == 1) {
        const start = out.items.len;
        try writeGuideSections(alloc, out, guide, ref.sections);
        _ = out.orderedRemove(start);
        return;
    }
    try out.print(alloc, "# {s}\n\n", .{ref.title});
    try writeGuideSections(alloc, out, guide, ref.sections);
}

fn topicsMd(alloc: std.mem.Allocator, out: *std.ArrayList(u8), toc: *const Toc) !void {
    try out.appendSlice(alloc,
        \\# Topics of the manual
        \\
        \\Run `cyber doc <id>` to read a section of the manual, `cyber doc --list` for every id.
        \\Each line is a chapter followed by the ids of its sections.
        \\
        \\
    );
    try writeIndex(alloc, out, toc);
}

const ExportResult = union(enum) {
    /// The number of files in `references/`.
    done: usize,
    no_dir,
    not_dir,
    /// A file or directory of this name is in the way, and `cyber doc --skill` did not write it.
    in_the_way: []const u8,
};

const Owner = enum { missing, ours, other };

/// Returns `.ours` when `name` in `parent` is a directory that `cyber doc --skill` wrote, `.missing` when nothing has
/// that name, and `.other` for anything else. A symbolic link is `.other`.
fn skillOwner(io: std.Io, parent: std.Io.Dir, name: []const u8) !Owner {
    var dir = parent.openDir(io, name, .{ .follow_symlinks = false }) catch |err| switch (err) {
        error.FileNotFound => {
            // A dangling symbolic link is not found either, but it is in the way.
            _ = parent.statFile(io, name, .{ .follow_symlinks = false }) catch return .missing;
            return .other;
        },
        error.NotDir, error.SymLinkLoop => return .other,
        else => return err,
    };
    defer dir.close(io);
    dir.access(io, skill_marker, .{}) catch |err| switch (err) {
        error.FileNotFound => return .other,
        else => return err,
    };
    return .ours;
}

/// `cyber doc --skill <dir>`. Writes the tree in `<dir>/.cyber-lang.new`, then puts it in place of
/// `<dir>/cyber-lang`, so no file of an older version is left.
fn exportSkill(alloc: std.mem.Allocator, toc: *const Toc, guide: *const Toc, dir_path: []const u8, version: []const u8) !ExportResult {
    const io = stdx.io();
    var parent = std.Io.Dir.cwd().openDir(io, dir_path, .{}) catch |err| switch (err) {
        error.FileNotFound => return .no_dir,
        error.NotDir => return .not_dir,
        else => return err,
    };
    defer parent.close(io);

    const new_name = ".cyber-lang.new";
    const old_name = ".cyber-lang.old";
    const had_skill = switch (try skillOwner(io, parent, skill_dir)) {
        .missing => false,
        .ours => true,
        .other => return .{ .in_the_way = skill_dir },
    };
    // Left by a run that failed.
    for ([_][]const u8{ new_name, old_name }) |name| {
        switch (try skillOwner(io, parent, name)) {
            .missing => {},
            .ours => try parent.deleteTree(io, name),
            .other => return .{ .in_the_way = name },
        }
    }

    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(alloc);
    try parent.createDir(io, new_name, .default_dir);
    errdefer parent.deleteTree(io, new_name) catch {};
    {
        var dir = try parent.openDir(io, new_name, .{});
        defer dir.close(io);
        // The marker is written first, so that a run that fails after this leaves a directory that the next run may
        // remove.
        try out.print(alloc, "Written by `cyber doc --skill` of Cyber {s}. A later `cyber doc --skill` replaces this directory.\n", .{version});
        try dir.writeFile(io, .{ .sub_path = skill_marker, .data = out.items });
        out.clearRetainingCapacity();
        try skillMd(alloc, &out, guide, version);
        try dir.writeFile(io, .{ .sub_path = "SKILL.md", .data = out.items });

        try dir.createDir(io, "references", .default_dir);
        var refs = try dir.openDir(io, "references", .{});
        defer refs.close(io);
        for (skill_refs) |ref| {
            out.clearRetainingCapacity();
            try refMd(alloc, &out, guide, ref);
            try refs.writeFile(io, .{ .sub_path = ref.file, .data = out.items });
        }
        try refs.writeFile(io, .{ .sub_path = "recipes.md", .data = recipes_md });
        out.clearRetainingCapacity();
        try topicsMd(alloc, &out, toc);
        try refs.writeFile(io, .{ .sub_path = "topics.md", .data = out.items });
    }
    if (had_skill) {
        try std.Io.Dir.rename(parent, skill_dir, parent, old_name, io);
        std.Io.Dir.rename(parent, new_name, parent, skill_dir, io) catch |err| {
            std.Io.Dir.rename(parent, old_name, parent, skill_dir, io) catch {};
            return err;
        };
        // The new tree is in place. An old tree that cannot be removed now is removed by the next run.
        parent.deleteTree(io, old_name) catch {};
    } else {
        try std.Io.Dir.rename(parent, new_name, parent, skill_dir, io);
    }
    return .{ .done = skill_refs.len + 2 };
}

/// The page of `module` in `docs/std`, the list of the modules for "", or null for a module without a page.
fn stdPage(module: []const u8) ?[]const u8 {
    if (module.len == 0) return std_docs.index;
    for (std_docs.pages) |page| {
        if (std.mem.eql(u8, page.name, module)) return page.text;
    }
    return null;
}

/// `cyber doc --api [module]`. Prints the entries of `docs/api.json` for one module: its functions, then its types
/// with their methods (`fn (&T) m(...)`) and type functions (`fn T::f(...)`). Each signature is followed by the
/// first line of its doc. Without a module, lists the modules.
/// Returns false for a module that has no entry.
fn apiText(alloc: std.mem.Allocator, out: *std.ArrayList(u8), version: []const u8, module: []const u8) !bool {
    const parsed = try std.json.parseFromSlice(std.json.Value, alloc, api_json, .{});
    defer parsed.deinit();
    const types = parsed.value.object.get("types").?.array.items;
    const funcs = parsed.value.object.get("funcs").?.array.items;

    var names: std.ArrayList([]const u8) = .empty;
    defer names.deinit(alloc);
    for ([_][]const std.json.Value{ funcs, types }) |list| {
        for (list) |e| {
            const m = str(e, "module");
            for (names.items) |n| {
                if (std.mem.eql(u8, n, m)) break;
            } else try names.append(alloc, m);
        }
    }

    if (module.len == 0) {
        try out.print(alloc, "Modules of Cyber {s}. Run `cyber doc --api <module>` for the functions and types of one.\n\n", .{version});
        for (names.items) |n| {
            try out.print(alloc, "  {s}: {} functions, {} types\n", .{ n, countIn(funcs, n), countIn(types, n) });
        }
        return true;
    }
    for (names.items) |n| {
        if (std.mem.eql(u8, n, module)) break;
    } else return false;

    try out.print(alloc, "-- Module `{s}` of Cyber {s}: {} functions, {} types.\n\n", .{ module, version, countIn(funcs, module), countIn(types, module) });
    for (funcs) |f| {
        if (!std.mem.eql(u8, str(f, "module"), module)) continue;
        try out.appendSlice(alloc, "fn ");
        try writeSig(alloc, out, f);
    }
    for (types) |ty| {
        if (!std.mem.eql(u8, str(ty, "module"), module)) continue;
        try out.print(alloc, "\ntype {s}{s}", .{ str(ty, "syntax"), str(ty, "tparams") });
        if (str(ty, "kind").len > 0) try out.print(alloc, "  ({s})", .{str(ty, "kind")});
        try out.append(alloc, '\n');
        try writeDoc(alloc, out, str(ty, "doc"), "    ");
        for (ty.object.get("funcs").?.array.items) |f| {
            try out.print(alloc, "  fn {s}::", .{str(ty, "name")});
            try writeSig(alloc, out, f);
        }
        for (ty.object.get("methods").?.array.items) |f| {
            try out.print(alloc, "  fn ({s}) ", .{str(f, "recv")});
            try writeSig(alloc, out, f);
        }
    }
    return true;
}

fn str(v: std.json.Value, key: []const u8) []const u8 {
    const field = v.object.get(key) orelse return "";
    return switch (field) {
        .string => |s| s,
        else => "",
    };
}

fn countIn(list: []const std.json.Value, module: []const u8) usize {
    var n: usize = 0;
    for (list) |e| {
        if (std.mem.eql(u8, str(e, "module"), module)) n += 1;
    }
    return n;
}

/// Writes `name[tparams](params) -> ret  #[cond=...]`, then the first line of the doc.
fn writeSig(alloc: std.mem.Allocator, out: *std.ArrayList(u8), f: std.json.Value) !void {
    const sig = str(f, "sig");
    const name = str(f, "name");
    if (std.mem.startsWith(u8, sig, name)) {
        try out.print(alloc, "{s}{s}{s}", .{ name, str(f, "tparams"), sig[name.len..] });
    } else {
        try out.appendSlice(alloc, sig);
    }
    if (str(f, "cond").len > 0) try out.print(alloc, "  #[cond={s}]", .{str(f, "cond")});
    try out.append(alloc, '\n');
    try writeDoc(alloc, out, str(f, "doc"), "        ");
}

fn writeDoc(alloc: std.mem.Allocator, out: *std.ArrayList(u8), doc: []const u8, indent: []const u8) !void {
    if (doc.len == 0) return;
    const line = doc[0 .. std.mem.indexOfScalar(u8, doc, '\n') orelse doc.len];
    try out.print(alloc, "{s}{s}\n", .{ indent, line });
}

fn write(bytes: []const u8) !u8 {
    try std.Io.File.stdout().writeStreamingAll(stdx.io(), bytes);
    return 0;
}

const t = std.testing;

test "doc: ids follow the docs site." {
    var toc = try parseToc(t.allocator, docs_md);
    defer toc.deinit();

    try t.expect(toc.find("basic-types") != null);
    try t.expect(toc.find("var-declaration") != null);
    try t.expect(toc.find("format-source") != null);
    // `#` lines inside code blocks are not headings.
    for (toc.headings) |h| {
        try t.expect(h.title.len > 0);
    }
    // Every id is unique, as the anchors on the site.
    for (toc.headings, 0..) |a, i| {
        for (toc.headings[i + 1 ..]) |b| {
            try t.expect(!std.mem.eql(u8, a.id, b.id));
        }
    }
}

test "doc: a section ends at the next heading of the same level." {
    const src =
        \\# A.
        \\text a
        \\## `b` one.
        \\```
        \\# not a heading
        \\```
        \\### C.
        \\## B one.
        \\# D.
        \\
    ;
    var toc = try parseToc(t.allocator, src);
    defer toc.deinit();

    try t.expectEqual(@as(usize, 5), toc.headings.len);
    try t.expectEqualStrings("b-one", toc.headings[1].id);
    try t.expectEqualStrings("b-one-1", toc.headings[3].id);
    const b = toc.headings[1];
    try t.expectEqualStrings("## `b` one.\n```\n# not a heading\n```\n### C.\n", src[b.start..b.end]);
    try t.expectEqual(src.len, toc.headings[4].end);
}

test "doc: lookup by id, by title and by a unique part." {
    var toc = try parseToc(t.allocator, docs_md);
    defer toc.deinit();

    switch (try lookup(t.allocator, &toc, "Optionals.")) {
        .found => |h| try t.expectEqualStrings("optionals", h.id),
        else => return error.TestUnexpectedResult,
    }
    switch (try lookup(t.allocator, &toc, "for-range")) {
        .found => |h| try t.expectEqualStrings("for-range", h.id),
        else => return error.TestUnexpectedResult,
    }
    switch (try lookup(t.allocator, &toc, "unwrap")) {
        .ambiguous => |list| {
            defer t.allocator.free(list);
            try t.expect(list.len > 1);
        },
        else => return error.TestUnexpectedResult,
    }
    try t.expect(try lookup(t.allocator, &toc, "no-such-topic-xyz") == .none);
    // A topic that has no id character matches nothing, not every section.
    try t.expect(try lookup(t.allocator, &toc, "") == .none);
    try t.expect(try lookup(t.allocator, &toc, ".") == .none);
    try t.expect(try lookup(t.allocator, &toc, "`") == .none);
}

test "doc: every argument is checked." {
    try t.expect(parseArgs(&.{}) == .index);
    try t.expect(parseArgs(&.{"--list"}) == .list);
    try t.expect(parseArgs(&.{"--for-agents"}) == .for_agents);
    try t.expectEqualStrings("optionals", parseArgs(&.{"optionals"}).topic);
    // An empty topic is a topic: it matches no section.
    try t.expectEqualStrings("", parseArgs(&.{""}).topic);

    // A wrong argument after an option is not skipped.
    try t.expectEqualStrings("--bogus", parseArgs(&.{ "--for-agents", "--bogus" }).unknown_option);
    try t.expectEqualStrings("--bogus", parseArgs(&.{ "--bogus", "--for-agents" }).unknown_option);
    try t.expectEqualStrings("--list", parseArgs(&.{ "optionals", "--list" }).conflict[1]);
    try t.expectEqualStrings("optionals", parseArgs(&.{ "--list", "optionals" }).conflict[1]);
    try t.expect(parseArgs(&.{ "--list", "--for-agents" }) == .conflict);
    try t.expect(parseArgs(&.{ "--list", "--list" }) == .conflict);
    try t.expectEqualStrings("b", parseArgs(&.{ "a", "b" }).two_topics[1]);

    try t.expectEqualStrings("", parseArgs(&.{"--api"}).api);
    try t.expectEqualStrings("json", parseArgs(&.{ "--api", "json" }).api);
    try t.expectEqualStrings("json", parseArgs(&.{ "json", "--api" }).api);
    try t.expectEqualStrings("b", parseArgs(&.{ "--api", "a", "b" }).conflict[1]);
    try t.expect(parseArgs(&.{ "--api", "--list" }) == .conflict);

    try t.expectEqualStrings("", parseArgs(&.{"--std"}).std_page);
    try t.expectEqualStrings("os", parseArgs(&.{ "--std", "os" }).std_page);
    try t.expectEqualStrings("os", parseArgs(&.{ "os", "--std" }).std_page);
    try t.expect(parseArgs(&.{ "--std", "--api" }) == .conflict);
    try t.expect(stdPage("no-such-module") == null);
    for (std_docs.pages) |page| {
        try t.expect(std.mem.startsWith(u8, page.text, "# "));
    }

    try t.expect(parseArgs(&.{"--skill"}) == .skill);
    try t.expectEqualStrings("", parseArgs(&.{"--skill"}).skill);
    try t.expectEqualStrings(".claude/skills", parseArgs(&.{ "--skill", ".claude/skills" }).skill);
    try t.expect(parseArgs(&.{ "--skill", "--source" }) == .skill_source);
    try t.expect(parseArgs(&.{ "--source", "--skill" }) == .skill_source);
    try t.expect(parseArgs(&.{"--source"}) == .source_alone);
    try t.expect(parseArgs(&.{ "--skill", "dir", "--source" }) == .source_alone);
    try t.expect(parseArgs(&.{ "--list", "--source" }) == .source_alone);
    // The directory comes after `--skill`.
    try t.expect(parseArgs(&.{ "dir", "--skill" }) == .conflict);
    try t.expect(parseArgs(&.{ "--skill", "a", "b" }) == .conflict);

    try t.expect(parseArgs(&.{ "optionals", "--list", "--help" }) == .help);
    try t.expectEqualStrings("--bogus", parseArgs(&.{ "--help", "--bogus" }).unknown_option);
}

test "doc: the guide for agents lists the topics." {
    var toc = try parseToc(t.allocator, docs_md);
    defer toc.deinit();

    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(t.allocator);
    try forAgents(t.allocator, &out, "0.0.0", &toc);
    try t.expect(std.mem.indexOf(u8, out.items, "Cyber 0.0.0") != null);
    try t.expect(std.mem.indexOf(u8, out.items, "- basic-types: ") != null);
    try t.expect(std.mem.indexOf(u8, out.items, "table-of-contents") == null);
}

fn quietPrint(_: ?*C.Thread, _: C.Bytes) callconv(.c) void {}

test "doc: every example of the guide for agents runs." {
    try t.expect(try runExamples("docs/agent-guide.md", agents_md) >= 10);
}

test "doc: every recipe runs." {
    try t.expect(try runExamples("docs/agent-recipes.md", recipes_md) >= 8);
}

/// Whether an example does something that wasm32-wasi cannot do: it starts programs or threads, or makes a temporary
/// directory.
fn needsHost(code: []const u8) bool {
    for ([_][]const u8{ "os.cmd(", "spawn ", "os.make_temp_dir(" }) |needs| {
        if (std.mem.indexOf(u8, code, needs) != null) return true;
    }
    return false;
}

/// Runs each `~~~cy` block of `md` and returns how many there are. Fails when one does not compile or panics.
/// Without FFI, a block that uses `os` is skipped. On wasm32-wasi, a block that starts programs or threads or makes a
/// temporary directory is skipped.
fn runExamples(name: []const u8, md: []const u8) !usize {
    var fence: ?usize = null;
    var num: usize = 0;
    var failed: usize = 0;
    var pos: usize = 0;
    while (pos < md.len) {
        const line_end = std.mem.indexOfScalarPos(u8, md, pos, '\n') orelse md.len;
        const line = md[pos..line_end];
        const next = @min(line_end + 1, md.len);
        if (fence) |start| {
            if (std.mem.eql(u8, line, "~~~")) {
                fence = null;
                num += 1;
                const code = md[start..pos];
                // `os` calls the system through extern functions, which need FFI (the MSVC library has none).
                const no_os = !build_config.ffi and std.mem.indexOf(u8, code, "use os\n") != null;
                if (no_os or (builtin.os.tag == .wasi and needsHost(code))) {
                    pos = next;
                    continue;
                }
                const vm = C.vm_initx(t.allocator);
                defer C.vm_deinit(vm);
                try cli.init_cli(vm, t.allocator);
                defer cli.deinit_cli(vm);
                C.vm_set_printer(vm, quietPrint);
                C.vm_set_eprinter(vm, quietPrint);
                // The example is an in-memory chunk, not a file, so the resolver must not `realpath` its uri.
                const app: *cli.App = @ptrCast(@alignCast(C.vm_user_data(vm)));
                try app.mod_uris.putNoClobber(t.allocator, "main", "main");

                var res: C.EvalResult = undefined;
                const res_code = C.vm_evalx(vm, "main", code, C.defaultEvalConfig(), &res);
                if (res_code != C.Success) {
                    failed += 1;
                    const report = if (res_code == C.ErrorCompile)
                        C.vm_compile_error_summary(vm)
                    else
                        C.thread_panic_summary(C.vm_main_thread(vm));
                    defer C.vm_freeb(vm, report);
                    std.debug.print("{s} example {} failed:\n{s}\n", .{ name, num, report });
                }
            }
        } else if (std.mem.eql(u8, line, "~~~cy")) {
            fence = next;
        }
        pos = next;
    }
    try t.expectEqual(@as(usize, 0), failed);
    return num;
}

/// Returns the `##` section of the guide for agents with the heading `title`, without its heading line.
fn guideSection(title: []const u8) []const u8 {
    var buf: [128]u8 = undefined;
    const heading = std.fmt.bufPrint(&buf, "\n## {s}\n", .{title}) catch unreachable;
    const start = (std.mem.indexOf(u8, agents_md, heading) orelse return "") + heading.len;
    const end = std.mem.indexOfPos(u8, agents_md, start, "\n## ") orelse agents_md.len;
    return agents_md[start..end];
}

/// Appends the quoted error messages of a line to `quotes`. A message starts at a `'` that starts a word outside
/// backticks and runs to the `'` that ends a word. Backticks inside the quote belong to the message. Of a message with
/// `...` only the part before the `...` is kept, because the rest is not known.
fn appendQuotes(alloc: std.mem.Allocator, line: []const u8, quotes: *std.ArrayList([]const u8)) !void {
    var in_code = false;
    var i: usize = 0;
    while (i < line.len) : (i += 1) {
        const ch = line[i];
        if (ch == '`') {
            in_code = !in_code;
            continue;
        }
        if (in_code or ch != '\'') continue;
        if (i > 0 and line[i - 1] != ' ' and line[i - 1] != '(') continue;
        // The closing quote is followed by the end, a space or punctuation.
        var j = i + 1;
        const end = while (j < line.len) : (j += 1) {
            if (line[j] == '\'' and (j + 1 == line.len or std.mem.indexOfScalar(u8, " .,;:)", line[j + 1]) != null)) break j;
        } else return error.UnclosedQuote;
        var msg = line[i + 1 .. end];
        if (std.mem.indexOf(u8, msg, "...")) |dots| {
            msg = std.mem.trimEnd(u8, msg[0..dots], " ");
        }
        // An empty quote is the start of every message and would match anything.
        if (msg.len == 0) return error.EmptyQuote;
        try quotes.append(alloc, msg);
        i = end;
    }
}

test "doc: every error that the guide quotes has a case." {
    // The quoted errors of "Write this, not that" and "Errors whose message does not say the fix". Only the list items
    // and the line of runtime panics are read, because the text around them quotes parts of messages as examples.
    var quotes: std.ArrayList([]const u8) = .empty;
    defer quotes.deinit(t.allocator);
    for ([_][]const u8{ "Write this, not that", "Errors whose message does not say the fix" }) |title| {
        const section = guideSection(title);
        try t.expect(section.len > 0);
        var lines = std.mem.splitScalar(u8, section, '\n');
        while (lines.next()) |line| {
            if (std.mem.startsWith(u8, line, "- ") or std.mem.startsWith(u8, line, "Runtime panics:")) {
                try appendQuotes(t.allocator, line, &quotes);
            }
        }
    }
    try t.expect(quotes.items.len >= 25);

    // The first line of the expected error of each case in src/test/agent_guide, without `CompileError: `,
    // `ParseError: ` or `panic: `.
    const io = stdx.io();
    const registry = try std.Io.Dir.cwd().readFileAlloc(io, "src/behavior_test.zig", t.allocator, .limited(1 << 24));
    defer t.allocator.free(registry);
    var dir = try std.Io.Dir.cwd().openDir(io, "src/test/agent_guide", .{ .iterate = true });
    defer dir.close(io);
    var messages: std.ArrayList([]u8) = .empty;
    defer {
        for (messages.items) |msg| t.allocator.free(msg);
        messages.deinit(t.allocator);
    }
    var iter = dir.iterate();
    while (try iter.next(io)) |entry| {
        if (!std.mem.endsWith(u8, entry.name, ".cy")) continue;
        var buf: [128]u8 = undefined;
        const reg = try std.fmt.bufPrint(&buf, "run.case(\"agent_guide/{s}\");", .{entry.name});
        if (std.mem.indexOf(u8, registry, reg) == null) {
            std.debug.print("src/test/agent_guide/{s} is not in src/behavior_test.zig, so its error is not checked.\n", .{entry.name});
            return error.UnregisteredCase;
        }
        const src = try dir.readFileAlloc(io, entry.name, t.allocator, .limited(1 << 20));
        defer t.allocator.free(src);
        const at = (std.mem.indexOf(u8, src, "--cytest:") orelse return error.MissingTestDefinition);
        var case_lines = std.mem.splitScalar(u8, src[at..], '\n');
        _ = case_lines.next();
        var first = case_lines.next() orelse return error.MissingTestDefinition;
        first = std.mem.trimStart(u8, first, "-");
        for ([_][]const u8{ "CompileError: ", "ParseError: ", "panic: " }) |kind| {
            if (std.mem.startsWith(u8, first, kind)) first = first[kind.len..];
        }
        try messages.append(t.allocator, try t.allocator.dupe(u8, first));
    }

    var missing: usize = 0;
    for (quotes.items) |quote| {
        for (messages.items) |msg| {
            if (std.mem.startsWith(u8, msg, quote)) break;
        } else {
            std.debug.print("docs/agent-guide.md quotes '{s}', but no case in src/test/agent_guide gives that error.\n", .{quote});
            missing += 1;
        }
    }
    // A case that the guide no longer quotes is left over.
    for (messages.items) |msg| {
        for (quotes.items) |quote| {
            if (std.mem.startsWith(u8, msg, quote)) break;
        } else {
            std.debug.print("A case in src/test/agent_guide gives '{s}', which docs/agent-guide.md does not quote.\n", .{msg});
            missing += 1;
        }
    }
    try t.expectEqual(@as(usize, 0), missing);
}

test "doc: the skill holds every section of the guide once." {
    var guide = try parseToc(t.allocator, agents_md);
    defer guide.deinit();
    try t.expectEqual(@as(u8, 1), guide.headings[0].level);
    var missing: usize = 0;
    for (guide.headings) |h| {
        if (h.level != 2) continue;
        var count: usize = 0;
        for (skill_sections) |title| {
            if (std.mem.eql(u8, title, h.title)) count += 1;
        }
        for (skill_refs) |ref| {
            for (ref.sections) |title| {
                if (std.mem.eql(u8, title, h.title)) count += 1;
            }
        }
        if (count != 1) {
            std.debug.print("The section `## {s}` of docs/agent-guide.md is in {} places of the skill. Put it in `skill_sections` or one of `skill_refs` (src/doc_cli.zig).\n", .{ h.title, count });
            missing += 1;
        }
    }
    try t.expectEqual(@as(usize, 0), missing);

    // SKILL.md holds the first sections, so the intro ends where its sections start.
    var i: usize = 0;
    for (guide.headings) |h| {
        if (h.level != 2) continue;
        if (i == skill_sections.len) break;
        try t.expectEqualStrings(skill_sections[i], h.title);
        i += 1;
    }
    try t.expectEqual(skill_sections.len, i);
}

test "doc: SKILL.md fills its head and keeps to the limits of a skill." {
    var guide = try parseToc(t.allocator, agents_md);
    defer guide.deinit();
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(t.allocator);

    try skillMd(t.allocator, &out, &guide, "9.8.7");
    const md = out.items;
    try t.expect(std.mem.startsWith(u8, md, "---\nname: cyber-lang\ndescription: "));
    const desc_end = std.mem.indexOfPos(u8, md, 4, "\n---\n").?;
    // The description is one line of at most 1024 characters.
    const desc = md[std.mem.indexOf(u8, md, "description: ").? + "description: ".len .. desc_end];
    try t.expect(desc.len <= 1024 and std.mem.indexOfScalar(u8, desc, '\n') == null);
    try t.expect(std.mem.indexOf(u8, md, "matches Cyber 9.8.7.") != null);
    try t.expect(std.mem.indexOf(u8, md, "built from the source") == null);
    try t.expect(std.mem.indexOf(u8, md, "{{") == null and std.mem.indexOf(u8, md, "<!--") == null);
    try t.expect(std.mem.indexOf(u8, md, "\n## Write this, not that\n") != null);
    try t.expect(std.mem.indexOf(u8, md, "\n## Where to read next\n") != null);
    // A section of a reference is not in SKILL.md.
    try t.expect(std.mem.indexOf(u8, md, "\n## Methods that exist\n") == null);
    try t.expect(std.mem.count(u8, md, "\n") <= 500);
    // Every reference in the table is written.
    for (skill_refs) |ref| {
        var buf: [64]u8 = undefined;
        try t.expect(std.mem.indexOf(u8, md, try std.fmt.bufPrint(&buf, "`references/{s}`", .{ref.file})) != null);
    }
    try t.expect(std.mem.indexOf(u8, md, "`references/topics.md`") != null);
    try t.expect(std.mem.indexOf(u8, md, "`references/recipes.md`") != null);
    // Every file in the table is written.
    var it = std.mem.splitSequence(u8, md, "`references/");
    _ = it.next();
    while (it.next()) |rest| {
        const file = rest[0 .. std.mem.indexOfScalar(u8, rest, '`') orelse return error.TestUnexpectedResult];
        if (std.mem.eql(u8, file, "topics.md") or std.mem.eql(u8, file, "recipes.md")) continue;
        for (skill_refs) |ref| {
            if (std.mem.eql(u8, ref.file, file)) break;
        } else if (file.len > 0) {
            std.debug.print("docs/agent-skill.md points to `references/{s}`, which `cyber doc --skill` does not write.\n", .{file});
            return error.TestUnexpectedResult;
        }
    }

    out.clearRetainingCapacity();
    try skillMd(t.allocator, &out, &guide, null);
    try t.expect(std.mem.indexOf(u8, out.items, "built from the source") != null);
    try t.expect(std.mem.indexOf(u8, out.items, "matches Cyber") == null);
    try t.expect(std.mem.indexOf(u8, out.items, "{{") == null);
}

test "doc: skills/cyber-lang/SKILL.md is the SKILL.md of the source." {
    var guide = try parseToc(t.allocator, agents_md);
    defer guide.deinit();
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(t.allocator);
    try skillMd(t.allocator, &out, &guide, null);

    const io = stdx.io();
    const committed = try std.Io.Dir.cwd().readFileAlloc(io, "skills/cyber-lang/SKILL.md", t.allocator, .limited(1 << 20));
    defer t.allocator.free(committed);
    if (!std.mem.eql(u8, committed, out.items)) {
        std.debug.print("skills/cyber-lang/SKILL.md differs from docs/agent-skill.md and docs/agent-guide.md. Build, then run\n" ++
            "  zig-out/bin/cyber doc --skill --source > skills/cyber-lang/SKILL.md\n", .{});
        return error.TestUnexpectedResult;
    }
}

test "doc: --skill writes the tree and replaces only its own." {
    // Under wasmtime, removing the old tree is refused (`PermissionDenied`), and so is the cleanup of the test.
    if (builtin.os.tag == .wasi) return error.SkipZigTest;
    var toc = try parseToc(t.allocator, docs_md);
    defer toc.deinit();
    var guide = try parseToc(t.allocator, agents_md);
    defer guide.deinit();
    var tmp = t.tmpDir(.{});
    defer tmp.cleanup();
    const io = stdx.io();
    const path = try std.fmt.allocPrint(t.allocator, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    defer t.allocator.free(path);

    try t.expectEqual(@as(usize, skill_refs.len + 2), (try exportSkill(t.allocator, &toc, &guide, path, "1.0.0")).done);
    const skill = try tmp.dir.readFileAlloc(io, "cyber-lang/SKILL.md", t.allocator, .limited(1 << 20));
    defer t.allocator.free(skill);
    try t.expect(std.mem.indexOf(u8, skill, "matches Cyber 1.0.0.") != null);
    const methods = try tmp.dir.readFileAlloc(io, "cyber-lang/references/methods.md", t.allocator, .limited(1 << 20));
    defer t.allocator.free(methods);
    try t.expect(std.mem.startsWith(u8, methods, "# Methods and sorting\n\n## Methods that exist\n"));
    try tmp.dir.access(io, "cyber-lang/references/topics.md", .{});
    try tmp.dir.access(io, "cyber-lang/references/recipes.md", .{});

    // A second run replaces the tree: a file that it does not write is gone.
    try tmp.dir.writeFile(io, .{ .sub_path = "cyber-lang/references/stale.md", .data = "old" });
    try t.expect((try exportSkill(t.allocator, &toc, &guide, path, "1.0.1")) == .done);
    try t.expectError(error.FileNotFound, tmp.dir.access(io, "cyber-lang/references/stale.md", .{}));
    try t.expectError(error.FileNotFound, tmp.dir.access(io, ".cyber-lang.old", .{}));
    try t.expectError(error.FileNotFound, tmp.dir.access(io, ".cyber-lang.new", .{}));

    // A `cyber-lang` that `--skill` did not write is left alone.
    try tmp.dir.createDirPath(io, "other/cyber-lang");
    try tmp.dir.writeFile(io, .{ .sub_path = "other/cyber-lang/SKILL.md", .data = "mine" });
    const other = try std.fmt.allocPrint(t.allocator, "{s}/other", .{path});
    defer t.allocator.free(other);
    try t.expectEqualStrings("cyber-lang", (try exportSkill(t.allocator, &toc, &guide, other, "1.0.0")).in_the_way);
    const mine = try tmp.dir.readFileAlloc(io, "other/cyber-lang/SKILL.md", t.allocator, .limited(64));
    defer t.allocator.free(mine);
    try t.expectEqualStrings("mine", mine);

    // The directory is not made.
    const absent = try std.fmt.allocPrint(t.allocator, "{s}/absent", .{path});
    defer t.allocator.free(absent);
    try t.expect((try exportSkill(t.allocator, &toc, &guide, absent, "1.0.0")) == .no_dir);
}

/// Compiles `src` as the main source without running it. Returns null when it compiles, or the summary of the first
/// compile error.
fn compileError(src: []const u8) !?[]u8 {
    // A Debug build prints the error return trace of each compile error.
    const prev_silent = C.silent();
    C.setSilent(true);
    defer C.setSilent(prev_silent);
    const vm = C.vm_initx(t.allocator);
    defer C.vm_deinit(vm);
    try cli.init_cli(vm, t.allocator);
    defer cli.deinit_cli(vm);
    // An in-memory chunk, not a file: the resolver must not `realpath` its uri.
    const app: *cli.App = @ptrCast(@alignCast(C.vm_user_data(vm)));
    try app.mod_uris.putNoClobber(t.allocator, "main", "main");
    if (C.vm_compile(vm, "main", src, C.defaultCompileConfig()) == C.Success) return null;
    const report = C.vm_compile_error_summary(vm);
    defer C.vm_freeb(vm, report);
    return try t.allocator.dupe(u8, report);
}

const CodeSpan = struct {
    text: []const u8,
    /// The text between the end of the span and the next span or the end of the line.
    after: []const u8,
};

/// The backtick spans of a line, each with the text that follows it.
fn codeSpans(alloc: std.mem.Allocator, line: []const u8) ![]CodeSpan {
    var spans: std.ArrayList(CodeSpan) = .empty;
    errdefer spans.deinit(alloc);
    var i: usize = 0;
    while (std.mem.indexOfScalarPos(u8, line, i, '`')) |open| {
        const close = std.mem.indexOfScalarPos(u8, line, open + 1, '`') orelse break;
        try spans.append(alloc, .{ .text = line[open + 1 .. close], .after = "" });
        i = close + 1;
    }
    for (spans.items, 0..) |*sp, idx| {
        const end = @intFromPtr(sp.text.ptr) - @intFromPtr(line.ptr) + sp.text.len + 1;
        const next_start = if (idx + 1 < spans.items.len) @intFromPtr(spans.items[idx + 1].text.ptr) - @intFromPtr(line.ptr) - 1 else line.len;
        sp.after = line[end..next_start];
    }
    return spans.toOwnedSlice(alloc);
}

fn isReplacedBy(after: []const u8) bool {
    return std.mem.startsWith(u8, after, " is ") or std.mem.startsWith(u8, after, " are ");
}

/// Appends the spans of a line that show Cyber code to `out`, without the spans that show what not to write.
/// A run of spans joined by `, ` or ` and ` and followed by ` is ` or ` are ` shows what not to write, as in
/// "`s.strip()` is `s.trim()`" and "`xs = xs.remove(0)` is a compile error". A span right after ` is ` or ` are ` is
/// the Cyber code. The spans that the line calls a compile error go to `errors`.
fn cyberSpans(alloc: std.mem.Allocator, line: []const u8, out: *std.ArrayList([]const u8), errors: ?*std.ArrayList([]const u8)) !void {
    const spans = try codeSpans(alloc, line);
    defer alloc.free(spans);
    var run_start: usize = 0;
    var after_is = false;
    for (spans, 0..) |sp, i| {
        if (after_is) {
            // In "`a` is `b`, `c` is `d`", `b` does not start a run with `c`.
            try out.append(alloc, sp.text);
            run_start = i + 1;
            after_is = isReplacedBy(sp.after);
            continue;
        }
        const joins = std.mem.eql(u8, sp.after, ", ") or std.mem.eql(u8, sp.after, " and ") or std.mem.eql(u8, sp.after, ", and ");
        if (joins and i + 1 < spans.len) continue;
        after_is = isReplacedBy(sp.after);
        if (!after_is) {
            for (spans[run_start .. i + 1]) |kept| try out.append(alloc, kept.text);
        } else if (std.mem.startsWith(u8, sp.after, " is a compile error")) {
            if (errors) |list| {
                for (spans[run_start .. i + 1]) |e| try list.append(alloc, e.text);
            }
            // What follows a compile error is not its replacement.
            after_is = false;
        }
        run_start = i + 1;
    }
}

test "doc: the spans of a line that show Cyber code." {
    var out: std.ArrayList([]const u8) = .empty;
    defer out.deinit(t.allocator);
    var errors: std.ArrayList([]const u8) = .empty;
    defer errors.deinit(t.allocator);
    try cyberSpans(t.allocator, "- `s.startswith(p)` and `s.endswith(p)` are `s.starts_with(p)` and `s.ends_with(p)`", &out, &errors);
    try cyberSpans(t.allocator, "- `len(m)` is `m.size()`. `m.items()` is `for m |e|:`", &out, &errors);
    try cyberSpans(t.allocator, "- `xs.pop()` gives `?T`: each changes `xs` in place. `xs = xs.remove(0)` is a compile error", &out, &errors);
    try cyberSpans(t.allocator, "- `a(p)` is `b(p)`, `c(p)` is `d(p)` and `e(p)` is `f(p)`", &out, &errors);
    const want = [_][]const u8{ "s.starts_with(p)", "s.ends_with(p)", "m.size()", "for m |e|:", "xs.pop()", "?T", "xs", "b(p)", "d(p)", "f(p)" };
    try t.expectEqual(want.len, out.items.len);
    for (want, out.items) |w, got| try t.expectEqualStrings(w, got);
    try t.expectEqual(@as(usize, 1), errors.items.len);
    try t.expectEqualStrings("xs = xs.remove(0)", errors.items[0]);
}

/// The variables that the methods of the guide are called on. A call compiles with the list of ints or with the list
/// of strings.
const method_preludes = [_][]const u8{
    \\use path
    \\s := 'a b-c'
    \\t := 'x'
    \\sub := 'b'
    \\p := 'a'
    \\sep := ','
    \\old := 'b'
    \\new := 'c'
    \\a := 'x'
    \\b := 'y'
    \\n := 3
    \\i := 0
    \\k := 'a'
    \\v := 1
    \\m := Map[str, int]{a: 1}
    \\args := []str{'a'}
    \\x := 2
    \\xs := []int{1, 2, 3}
    \\ys := []int{}
    \\
    ,
    \\use path
    \\s := 'a b-c'
    \\t := 'x'
    \\sub := 'b'
    \\p := 'a'
    \\sep := ','
    \\old := 'b'
    \\new := 'c'
    \\a := 'x'
    \\b := 'y'
    \\n := 3
    \\i := 0
    \\k := 'a'
    \\v := 1
    \\m := Map[str, int]{a: 1}
    \\args := []str{'a'}
    \\x := 'a'
    \\xs := []str{'a', 'b'}
    \\ys := []str{}
    \\
};

test "doc: every method that the guide lists compiles." {
    const section = guideSection("Methods that exist");
    try t.expect(section.len > 0);
    var calls: std.ArrayList([]const u8) = .empty;
    defer calls.deinit(t.allocator);
    var errors: std.ArrayList([]const u8) = .empty;
    defer errors.deinit(t.allocator);
    var lines = std.mem.splitScalar(u8, section, '\n');
    while (lines.next()) |line| {
        if (std.mem.startsWith(u8, line, "- ")) try cyberSpans(t.allocator, line, &calls, &errors);
    }

    var checked: usize = 0;
    var failed: usize = 0;
    for (calls.items) |call| {
        // A call on one of the variables of the preludes, or an index of the Map.
        const dot = std.mem.indexOfAny(u8, call, ".[") orelse continue;
        const recv = call[0..dot];
        for ([_][]const u8{ "s", "t", "xs", "ys", "m", "args", "path" }) |name| {
            if (std.mem.eql(u8, recv, name)) break;
        } else continue;
        // `xs.sort(|a, b| ...)`: the `...` is left to the reader.
        if (std.mem.indexOf(u8, call, "...") != null) continue;
        checked += 1;
        var last: ?[]u8 = null;
        defer if (last) |e| t.allocator.free(e);
        const ok = outer: for (method_preludes) |prelude| {
            // A call that returns a value is kept in a variable, because a new list cannot be dropped with `_ =`. A
            // call that returns nothing is a statement.
            for ([_][2][]const u8{ .{ "probe := ", "\n_ = probe" }, .{ "", "" } }) |form| {
                const src = try std.fmt.allocPrint(t.allocator, "{s}{s}{s}{s}\n", .{ prelude, form[0], call, form[1] });
                defer t.allocator.free(src);
                if (try compileError(src)) |err| {
                    if (last) |e| t.allocator.free(e);
                    last = err;
                } else break :outer true;
            }
        } else false;
        if (!ok) {
            failed += 1;
            std.debug.print("docs/agent-guide.md lists `{s}`, which does not compile:\n{s}\n", .{ call, last.? });
        }
    }
    try t.expect(checked >= 40);

    // What the guide calls a compile error does not compile.
    try t.expect(errors.items.len >= 1);
    for (errors.items) |code| {
        for (method_preludes) |prelude| {
            const src = try std.fmt.allocPrint(t.allocator, "{s}{s}\n", .{ prelude, code });
            defer t.allocator.free(src);
            if (try compileError(src)) |err| {
                t.allocator.free(err);
            } else {
                failed += 1;
                std.debug.print("docs/agent-guide.md says that `{s}` is a compile error, but it compiles.\n", .{code});
                break;
            }
        }
    }
    try t.expectEqual(@as(usize, 0), failed);
}

test "doc: the guide names every module, and each name it gives is a module." {
    const section = guideSection("Modules");
    try t.expect(section.len > 0);

    // Every module that `use name` imports has a list item that starts with its name. `core` is always loaded.
    const parsed = try std.json.parseFromSlice(std.json.Value, t.allocator, api_json, .{});
    defer parsed.deinit();
    var modules: std.ArrayList([]const u8) = .empty;
    defer modules.deinit(t.allocator);
    for ([_][]const u8{ "funcs", "types" }) |key| {
        for (parsed.value.object.get(key).?.array.items) |e| {
            const module = str(e, "module");
            for (modules.items) |m| {
                if (std.mem.eql(u8, m, module)) break;
            } else try modules.append(t.allocator, module);
        }
    }
    try t.expect(modules.items.len >= 20);
    var missing: usize = 0;

    // The names at the head of a list item, before its first `:`, are modules: `- `json`, `toon`: ...`.
    var heads: std.ArrayList([]const u8) = .empty;
    defer heads.deinit(t.allocator);
    var lines = std.mem.splitScalar(u8, section, '\n');
    while (lines.next()) |line| {
        if (!std.mem.startsWith(u8, line, "- `")) continue;
        const spans = try codeSpans(t.allocator, line);
        defer t.allocator.free(spans);
        for (spans) |sp| {
            if (sp.text.len == 0 or !std.ascii.isLower(sp.text[0])) break;
            for (sp.text) |ch| {
                if (!std.ascii.isLower(ch) and ch != '_') break;
            } else {
                try heads.append(t.allocator, sp.text);
                // The CLI does not load `libc` on Windows.
                if (builtin.os.tag == .windows and std.mem.eql(u8, sp.text, "libc")) continue;
                const src = try std.fmt.allocPrint(t.allocator, "use {s}\n", .{sp.text});
                defer t.allocator.free(src);
                if (try compileError(src)) |err| {
                    defer t.allocator.free(err);
                    std.debug.print("\"Modules\" of docs/agent-guide.md names `{s}`, which is not a module:\n{s}\n", .{ sp.text, err });
                    missing += 1;
                }
            }
            if (std.mem.indexOfScalar(u8, sp.after, ':') != null) break;
        }
    }
    try t.expect(heads.items.len >= 20);
    for (modules.items) |module| {
        if (std.mem.eql(u8, module, "core")) continue;
        for (heads.items) |h| {
            if (std.mem.eql(u8, h, module)) break;
        } else {
            std.debug.print("The module `{s}` of docs/api.json has no item `- `{s}`: ...` in \"Modules\" of docs/agent-guide.md.\n", .{ module, module });
            missing += 1;
        }
    }
    try t.expectEqual(@as(usize, 0), missing);
}

test "doc: --api prints a module of the embedded api.json." {
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(t.allocator);
    try t.expect(try apiText(t.allocator, &out, "test", "json"));
    try t.expect(std.mem.startsWith(u8, out.items, "-- Module `json` of Cyber test: "));
    try t.expect(std.mem.indexOf(u8, out.items, "\nfn parse(src str) -> ParseError!Value\n") != null);
    try t.expect(std.mem.indexOf(u8, out.items, "\ntype Value  (choice)\n") != null);
    try t.expect(std.mem.indexOf(u8, out.items, "\n  fn (&Value) get(key str) -> ?Value\n") != null);

    out.clearRetainingCapacity();
    try t.expect(try apiText(t.allocator, &out, "test", ""));
    for ([_][]const u8{ "json", "toon", "regex", "peg", "time", "math", "path", "random", "retry", "encoding", "hash", "url", "term", "glob", "csv", "binary", "cbor", "numeric", "coap", "redis", "postgres", "mysql", "sqlite", "pool", "tls", "compress", "archive", "toml", "xml", "semver", "mime", "diff", "cron", "crypto", "dns", "websocket", "log" }) |m| {
        var buf: [32]u8 = undefined;
        try t.expect(std.mem.indexOf(u8, out.items, try std.fmt.bufPrint(&buf, "\n  {s}: ", .{m})) != null);
    }
    try t.expect(!try apiText(t.allocator, &out, "test", "nope"));
}
