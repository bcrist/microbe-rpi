pub const Assembler = @import("pioz/Assembler.zig");
pub const Constant = @import("pioz/Constant.zig");
pub const Diagnostic = @import("pioz/Diagnostic.zig");
pub const Instruction = @import("pioz/instruction.zig").Instruction;
pub const Lexer = @import("pioz/Lexer.zig");
pub const Program = @import("pioz/Program.zig");

pub const assemble = Assembler.assemble;

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();

    try console.init(init.io);
    defer console.deinit(init.io);

    var maybe_input_path: ?[]const u8 = null;
    var maybe_output_path: ?[]const u8 = null;
    var max_version: ?pio.PIO_Version = null;
    var allow_exec = false;

    var arg_iter = try init.minimal.args.iterateAllocator(arena);
    defer arg_iter.deinit();
    const exe_name = arg_iter.next() orelse return error.ExpectedProgramName;
    while (arg_iter.next()) |arg| {
        if (std.mem.eql(u8, arg, "--v0")) {
            if (max_version != null and max_version != .v0) {
                log.err("Multiple PIO versions specified!", .{});
                std.process.exit(2);
            }
            max_version = .v0;
        } else if (std.mem.eql(u8, arg, "--v1")) {
            if (max_version != null and max_version != .v1) {
                log.err("Multiple PIO versions specified!", .{});
                std.process.exit(2);
            }
            max_version = .v1;
        } else if (std.mem.eql(u8, arg, "--allow-exec")) {
            allow_exec = true;
        } else if (std.mem.eql(u8, arg, "-i")) {
            if (arg_iter.next()) |path| {
                if (maybe_input_path != null) {
                    log.err("Multiple output paths specified!", .{});
                    std.process.exit(2);
                }
                maybe_input_path = path;
            } else {
                log.err("Expected input path after -i", .{});
                std.process.exit(2);
            }
        } else if (std.mem.eql(u8, arg, "-o")) {
            if (arg_iter.next()) |path| {
                if (maybe_output_path != null) {
                    log.err("Multiple output paths specified!", .{});
                    std.process.exit(2);
                }
                maybe_output_path = path;
            } else {
                log.err("Expected output path after -o", .{});
                std.process.exit(2);
            }
        } else {
            log.err("Unrecognized command line argument: {q}", .{arg});
            std.process.exit(2);
        }
    }

    const input_path = maybe_input_path orelse {
        std.debug.print(
            \\Microbe RP2040/RP2350 PIO Assembler
            \\Usage:
            \\    {s} [--v0] [--v1] [--allow-exec] -i path/to/input.pio [-o path/to/output.zig]
        , .{exe_name});
        std.process.exit(1);
    };

    const output_path = maybe_output_path orelse try arena.print("{s}.zig", .{input_path});

    const file_contents = try std.Io.Dir.cwd().readFileAllocOptions(init.io, input_path, arena, .unlimited, .@"1", 0);

    const results = try Assembler.assemble(init.gpa, arena, file_contents, .{
        .max_version = max_version orelse .v1,
        .allow_exec = allow_exec,
    });

    if (results.diagnostics.len > 0) {
        var buf: [64]u8 = undefined;
        const stderr = std.debug.lockStderr(&buf);
        defer std.debug.unlockStderr();
        try Diagnostic.format_all(init.gpa, results.diagnostics, file_contents, stderr.terminal());
        std.process.exit(3);
    }

    var af = try std.Io.Dir.cwd().createFileAtomic(init.io, output_path, .{
        .make_path = true,
        .replace = true,
    });
    defer af.deinit(init.io);

    var out_file_buf: [16384]u8 = undefined;
    var out_file_writer = af.file.writer(init.io, &out_file_buf);
    const w = &out_file_writer.interface;

    const num_instructions = (results.instruction_bitmap.findLastSet() orelse 0) + 1;
    try w.print(
        \\pub const instructions: [{}]u16 = .{{
        \\
    , .{num_instructions});

    for (0.., results.instructions[0..num_instructions]) |addr, insn_raw| {
        const insn: Instruction = @bitCast(insn_raw);
        for (results.programs) |p| {
            if (p.origin <= addr and addr < p.origin + p.len) {
                try w.print("    0x{X:0>4}, // #{X:0>2}: {f}\n", .{ insn_raw, addr, insn.fmt(p.side_set) });
                break;
            }
        } else {
            try w.print("    0x{X:0>4}, // #{X:0>2}\n", .{ insn_raw, addr });
        }
    }

    try w.writeAll(
        \\};
        \\
        \\pub const constants = struct {
    );

    if (results.global_constants.len > 0) {
        try w.writeByte('\n');
        for (results.global_constants) |constant| {
            try w.print("    pub const {f} = {};\n", .{ std.zig.fmtId(constant.name), constant.value });
        }
    }

    try w.writeAll(
        \\};
        \\
        \\pub const programs = struct {
        \\
    );

    for (0.., results.programs) |pi, p| {
        if (pi > 0) {
            try w.writeByte('\n'); // empty line between programs
        }

        try w.print(
            \\    pub const {f} = struct {{
            \\        pub const required_pio_version: PIO_Version = .{t};
            \\        pub const default_pio_instance = {};
            \\        pub const default_state_machine = {};
            \\
            \\        pub const origin = {};
            \\        pub const len = {};
            \\        pub const is_relocatable = {};
            \\        pub const wrap: pio.Wrap_Config = .{{
            \\            .source = {},
            \\            .target = {},
            \\        }};
            \\
            \\        pub const constants = struct {{
        , .{
            std.zig.fmtId(p.name),
            p.pio_version,
            p.pio_instance,
            p.state_machine,
            p.origin,
            p.len,
            p.is_relocatable,
            p.wrap.source,
            p.wrap.target,
        });

        if (p.constants.len > 0) {
            try w.writeByte('\n');
            for (p.constants) |constant| {
                try w.print("            pub const {f} = {};\n", .{ std.zig.fmtId(constant.name), constant.value });
            }
        }

        try w.print(
            \\}};
            \\
            \\        pub const fifo_mode: pio.FIFO_Mode = .{t};
            \\        pub const status_mode: pio.Status_Mode = .{{ .{t} = {} }};
            \\        pub const jmp_pin: u5 = {},
            \\
            \\        pub const input_config: pio.Input_Config = .{{
            \\            .base_gpio = {},
            \\            .count = {},
            \\            .shift = .{t},
            \\            .conditional_push = .{{
            \\                .threshold = {},
            \\                .auto = {},
            \\            }},
            \\        }};
            \\
            \\        pub const output_config: pio.Output_Config = .{{
            \\            .base_gpio = {},
            \\            .count = {},
            \\            .shift = .{t},
            \\            .conditional_pull = .{{
            \\                .threshold = {},
            \\                .auto = {},
            \\            }},
            \\            .mode = .{t},
            \\        }};
            \\
            \\        pub const set_config: pio.Set_Config = .{{
            \\            .base_gpio = {},
            \\            .count = {},
            \\        }};
            \\
            \\        pub const side_set_config: pio.Side_Set_Config = .{{
            \\            .base_gpio = {},
            \\            .count = {},
            \\            .optional = {},
            \\            .mode = .{t},
            \\        }};
            \\
            \\        pub const clock_div: pio.Clock_Divisor = .{{
            \\            .int = {},
            \\            .frac = {},
            \\        }};
            \\
        , .{
            p.fifo_mode,
            p.status_mode,
            switch (p.status_mode) {
                .txfifo_less_than, .rxfifo_less_than => |n| @as(u32, n),
                .irq_set, .irq_set_next_pio, .irq_set_prev_pio => |n| @as(u32, n),
            },
            p.jmp_pin,

            p.in.base_gpio,
            p.in.count,
            p.in.shift,
            p.in.conditional_push.threshold,
            p.in.conditional_push.auto,

            p.out.base_gpio,
            p.out.count,
            p.out.shift,
            p.out.conditional_pull.threshold,
            p.out.conditional_pull.auto,
            p.out.mode,

            p.set.base_gpio,
            p.set.count,

            p.side_set.base_gpio,
            p.side_set.count,
            p.side_set.optional,
            p.side_set.mode,

            p.clock_div.int,
            p.clock_div.frac,
        });

        try w.writeAll("    };\n");
    }

    try w.writeAll(
        \\};
        \\
        \\const pio = @import("rp_common").pio;
        \\
    );

    try out_file_writer.flush();
    try af.replace(init.io);
}

const log = std.log.scoped(.pioz);

const pio = @import("rp_common").pio;
const console = @import("console");
const std = @import("std");
