const std = @import("std");

pub const Status = enum {
    sat,
    unsat,
    unknown,
    solver_error,
};

pub fn checkSmt2(smt2_script: []const u8) !Status {
    const alloc = std.heap.page_allocator;
    var child = std.process.Child.init(&[_][]const u8{ "z3", "-in", "-smt2", "-T:5" }, alloc);
    child.stdin_behavior = .Pipe;
    child.stdout_behavior = .Pipe;
    child.stderr_behavior = .Ignore;

    try child.spawn();
    if (child.stdin) |stdin_file| {
        try stdin_file.writeAll(smt2_script);
        stdin_file.close();
        child.stdin = null;
    }

    var out_buf: [1024]u8 = undefined;
    var out_len: usize = 0;
    if (child.stdout) |stdout_file| {
        out_len = try stdout_file.readAll(&out_buf);
    }
    const term = try child.wait();
    const out = std.mem.trim(u8, out_buf[0..out_len], " \t\r\n");

    if (std.mem.startsWith(u8, out, "unsat")) return .unsat;
    if (std.mem.startsWith(u8, out, "sat")) return .sat;
    if (std.mem.startsWith(u8, out, "unknown")) return .unknown;
    switch (term) {
        .Exited => |code| if (code != 0) return .solver_error,
        else => return .solver_error,
    }
    return .solver_error;
}

pub fn prove(decls: []const u8, assumption: []const u8, goal: []const u8) !bool {
    const alloc = std.heap.page_allocator;
    const script = try std.fmt.allocPrint(
        alloc,
        "(set-logic ALL)\n{s}\n(assert {s})\n(assert (not {s}))\n(check-sat)\n",
        .{ decls, assumption, goal },
    );
    defer alloc.free(script);
    return (try checkSmt2(script)) == .unsat;
}
