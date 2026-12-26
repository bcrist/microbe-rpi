//! Like the pioasm tool from the RP-pico C SDK, but for zig.
//! Implemented from scratch based on the RP2040/RP2350 datasheets.
//! Not based on https://github.com/raspberrypi/pico-sdk/tree/master/tools/pioasm
//! Not based on https://github.com/ZigEmbeddedGroup/microzig/blob/main/port/raspberrypi/rp2xxx/src/hal/pio/assembler.zig
//! though it does borrow some test programs from the above projects.
//!
//! `GET <index>` and `PUT <index>` pseudo-instructions are added as synonyms for
//! `MOV OSR, RXFIFO[<index>]` and `MOV RXFIFO[<index>], ISR`, respectively.
//!
//! Language-specific features (e.g. `% c-sdk { ... }%`, `.lang_opt`) are ignored.
//!
//! Constant expression support is stricter:
//!     - Unary negation is not supported.  Use (0 - x) instead of (-x).
//!     - Bit reversal is not supported.  Since bit-width of numbers is not tracked, this is an ambiguous operation.
//!       I think pioasm only included the `::` operator to mirror the `mov dest_reg ::src_reg` syntax
//!     - Chaining of binary operations is not permitted.  You must use parentheses to clarify order of operations.
//!       This even includes chains of operations where the associative property holds, e.g. (a+b+c) or (a*b*c)
//! In my experience, constant expressions in PIO programs are quite rare, so the benefits of simplifying the parser
//! outweigh the disadvantage of occasionally requiring overly verbose syntax.

gpa: std.mem.Allocator,
options: Options,
lexer: Lexer,
diagnostics: std.ArrayList(Diagnostic),
symbols: std.ArrayHashMapUnmanaged(Program_Symbol, i32, Program_Symbol.Hash_Context, false),
public_symbols: std.ArrayList(usize),
programs: std.MultiArrayList(Program_Data),
instructions: std.ArrayList(Instruction),
instruction_source: std.ArrayList([]const u8),
found_unresolvable_symbol: bool,

pub const Options = struct {
    max_version: pio.PIO_Version = .v1,
    allow_exec: bool = false,
};

pub const Error = error{
    OutOfMemory,
};

const Results = struct {
    instructions: [32]u16,
    instruction_bitmap: std.bit_set.Integer(32),
    global_constants: []const Constant,
    programs: []const Program,
    diagnostics: []const Diagnostic,
};

pub fn assemble(temp_gpa: std.mem.Allocator, final_arena: std.mem.Allocator, source: [:0]const u8, options: Options) Error!Results {
    var a: Assembler = .init(temp_gpa, source, options);
    defer a.deinit();

    while (try a.pass()) {}

    return a.link(final_arena);
}

pub fn init(gpa: std.mem.Allocator, source: [:0]const u8, options: Options) Assembler {
    return .{
        .gpa = gpa,
        .options = options,
        .lexer = .init(source),
        .diagnostics = .empty,
        .symbols = .empty,
        .public_symbols = .empty,
        .programs = .empty,
        .instructions = .empty,
        .instruction_source = .empty,
        .found_unresolvable_symbol = false,
    };
}

pub fn deinit(self: *Assembler) void {
    self.diagnostics.deinit(self.gpa);
    self.symbols.deinit(self.gpa);
    self.public_symbols.deinit(self.gpa);
    self.programs.deinit(self.gpa);
    self.instructions.deinit(self.gpa);
    self.instruction_source.deinit(self.gpa);
}

pub fn link(self: *Assembler, arena: std.mem.Allocator) Error!Results {
    const symbols = self.symbols.keys();
    const symbol_values = self.symbols.values();
    const programs: []Program = self.programs.items(.program);
    const program_flags: []std.EnumSet(Program_Data.Flags) = self.programs.items(.flags);
    const program_instruction_offsets: []const u32 = self.programs.items(.instruction_offset);

    self.lexer.error_reported = false;

    for (0.., programs, program_flags) |pi, *p, flags| {
        std.debug.assert(p.constants.len == 0);

        if (!flags.contains(.pio_version_set) and !flags.contains(.pio_version_set_implicitly)) {
            // no features were used which require PIO v1, and it wasn't explicitly set, so drop down to v0:
            p.pio_version = .v0;
        }

        const origin = p.origin;
        const end = p.origin + p.len;

        if (p.wrap.target < origin) {
            p.wrap.target = origin;
        }

        if (p.wrap.source >= end) {
            p.wrap.source = @intCast(@max(1, end) - 1);
        } else if (p.len > 0 and p.wrap.source < end - 1) {
            const insn_idx = program_instruction_offsets[pi] + p.len - 1;
            const last_insn = self.instructions.items[insn_idx];

            if (last_insn.opcode == .jmp) {
                if (last_insn.details.jmp.condition != .always) {
                    const instruction_source = self.instruction_source.items[insn_idx];
                    const instruction_begin: u32 = @intCast(instruction_source.ptr - self.lexer.source.ptr);
                    const instruction_end: u32 = @intCast(instruction_begin + instruction_source.len);
                    try self.diag_simple_range(.last_instruction_not_unconditional, instruction_begin, instruction_end);
                    self.lexer.error_reported = false;
                }
            } else {
                const instruction_source = self.instruction_source.items[insn_idx];
                const instruction_begin: u32 = @intCast(instruction_source.ptr - self.lexer.source.ptr);
                const instruction_end: u32 = @intCast(instruction_begin + instruction_source.len);
                try self.diag_simple_range(.last_instruction_not_jmp_or_wrap, instruction_begin, instruction_end);
                self.lexer.error_reported = false;
            }
        }
    }

    for (self.public_symbols.items) |si| {
        const pi = symbols[si].program;
        programs[pi].constants.len += 1;
    }

    for (programs) |*p| {
        p.constants = try arena.alloc(Constant, p.constants.len);
        p.constants.len = 0; // will be incremented back up to the proper length as we populate the slice
    }

    for (self.public_symbols.items) |si| {
        const sym = symbols[si];
        const p = &programs[sym.program];
        p.constants.len += 1;
        const constants: []Constant = @constCast(p.constants);
        constants[constants.len - 1] = .{
            .name = try arena.dupe(u8, sym.name),
            .value = symbol_values[si],
        };
    }

    var instructions: [32]u16 = @splat(0);
    var instruction_bitmap: std.bit_set.Integer(32) = .empty;
    var instruction_overlap_bitmap: std.bit_set.Integer(32) = .empty;

    for (0.., programs) |pi, p| {
        if (p.is_relocatable or p.len == 0) continue;

        const end_of_program = @as(usize, p.origin) + p.len;
        if (end_of_program < 32) {
            for (0..p.len, program_instruction_offsets[pi].., p.origin..) |_, src, dest| {
                if (instruction_bitmap.isSet(dest)) {
                    instruction_overlap_bitmap.set(dest);
                } else {
                    instruction_bitmap.set(dest);
                    instructions[dest] = @bitCast(self.instructions.items[src]);
                }
            }
        } else {
            try self.diag_program(pi, .insufficient_space_for_program, p.origin + p.len, 32);
        }
    }

    next_program: for (0.., programs) |pi, p| {
        if (!p.is_relocatable or p.len == 0) continue;

        var largest_block: u15 = 0;
        var start_of_block: usize = 0;
        var iter = instruction_bitmap.iterator(.{});
        const origin: u5 = while (true) {
            const used_addr = iter.next() orelse 32;
            const block_size = used_addr - start_of_block;
            if (block_size >= p.len) {
                break @intCast(start_of_block);
            } else if (block_size > largest_block) {
                largest_block = @intCast(block_size);
            }
            start_of_block = used_addr + 1;
            if (used_addr == 32) {
                try self.diag_program(pi, .insufficient_space_for_program, p.len, largest_block);
                continue :next_program;
            }
        };

        programs[pi].origin = origin;
        programs[pi].wrap.source += origin;
        programs[pi].wrap.target += origin;

        for (0..p.len, program_instruction_offsets[pi].., origin..) |_, src, dest| {
            std.debug.assert(!instruction_bitmap.isSet(dest));
            instruction_bitmap.set(dest);
            const relocated_insn = self.instructions.items[src].relocate(origin, p.len) catch |err| switch (err) {
                error.InvalidJumpTarget => i: {
                    const instruction_source = self.instruction_source.items[src];
                    const instruction_begin: u32 = @intCast(instruction_source.ptr - self.lexer.source.ptr);
                    const instruction_end: u32 = @intCast(instruction_begin + instruction_source.len);
                    try self.diag_simple_range(.jump_outside_relocatable_program, instruction_begin, instruction_end);
                    self.lexer.error_reported = false;
                    break :i self.instructions.items[src];
                },
            };
            instructions[dest] = @bitCast(relocated_insn);
        }
    }

    var overlap_iter = instruction_overlap_bitmap.iterator(.{});
    while (overlap_iter.next()) |overlap_addr| {
        for (0.., programs) |pi, p| {
            if (p.is_relocatable or p.len == 0) continue;

            const end_of_program = @as(usize, p.origin) + p.len;
            if (end_of_program >= 32 or end_of_program <= overlap_addr or overlap_addr < p.origin) continue;

            const instructions_index = program_instruction_offsets[pi] + overlap_addr - p.origin;
            const instruction_source = self.instruction_source.items[instructions_index];
            const instruction_begin: u32 = @intCast(instruction_source.ptr - self.lexer.source.ptr);
            const instruction_end: u32 = @intCast(instruction_begin + instruction_source.len);
            try self.diag_range(.non_relocatable_programs_overlap, @intCast(overlap_addr), instruction_begin, instruction_end);
            self.lexer.error_reported = false;
        }
    }

    const global_constants = programs[0].constants;
    const final_programs = try arena.dupe(Program, programs[1..]);

    return .{
        .instructions = instructions,
        .instruction_bitmap = instruction_bitmap,
        .global_constants = global_constants,
        .programs = final_programs,
        .diagnostics = try arena.dupe(Diagnostic, self.diagnostics.items),
    };
}

pub fn pass(self: *Assembler) Error!bool {
    self.lexer.reset(.origin);
    self.diagnostics.clearRetainingCapacity();
    self.programs.clearRetainingCapacity();
    self.instructions.clearRetainingCapacity();
    self.instruction_source.clearRetainingCapacity();
    self.found_unresolvable_symbol = false;

    const initial_symbol_count = self.symbols.count();

    // fake program for global symbols:
    try self.programs.append(self.gpa, .{
        .program = .{
            .name = "",
            .pio_version = self.options.max_version,
        },
        .instruction_offset = 0,
        .source_offset = 0,
    });

    while (self.lexer.kind != .eof) {
        self.lexer.error_reported = false;
        while (try self.label()) {}
        self.lexer.skip_linespace();
        if (self.interpolation() or try self.directive() or try self.instruction()) {
            self.lexer.skip_linespace();
            if (!self.lexer.try_token(.newline) and !self.lexer.try_token(.eof)) {
                const begin = self.lexer.offset;
                self.lexer.skip_to_end_of_line();
                try self.diag_simple_range(.expected_end_of_line, begin, self.lexer.offset);
                _ = self.lexer.try_token(.newline);
            }
        } else if (self.lexer.try_token(.newline) or self.lexer.kind == .eof) {
            // empty line
        } else {
            const begin = self.lexer.offset;
            self.lexer.skip_to_end_of_line();
            try self.diag_simple_range(.unrecognized_instruction, begin, self.lexer.offset);
            _ = self.lexer.try_token(.newline);
        }
    }

    return self.found_unresolvable_symbol and self.symbols.count() > initial_symbol_count;
}

fn current_program(self: *Assembler) usize {
    return self.programs.len - 1;
}

fn current_address(self: *Assembler) usize {
    const p: *const Program = &self.programs.items(.program)[self.current_program()];
    return p.origin + p.len;
}

fn label(self: *Assembler) Error!bool {
    const snapshot = self.lexer.snapshot();
    const public = self.lexer.try_keyword("public");
    self.lexer.skip_linespace();
    if (self.lexer.kind == .identifier) {
        const symbol_name = self.lexer.span();
        self.lexer.consume();
        if (self.lexer.try_token(.@":")) {
            try self.define_symbol(symbol_name, @intCast(self.current_address()), public);
            return true;
        }
    }
    self.lexer.reset(snapshot);
    return false;
}

fn interpolation(self: *Assembler) bool {
    if (self.lexer.kind != .@"%") return false;
    const snapshot = self.lexer.snapshot();
    self.lexer.consume();
    self.lexer.skip_linespace();
    while (self.lexer.kind == .identifier or self.lexer.kind == .@"-") {
        self.lexer.consume();
    }
    self.lexer.skip_linespace();
    if (self.lexer.try_token(.@"{")) {
        while (true) {
            if (self.lexer.try_token(.eof)) return true;
            if (self.lexer.try_token(.@"%}")) return true;
            self.lexer.consume();
        }
    }
    self.lexer.reset(snapshot);
    return false;
}

fn directive(self: *Assembler) Error!bool {
    if (!self.lexer.try_token(.@".")) return false;

    const directive_begin = self.lexer.offset;

    if (self.lexer.try_keyword("define")) {
        try self.directive_define();
    } else if (self.lexer.try_keyword("clock_div")) {
        try self.directive_clock_div(directive_begin);
    } else if (self.lexer.try_keyword("fifo")) {
        try self.directive_fifo(directive_begin);
    } else if (self.lexer.try_keyword("mov_status")) {
        try self.directive_mov_status(directive_begin);
    } else if (self.lexer.try_keyword("in")) {
        try self.directive_in(directive_begin);
    } else if (self.lexer.try_keyword("out")) {
        try self.directive_out(directive_begin);
    } else if (self.lexer.try_keyword("program")) {
        try self.directive_program(directive_begin);
    } else if (self.lexer.try_keyword("origin")) {
        try self.directive_origin(directive_begin);
    } else if (self.lexer.try_keyword("pio_version")) {
        try self.directive_pio_version(directive_begin);
    } else if (self.lexer.try_keyword("set")) {
        try self.directive_set(directive_begin);
    } else if (self.lexer.try_keyword("side_set")) {
        try self.directive_side_set(directive_begin);
    } else if (self.lexer.try_keyword("wrap_target")) {
        try self.directive_wrap_target(directive_begin);
    } else if (self.lexer.try_keyword("wrap")) {
        try self.directive_wrap_source(directive_begin);
    } else if (self.lexer.try_keyword("word")) {
        try self.directive_word(directive_begin);
    } else if (self.lexer.try_keyword("lang_opt")) {
        self.lexer.skip_to_end_of_line();
    } else {
        try self.diag_simple(.invalid_directive);
        self.lexer.skip_to_end_of_line();
    }

    return true;
}

fn directive_define(self: *Assembler) Error!void {
    self.lexer.skip_linespace();
    const public = self.lexer.try_keyword("public");
    self.lexer.skip_linespace();
    var symbol_name: []const u8 = "";
    if (self.lexer.kind == .identifier) {
        symbol_name = self.lexer.span();
        self.lexer.consume();
        self.lexer.skip_linespace();
        if (self.value() catch |err| switch (err) {
            error.OutOfMemory => |e| return e,
            error.UndefinedSymbol => {
                self.lexer.skip_to_end_of_line();
                return;
            },
        }) |val| {
            try self.define_symbol(symbol_name, val, public);
        } else {
            try self.diag_simple(.expected_value);
            self.lexer.skip_to_end_of_line();
        }
    } else {
        try self.diag_simple(.expected_symbol_name);
        self.lexer.skip_to_end_of_line();
    }
}

fn directive_clock_div(self: *Assembler, directive_begin: u32) Error!void {
    const pi = self.current_program();
    const p: *Program = &self.programs.items(.program)[pi];
    const flags: *std.EnumSet(Program_Data.Flags) = &self.programs.items(.flags)[pi];

    self.lexer.skip_linespace();
    const div_begin = self.lexer.offset;
    var int = (try self.number()) orelse {
        try self.diag_simple(.expected_clock_divisor);
        self.lexer.skip_to_end_of_line();
        return;
    };
    var frac: i32 = 0;
    const frac_begin = self.lexer.offset;
    if (self.lexer.try_token(.@".") and self.lexer.try_token(.number)) {
        const frac_end = self.lexer.offset;
        const frac_str = self.lexer.source[frac_begin..frac_end];
        const frac_f64_raw: f64 = std.fmt.parseFloat(f64, frac_str) catch v: {
            try self.diag_simple_at(.invalid_clock_divisor_fraction, frac_begin + 1);
            break :v 0;
        };
        const frac_f64_scaled = frac_f64_raw * 256;
        frac = @trunc(frac_f64_scaled);
        const frac_f64: f64 = @floatFromInt(frac);
        if (frac_f64 != frac_f64_scaled) {
            try self.diag_simple_at(.invalid_clock_divisor_fraction, frac_begin + 1);
        }
    }

    if (int < 1) {
        try self.diag_simple_at(.clock_divisor_integer_out_of_range, div_begin);
        int = 1;
    } else if (int > 65536) {
        try self.diag_simple_at(.clock_divisor_integer_out_of_range, div_begin);
        int = 65536;
    }

    if (int == 65536 and frac != 0) {
        try self.diag_simple_at(.clock_divisor_fraction_must_be_zero, frac_begin + 1);
        frac = 0;
    } else if (frac < 0 or frac > 255) {
        try self.diag_simple_at(.clock_divisor_fraction_out_of_range, frac_begin + 1);
        frac = 0;
    }

    if (flags.contains(.clock_div_set)) {
        try self.diag_simple_at(.clock_div_already_set, directive_begin);
    } else if (p.len > 0) {
        try self.diag_simple_at(.clock_div_after_instruction, directive_begin);
    } else {
        p.clock_div = .{
            .int = @intCast(int),
            .frac = @intCast(frac),
        };
        flags.insert(.clock_div_set);
    }
}

fn directive_fifo(self: *Assembler, directive_begin: u32) Error!void {
    const pi = self.current_program();
    const p: *Program = &self.programs.items(.program)[pi];
    const flags: *std.EnumSet(Program_Data.Flags) = &self.programs.items(.flags)[pi];

    self.lexer.skip_linespace();
    const context = self.lexer.offset;
    var mode: pio.FIFO_Mode = p.fifo_mode;
    if (self.lexer.try_enum(pio.FIFO_Mode)) |m| {
        mode = m;
    } else if (self.lexer.try_enum(FIFO_Mode_Pioasm)) |m| {
        mode = m.to_mode();
    } else {
        try self.diag_simple(.expected_fifo_mode);
        return;
    }

    switch (mode) {
        .tx4_rx4, .tx8, .rx8 => {},
        .tx4_put4, .tx4_get4, .tx4_getput4 => {
            if (p.pio_version == .v0) {
                try self.diag_simple_at(.put_get_not_supported_rp2040, context);
                return;
            }
            flags.insert(.pio_version_set_implicitly);
        },
    }

    if (flags.contains(.fifo_mode_set)) {
        try self.diag_simple_at(.fifo_mode_already_set, directive_begin);
    } else if (flags.contains(.fifo_mode_set_implicitly)) {
        try self.diag_simple_at(.fifo_mode_already_set_implicitly, directive_begin);
    } else if (p.len > 0) {
        try self.diag_simple_at(.fifo_mode_after_instruction, directive_begin);
    } else {
        p.fifo_mode = mode;
        flags.insert(.fifo_mode_set);
    }
}

fn directive_mov_status(self: *Assembler, directive_begin: u32) Error!void {
    const pi = self.current_program();
    const p: *Program = &self.programs.items(.program)[pi];
    const flags: *std.EnumSet(Program_Data.Flags) = &self.programs.items(.flags)[pi];

    self.lexer.skip_linespace();
    const mode_begin = self.lexer.offset;
    if (self.lexer.try_keyword("rxfifo")) {
        self.lexer.skip_linespace();
        if (!self.lexer.try_token(.@"<")) {
            try self.diag_simple(.expected_less_than);
        }

        self.lexer.skip_linespace();
        const count_begin = self.lexer.offset;
        const count = try self.value_or_default(0);
        const count_end = self.lexer.offset;

        const max_count: u4 = switch (p.fifo_mode) {
            .tx4_rx4 => 4,
            .tx8 => 0,
            .rx8 => 8,
            .tx4_put4 => 0,
            .tx4_get4 => 0,
            .tx4_getput4 => 0,
        };

        if (count < 0 or count > max_count) {
            try self.diag_full_range(.fifo_threshold_out_of_range, count, max_count, count_begin, count_end);
        } else if (flags.contains(.status_mode_set)) {
            try self.diag_simple_at(.status_mode_already_set, directive_begin);
        } else if (p.len > 0) {
            try self.diag_simple_at(.status_mode_after_instruction, directive_begin);
        } else {
            p.status_mode = .{ .rxfifo_less_than = @intCast(count) };
            flags.insert(.status_mode_set);
            flags.insert(.fifo_mode_set_implicitly);
        }
    } else if (self.lexer.try_keyword("txfifo")) {
        self.lexer.skip_linespace();
        if (!self.lexer.try_token(.@"<")) {
            try self.diag_simple(.expected_less_than);
        }

        self.lexer.skip_linespace();
        const count_begin = self.lexer.offset;
        const count = try self.value_or_default(0);
        const count_end = self.lexer.offset;

        const max_count: u4 = switch (p.fifo_mode) {
            .tx4_rx4 => 4,
            .tx8 => 8,
            .rx8 => 0,
            .tx4_put4 => 4,
            .tx4_get4 => 4,
            .tx4_getput4 => 4,
        };

        if (count < 0 or count > max_count) {
            try self.diag_full_range(.fifo_threshold_out_of_range, count, max_count, count_begin, count_end);
        } else if (flags.contains(.status_mode_set)) {
            try self.diag_simple_at(.status_mode_already_set, directive_begin);
        } else if (p.len > 0) {
            try self.diag_simple_at(.status_mode_after_instruction, directive_begin);
        } else {
            p.status_mode = .{ .txfifo_less_than = @intCast(count) };
            flags.insert(.status_mode_set);
            flags.insert(.fifo_mode_set_implicitly);
        }
    } else if (self.lexer.try_keyword("irq")) {
        var prev_offset: ?u32 = null;
        var next_offset: ?u32 = null;

        while (true) {
            self.lexer.skip_linespace();
            const token_offset = self.lexer.offset;
            if (self.lexer.try_keyword("prev")) {
                prev_offset = token_offset;
            } else if (self.lexer.try_keyword("next")) {
                next_offset = token_offset;
            } else if (!self.lexer.try_keyword("set")) {
                break;
            }
        }

        if (prev_offset != null and next_offset != null) {
            try self.diag_simple_at(.irq_status_mode_with_both_prev_and_next, @max(prev_offset.?, next_offset.?));
        }

        self.lexer.skip_linespace();
        const index_begin = self.lexer.offset;
        const index = try self.value_or_default(0);
        const index_end = self.lexer.offset;

        if (index < 0 or index > 7) {
            try self.diag_range(.irq_index_out_of_range, index, index_begin, index_end);
        } else if (flags.contains(.status_mode_set)) {
            try self.diag_simple_at(.status_mode_already_set, directive_begin);
        } else if (p.len > 0) {
            try self.diag_simple_at(.status_mode_after_instruction, directive_begin);
        } else if (p.pio_version == .v0) {
            try self.diag_simple_at(.irq_status_mode_not_supported_rp2040, mode_begin);
        } else {
            if (prev_offset != null) {
                p.status_mode = .{ .irq_set_prev_pio = @intCast(index) };
            } else if (next_offset != null) {
                p.status_mode = .{ .irq_set_next_pio = @intCast(index) };
            } else {
                p.status_mode = .{ .irq_set = @intCast(index) };
            }
            flags.insert(.status_mode_set);
            flags.insert(.pio_version_set_implicitly);
        }
    } else {
        try self.diag_simple(.expected_mov_status_kind);
    }
}

fn directive_in(self: *Assembler, directive_begin: u32) Error!void {
    const pi = self.current_program();
    const p: *Program = &self.programs.items(.program)[pi];
    const flags: *std.EnumSet(Program_Data.Flags) = &self.programs.items(.flags)[pi];

    self.lexer.skip_linespace();
    const count_begin = self.lexer.offset;
    var count = try self.value_or_default(32);
    const count_end = self.lexer.offset;

    self.lexer.skip_linespace();
    const dir: pio.Shift_Direction = self.lexer.try_enum(pio.Shift_Direction) orelse p.in.shift;

    self.lexer.skip_linespace();
    const auto = self.lexer.try_keyword("auto");

    self.lexer.skip_linespace();
    const threshold_begin = self.lexer.offset;
    var maybe_threshold = self.value() catch |err| switch (err) {
        error.OutOfMemory => |e| return e,
        error.UndefinedSymbol => 0,
    };
    const threshold_end = self.lexer.offset;

    if (count < 1 or count > 32) {
        try self.diag_range(.in_count_out_of_range, count, count_begin, count_end);
        count = 32;
    } else if (count < 32) {
        if (p.pio_version == .v0) {
            try self.diag_range(.in_count_out_of_range_rp2040, count, count_begin, count_end);
        }
        flags.insert(.pio_version_set_implicitly);
    }

    if (maybe_threshold) |threshold| {
        if (threshold < 1 or threshold > 32) {
            try self.diag_range(.in_threshold_out_of_range, threshold, threshold_begin, threshold_end);
            maybe_threshold = null;
        }
    }

    if (flags.contains(.in_config_set)) {
        try self.diag_simple_at(.in_config_already_set, directive_begin);
    } else if (p.len > 0) {
        try self.diag_simple_at(.in_config_after_instruction, directive_begin);
    } else {
        p.in = .{
            .base_gpio = p.in.base_gpio,
            .count = @intCast(count),
            .shift = dir,
            .conditional_push = .{
                .threshold = @intCast(maybe_threshold orelse p.in.conditional_push.threshold),
                .auto = auto,
            },
        };
        flags.insert(.in_config_set);
    }
}

fn directive_out(self: *Assembler, directive_begin: u32) Error!void {
    const pi = self.current_program();
    const p: *Program = &self.programs.items(.program)[pi];
    const flags: *std.EnumSet(Program_Data.Flags) = &self.programs.items(.flags)[pi];

    self.lexer.skip_linespace();
    const count_begin = self.lexer.offset;
    var count = try self.value_or_default(32);
    const count_end = self.lexer.offset;

    self.lexer.skip_linespace();
    const dir: pio.Shift_Direction = self.lexer.try_enum(pio.Shift_Direction) orelse p.in.shift;

    self.lexer.skip_linespace();
    const auto = self.lexer.try_keyword("auto");

    self.lexer.skip_linespace();
    const threshold_begin = self.lexer.offset;
    var maybe_threshold = self.value() catch |err| switch (err) {
        error.OutOfMemory => |e| return e,
        error.UndefinedSymbol => 0,
    };
    const threshold_end = self.lexer.offset;

    if (count < 0 or count > 32) {
        try self.diag_range(.out_count_out_of_range, count, count_begin, count_end);
        count = 0;
    }

    if (maybe_threshold) |threshold| {
        if (threshold < 1 or threshold > 32) {
            try self.diag_range(.out_threshold_out_of_range, threshold, threshold_begin, threshold_end);
            maybe_threshold = null;
        }
    }

    if (flags.contains(.out_config_set)) {
        try self.diag_simple_at(.out_config_already_set, directive_begin);
    } else if (p.len > 0) {
        try self.diag_simple_at(.out_config_after_instruction, directive_begin);
    } else {
        p.out = .{
            .base_gpio = p.out.base_gpio,
            .count = @intCast(count),
            .shift = dir,
            .conditional_pull = .{
                .threshold = @intCast(maybe_threshold orelse p.out.conditional_pull.threshold),
                .auto = auto,
            },
            .mode = p.out.mode,
        };
        flags.insert(.out_config_set);
    }
}

fn directive_program(self: *Assembler, directive_begin: u32) Error!void {
    self.lexer.skip_linespace();
    var program_name: []const u8 = "";
    if (self.lexer.kind == .identifier) {
        program_name = self.lexer.span();
        self.lexer.consume();
    } else {
        try self.diag_simple(.expected_program_name);
        self.lexer.skip_to_end_of_line();
    }
    var p = self.programs.items(.program)[0];
    p.name = program_name;
    try self.programs.append(self.gpa, .{
        .program = p,
        .instruction_offset = @intCast(self.instructions.items.len),
        .source_offset = directive_begin - 1,
    });
}

fn directive_origin(self: *Assembler, directive_begin: u32) Error!void {
    self.lexer.skip_linespace();
    const context = self.lexer.offset;
    const val = try self.value_or_default(0);
    const pi = self.current_program();
    const p: *Program = &self.programs.items(.program)[pi];
    const flags: *std.EnumSet(Program_Data.Flags) = &self.programs.items(.flags)[pi];

    if (pi == 0) {
        try self.diag_simple_at(.directive_invalid_outside_program, directive_begin);
    } else if (p.len > 0) {
        try self.diag_simple_at(.origin_after_instruction, directive_begin);
    } else if (!p.is_relocatable) {
        try self.diag_simple_at(.origin_already_set, directive_begin);
    } else if (flags.contains(.wrap_target_set)) {
        try self.diag_simple_at(.origin_after_wrap_target, directive_begin);
    } else if (val < 0 or val >= 32) {
        try self.diag_at(.origin_out_of_range, val, context);
    } else {
        p.origin = @intCast(val);
        p.is_relocatable = false;
    }
}

fn directive_pio_version(self: *Assembler, directive_begin: u32) Error!void {
    const pi = self.current_program();
    const p: *Program = &self.programs.items(.program)[pi];
    const flags: *std.EnumSet(Program_Data.Flags) = &self.programs.items(.flags)[pi];

    self.lexer.skip_linespace();
    const context = self.lexer.offset;
    const pio_version = if (self.lexer.try_keyword("rp2040")) v: {
        break :v .v0;
    } else if (self.lexer.try_keyword("rp2350")) v: {
        break :v .v1;
    } else switch (try self.value_or_default(1)) {
        0 => .v0,
        1 => .v1,
        else => |val| v: {
            try self.diag_at(.invalid_pio_version, val, context);
            break :v p.pio_version;
        },
    };

    if (p.len > 0) {
        try self.diag_simple_at(.pio_version_after_instruction, directive_begin);
    } else if (flags.contains(.pio_version_set)) {
        try self.diag_simple_at(.pio_version_already_set, directive_begin);
    } else if (flags.contains(.pio_version_set_implicitly)) {
        try self.diag_simple_at(.pio_version_already_set_implicitly, directive_begin);
    } else if (@backingInt(pio_version) > @backingInt(self.options.max_version)) {
        try self.diag_at(.pio_version_exceeds_max_allowed, @backingInt(pio_version), context);
    } else {
        p.pio_version = pio_version;
        flags.insert(.pio_version_set);
    }
}

fn directive_set(self: *Assembler, directive_begin: u32) Error!void {
    const pi = self.current_program();
    const p: *Program = &self.programs.items(.program)[pi];
    const flags: *std.EnumSet(Program_Data.Flags) = &self.programs.items(.flags)[pi];

    self.lexer.skip_linespace();
    const count_begin = self.lexer.offset;
    var count = try self.value_or_default(0);
    const count_end = self.lexer.offset;

    if (count < 0 or count > 5) {
        try self.diag_range(.set_count_out_of_range, count, count_begin, count_end);
        count = 0;
    }

    if (flags.contains(.set_set)) {
        try self.diag_simple_at(.set_already_set, directive_begin);
    } else if (p.len > 0) {
        try self.diag_simple_at(.set_after_instruction, directive_begin);
    } else {
        p.set = .{
            .base_gpio = p.set.base_gpio,
            .count = @intCast(count),
        };
        flags.insert(.set_set);
    }
}

fn directive_side_set(self: *Assembler, directive_begin: u32) Error!void {
    const pi = self.current_program();
    const p: *Program = &self.programs.items(.program)[pi];
    const flags: *std.EnumSet(Program_Data.Flags) = &self.programs.items(.flags)[pi];

    self.lexer.skip_linespace();
    const count_begin = self.lexer.offset;
    var count = try self.value_or_default(0);
    const count_end = self.lexer.offset;

    self.lexer.skip_linespace();
    const optional = self.lexer.try_keyword("opt");

    self.lexer.skip_linespace();
    const pindirs = self.lexer.try_keyword("pindirs");

    if (optional) {
        if (count < 0 or count > 4) {
            try self.diag_range(.optional_side_set_count_out_of_range, count, count_begin, count_end);
            count = 0;
        }
    } else {
        if (count < 0 or count > 5) {
            try self.diag_range(.side_set_count_out_of_range, count, count_begin, count_end);
            count = 0;
        }
    }

    if (flags.contains(.side_set_set)) {
        try self.diag_simple_at(.side_set_already_set, directive_begin);
    } else if (p.len > 0) {
        try self.diag_simple_at(.side_set_after_instruction, directive_begin);
    } else {
        p.side_set = .{
            .base_gpio = p.side_set.base_gpio,
            .count = @intCast(count),
            .optional = optional,
            .mode = if (pindirs) .pin_dirs else .pins,
        };
        flags.insert(.side_set_set);
    }
}

fn directive_wrap_target(self: *Assembler, directive_begin: u32) Error!void {
    const pi = self.current_program();
    const p: *Program = &self.programs.items(.program)[pi];
    const flags: *std.EnumSet(Program_Data.Flags) = &self.programs.items(.flags)[pi];

    const next_addr = self.current_address();

    if (flags.contains(.wrap_target_set)) {
        try self.diag_simple_at(.wrap_target_already_set, directive_begin);
    } else {
        p.wrap.target = @intCast(next_addr);
        flags.insert(.wrap_target_set);
    }
}

fn directive_wrap_source(self: *Assembler, directive_begin: u32) Error!void {
    const pi = self.current_program();
    const p: *Program = &self.programs.items(.program)[pi];
    const flags: *std.EnumSet(Program_Data.Flags) = &self.programs.items(.flags)[pi];

    const next_addr = self.current_address();

    if (flags.contains(.wrap_source_set)) {
        try self.diag_simple_at(.wrap_source_already_set, directive_begin);
    } else if (next_addr == p.origin) {
        try self.diag_simple_at(.wrap_source_without_previous_instruction, directive_begin);
    } else {
        p.wrap.source = @intCast(next_addr - 1);
        flags.insert(.wrap_source_set);
    }
}

fn directive_word(self: *Assembler, directive_begin: u32) Error!void {
    self.lexer.skip_linespace();
    const context = self.lexer.offset;
    var val = try self.value_or_default(0);
    if (val < 0 or val > std.math.maxInt(u16)) {
        try self.diag_at(.invalid_raw_instruction_word, val, context);
        val = 0;
    }
    const val_u16: u16 = @intCast(val);
    try self.add_instruction(@bitCast(val_u16), directive_begin - 1, self.lexer.offset);
}

fn instruction(self: *Assembler) Error!bool {
    const begin = self.lexer.offset;
    const op = self.lexer.try_enum(Mnemonic) orelse return false;

    const pi = self.current_program();
    const program = &self.programs.items(.program)[pi];

    self.lexer.skip_linespace();
    var insn: Instruction = switch (op) {
        .nop => .{
            .delay_and_side_set = undefined,
            .opcode = .mov,
            .details = .{
                .mov = .{
                    .source = .y,
                    .dest = .y,
                    .op = .identity,
                },
            },
        },
        .jmp => try self.insn_jmp(),
        .wait => try self.insn_wait(program, begin),
        .in => try self.insn_in(),
        .out => try self.insn_out(program),
        .push => try self.insn_push(program, begin),
        .pull => try self.insn_pull(program, begin),
        .put => try self.insn_put(program, begin),
        .get => try self.insn_get(program, begin),
        .mov => try self.insn_mov(program, begin),
        .irq => try self.insn_irq(),
        .set => try self.insn_set(program),
    };

    var end = self.lexer.offset;

    self.lexer.skip_linespace();
    var delay: i32 = 0;
    var delay_begin = self.lexer.offset;
    var found_early_delay = false;
    if (self.lexer.try_token(.@"[")) {
        found_early_delay = true;
        self.lexer.skip_linespace();
        delay = try self.expr_or_default(0);
        end = self.lexer.offset;
        self.lexer.skip_linespace();
        if (self.lexer.try_token(.@"]")) {
            end = self.lexer.offset;
        } else {
            try self.diag_simple(.expected_end_of_delay);
        }
    }
    var delay_end = self.lexer.offset;

    self.lexer.skip_linespace();
    var side_set: ?i32 = null;
    const side_set_begin = self.lexer.offset;
    if (self.lexer.try_keyword("side")) {
        self.lexer.skip_linespace();
        side_set = try self.value_or_default(0);
        end = self.lexer.offset;
    }
    const side_set_end = self.lexer.offset;

    if (!found_early_delay) {
        self.lexer.skip_linespace();
        delay_begin = self.lexer.offset;
        if (self.lexer.try_token(.@"[")) {
            self.lexer.skip_linespace();
            delay = try self.expr_or_default(0);
            end = self.lexer.offset;
            self.lexer.skip_linespace();
            if (self.lexer.try_token(.@"]")) {
                end = self.lexer.offset;
            } else {
                try self.diag_simple(.expected_end_of_delay);
            }
        }
        delay_end = self.lexer.offset;
    }

    insn.delay_and_side_set = try self.compute_instruction_delay_and_side_set(
        program.side_set,
        delay,
        delay_begin,
        delay_end,
        side_set,
        side_set_begin,
        side_set_end,
    );

    try self.add_instruction(insn, begin, end);
    return true;
}

fn insn_jmp(self: *Assembler) Error!Instruction {
    var condition: Instruction.Condition = .always;
    if (self.lexer.try_keyword("pin")) {
        condition = .pin;
    } else if (self.lexer.try_token(.@"!") or self.lexer.try_token(.@"~")) {
        self.lexer.skip_linespace();
        if (self.lexer.try_keyword("x")) {
            condition = .x_is_zero;
        } else if (self.lexer.try_keyword("y")) {
            condition = .y_is_zero;
        } else if (self.lexer.try_keyword("osre")) {
            condition = .osre_is_zero;
        } else {
            try self.diag_simple(.expected_x_y_or_osre);
        }
    } else if (self.lexer.try_keyword("x")) {
        self.lexer.skip_linespace();
        if (self.lexer.try_token(.@"--")) {
            condition = .x_is_not_zero_postdec;
        } else if (self.lexer.try_token(.@"==")) {
            condition = .x_is_zero;
            self.lexer.skip_linespace();
            const context = self.lexer.offset;
            if (try self.number()) |n| {
                if (n != 0) try self.diag_simple_at(.expected_zero, context);
            } else {
                try self.diag_simple(.expected_zero);
            }
        } else if (self.lexer.try_token(.@"!=")) {
            condition = .x_is_not_y;
            self.lexer.skip_linespace();
            if (!self.lexer.try_keyword("y")) {
                try self.diag_simple(.expected_y);
            }
        } else {
            try self.diag_simple(.expected_decrement_eql_or_neql);
        }
    } else if (self.lexer.try_keyword("y")) {
        self.lexer.skip_linespace();
        if (self.lexer.try_token(.@"--")) {
            condition = .y_is_not_zero_postdec;
        } else if (self.lexer.try_token(.@"==")) {
            condition = .y_is_zero;
            self.lexer.skip_linespace();
            const context = self.lexer.offset;
            if (try self.number()) |n| {
                if (n != 0) try self.diag_simple_at(.expected_zero, context);
            } else {
                try self.diag_simple(.expected_zero);
            }
        } else if (self.lexer.try_token(.@"!=")) {
            condition = .x_is_not_y;
            self.lexer.skip_linespace();
            if (!self.lexer.try_keyword("x")) {
                try self.diag_simple(.expected_x);
            }
        } else {
            try self.diag_simple(.expected_decrement_eql_or_neql);
        }
    }

    self.lexer.skip_linespace();
    _ = self.lexer.try_token(.@",");

    self.lexer.skip_linespace();
    const target_begin = self.lexer.offset;
    var target = try self.value_or_default(0);
    if (target < 0 or target >= 32) {
        try self.diag_range(.jump_target_out_of_range, target, target_begin, self.lexer.offset);
        target = 0;
    }

    return .{
        .delay_and_side_set = undefined,
        .opcode = .jmp,
        .details = .{
            .jmp = .{
                .addr = @intCast(target),
                .condition = condition,
            },
        },
    };
}

fn insn_wait(self: *Assembler, p: *const Program, begin: u32) Error!Instruction {
    const polarity_begin = self.lexer.offset;
    var polarity = try self.value_or_default(0);
    if (polarity < 0 or polarity > 1) {
        try self.diag_range(.invalid_polarity, polarity, polarity_begin, self.lexer.offset);
        polarity = 1;
    }

    self.lexer.skip_linespace();
    _ = self.lexer.try_token(.@",");

    self.lexer.skip_linespace();
    if (self.lexer.try_keyword("gpio")) {
        self.lexer.skip_linespace();
        _ = self.lexer.try_token(.@",");

        self.lexer.skip_linespace();
        const index_begin = self.lexer.offset;
        var index = try self.value_or_default(0);
        if (index < 0 or index >= 32) {
            try self.diag_range(.gpio_index_out_of_range, index, index_begin, self.lexer.offset);
            index = 0;
        }
        return .{
            .delay_and_side_set = undefined,
            .opcode = .wait,
            .details = .{
                .wait = .{
                    .index = @intCast(index),
                    .source = .gpio,
                    .polarity = @fromBackingInt(@intCast(polarity)),
                },
            },
        };
    } else if (self.lexer.try_keyword("pin")) {
        self.lexer.skip_linespace();
        _ = self.lexer.try_token(.@",");

        self.lexer.skip_linespace();
        const index_begin = self.lexer.offset;
        var index = try self.value_or_default(0);
        if (index < 0 or index >= 32) {
            try self.diag_range(.pin_index_out_of_range, index, index_begin, self.lexer.offset);
            index = 0;
        }
        return .{
            .delay_and_side_set = undefined,
            .opcode = .wait,
            .details = .{
                .wait = .{
                    .index = @intCast(index),
                    .source = .pin,
                    .polarity = @fromBackingInt(@intCast(polarity)),
                },
            },
        };
    } else if (self.lexer.try_keyword("jmppin") or self.lexer.try_keyword("jmp_pin")) {
        self.lexer.skip_linespace();
        _ = self.lexer.try_token(.@",");

        self.lexer.skip_linespace();
        var offset: i32 = 0;
        if (self.lexer.try_token(.@"+")) {
            self.lexer.skip_linespace();
            const offset_begin = self.lexer.offset;
            offset = try self.value_or_default(0);
            if (offset < 0 or offset >= 4) {
                try self.diag_range(.jmp_pin_offset_out_of_range, offset, offset_begin, self.lexer.offset);
                offset = 0;
            }
        }

        const flags: *std.EnumSet(Program_Data.Flags) = &self.programs.items(.flags)[self.current_program()];
        if (p.pio_version == .v0) {
            try self.diag_simple_range(.wait_jmp_pin_not_supported_rp2040, begin, self.lexer.offset);
        }
        flags.insert(.pio_version_set_implicitly);

        return .{
            .delay_and_side_set = undefined,
            .opcode = .wait,
            .details = .{
                .wait = .{
                    .index = @intCast(offset),
                    .source = .jmp_pin,
                    .polarity = @fromBackingInt(@intCast(polarity)),
                },
            },
        };
    } else if (self.lexer.try_keyword("irq")) {
        self.lexer.skip_linespace();
        _ = self.lexer.try_token(.@",");

        self.lexer.skip_linespace();
        var mode: Instruction.IRQ_Index_Mode = .absolute_same_pio;
        if (self.lexer.try_enum(IRQ_Index_Mode_Mnemonic)) |m| mode = m.to_mode();

        self.lexer.skip_linespace();
        _ = self.lexer.try_token(.@",");

        self.lexer.skip_linespace();
        const index_begin = self.lexer.offset;
        var index = try self.value_or_default(0);
        if (index < 0 or index >= 8) {
            try self.diag_range(.irq_index_out_of_range, index, index_begin, self.lexer.offset);
            index = 0;
        }

        self.lexer.skip_linespace();
        _ = self.lexer.try_token(.@",");

        self.lexer.skip_linespace();
        const rel_begin = self.lexer.offset;
        if (self.lexer.try_enum(IRQ_Index_Mode_Mnemonic)) |m| {
            if (mode != .absolute_same_pio) {
                try self.diag_simple_at(.multiple_irq_index_modes, rel_begin);
            } else {
                mode = m.to_mode();
            }
        }

        return .{
            .delay_and_side_set = undefined,
            .opcode = .wait,
            .details = .{
                .wait_irq = .{
                    .index = @intCast(index),
                    .index_mode = mode,
                    .clear_irq_when_done = polarity != 0,
                },
            },
        };
    }

    try self.diag_simple_range(.invalid_wait_instruction, begin, self.lexer.offset);
    return .{
        .delay_and_side_set = undefined,
        .opcode = .wait,
        .details = .{
            .wait_irq = .{
                .index = 0,
                .index_mode = .absolute_same_pio,
                .clear_irq_when_done = false,
            },
        },
    };
}

fn insn_in(self: *Assembler) Error!Instruction {
    const Source = @TypeOf(@as(Instruction.Details, undefined).in.source);
    const source: Source = self.lexer.try_enum(Source) orelse s: {
        try self.diag_simple(.expected_in_source);
        break :s .pins;
    };

    self.lexer.skip_linespace();
    _ = self.lexer.try_token(.@",");

    self.lexer.skip_linespace();
    const count_begin = self.lexer.offset;
    var count = try self.value_or_default(32);
    if (count < 1 or count > 32) {
        try self.diag_range(.bit_count_out_of_range, count, count_begin, self.lexer.offset);
        count = 0;
    } else if (count == 32) {
        count = 0;
    }

    return .{
        .delay_and_side_set = undefined,
        .opcode = .in,
        .details = .{
            .in = .{
                .count = @intCast(count),
                .source = source,
            },
        },
    };
}

fn insn_out(self: *Assembler, p: *const Program) Error!Instruction {
    const Dest = @TypeOf(@as(Instruction.Details, undefined).out.dest);
    const dest_begin = self.lexer.offset;
    const dest: Dest = self.lexer.try_enum(Dest) orelse d: {
        if (self.lexer.try_keyword("null")) {
            break :d .discard;
        } else {
            try self.diag_simple(.expected_out_dest);
            break :d .pins;
        }
    };

    if (dest == .exec) {
        if (!self.options.allow_exec) {
            try self.diag_simple_at(.exec_not_allowed, dest_begin);
        } else if (p.is_relocatable) {
            try self.diag_simple_at(.exec_requires_origin, dest_begin);
        }
    }

    self.lexer.skip_linespace();
    _ = self.lexer.try_token(.@",");

    self.lexer.skip_linespace();
    const count_begin = self.lexer.offset;
    var count = try self.value_or_default(32);
    if (count < 1 or count > 32) {
        try self.diag_range(.bit_count_out_of_range, count, count_begin, self.lexer.offset);
        count = 0;
    } else if (count == 32) {
        count = 0;
    }

    return .{
        .delay_and_side_set = undefined,
        .opcode = .out,
        .details = .{
            .out = .{
                .count = @intCast(count),
                .dest = dest,
            },
        },
    };
}

fn insn_push(self: *Assembler, p: *const Program, begin: u32) Error!Instruction {
    const if_full = self.lexer.try_keyword("iffull") or self.lexer.try_keyword("if_full");

    self.lexer.skip_linespace();
    _ = self.lexer.try_token(.@",");

    self.lexer.skip_linespace();
    var block = true;
    if (self.lexer.try_keyword("block")) {
        block = true;
    } else if (self.lexer.try_keyword("noblock") or self.lexer.try_keyword("no_block")) {
        block = false;
    }

    switch (p.fifo_mode) {
        .tx4_rx4, .rx8 => {},
        .tx8, .tx4_put4, .tx4_get4, .tx4_getput4 => {
            try self.diag_simple_range(.no_rx_fifo_available, begin, self.lexer.offset);
        },
    }

    return .{
        .delay_and_side_set = undefined,
        .opcode = .push_pull_put_get,
        .details = .{
            .push = .{
                .wait_until_fifo_not_full = block,
                .unless_under_threshold = if_full,
            },
        },
    };
}

fn insn_pull(self: *Assembler, p: *const Program, begin: u32) Error!Instruction {
    const if_empty = self.lexer.try_keyword("ifempty") or self.lexer.try_keyword("if_empty");

    self.lexer.skip_linespace();
    _ = self.lexer.try_token(.@",");

    self.lexer.skip_linespace();
    var block = true;
    if (self.lexer.try_keyword("block")) {
        block = true;
    } else if (self.lexer.try_keyword("noblock") or self.lexer.try_keyword("no_block")) {
        block = false;
    }

    switch (p.fifo_mode) {
        .tx4_rx4, .tx8, .tx4_put4, .tx4_get4, .tx4_getput4 => {},
        .rx8 => {
            try self.diag_simple_range(.no_tx_fifo_available, begin, self.lexer.offset);
        },
    }

    return .{
        .delay_and_side_set = undefined,
        .opcode = .push_pull_put_get,
        .details = .{
            .pull = .{
                .wait_until_fifo_not_empty = block,
                .unless_under_threshold = if_empty,
            },
        },
    };
}

fn insn_put(self: *Assembler, p: *const Program, begin: u32) Error!Instruction {
    var index: i32 = 0;
    var mode: Instruction.Put_Get_Index_Mode = .immediate;

    self.lexer.skip_linespace();
    if (self.lexer.try_keyword("y")) {
        mode = .y;
    } else {
        mode = .immediate;
        const index_begin = self.lexer.offset;
        index = try self.value_or_default(0);
        if (index < 0 or index >= 4) {
            try self.diag_range(.rx_fifo_index_out_of_range, index, index_begin, self.lexer.offset);
            index = 0;
        }
    }

    return self.insn_put_internal(p, begin, mode, @intCast(index));
}
fn insn_put_internal(self: *Assembler, p: *const Program, begin: u32, mode: Instruction.Put_Get_Index_Mode, index: u2) Error!Instruction {
    switch (p.fifo_mode) {
        .tx4_put4, .tx4_getput4 => {},
        .tx4_rx4, .rx8, .tx8, .tx4_get4 => {
            try self.diag_simple_range(.rx_fifo_put_not_allowed, begin, self.lexer.offset);
        },
    }

    return .{
        .delay_and_side_set = undefined,
        .opcode = .push_pull_put_get,
        .details = .{
            .put = .{
                .index = index,
                .index_mode = mode,
            },
        },
    };
}

fn insn_get(self: *Assembler, p: *const Program, begin: u32) Error!Instruction {
    var index: i32 = 0;
    var mode: Instruction.Put_Get_Index_Mode = .immediate;

    self.lexer.skip_linespace();
    if (self.lexer.try_keyword("y")) {
        mode = .y;
    } else {
        mode = .immediate;
        const index_begin = self.lexer.offset;
        index = try self.value_or_default(0);
        if (index < 0 or index >= 4) {
            try self.diag_range(.rx_fifo_index_out_of_range, index, index_begin, self.lexer.offset);
            index = 0;
        }
    }

    return self.insn_get_internal(p, begin, mode, @intCast(index));
}
fn insn_get_internal(self: *Assembler, p: *const Program, begin: u32, mode: Instruction.Put_Get_Index_Mode, index: u2) Error!Instruction {
    switch (p.fifo_mode) {
        .tx4_get4, .tx4_getput4 => {},
        .tx4_rx4, .rx8, .tx8, .tx4_put4 => {
            try self.diag_simple_range(.rx_fifo_get_not_allowed, begin, self.lexer.offset);
        },
    }

    return .{
        .delay_and_side_set = undefined,
        .opcode = .push_pull_put_get,
        .details = .{
            .get = .{
                .index = index,
                .index_mode = mode,
            },
        },
    };
}

fn insn_mov(self: *Assembler, p: *const Program, begin: u32) Error!Instruction {
    if (self.lexer.try_keyword("rxfifo")) {
        var index: i32 = 0;
        var mode: Instruction.Put_Get_Index_Mode = .immediate;

        self.lexer.skip_linespace();
        if (self.lexer.try_token(.@"[")) {
            self.lexer.skip_linespace();
            if (self.lexer.try_keyword("y")) {
                mode = .y;
            } else {
                mode = .immediate;
                const index_begin = self.lexer.offset;
                index = try self.expr_or_default(0);
                if (index < 0 or index >= 4) {
                    try self.diag_range(.rx_fifo_index_out_of_range, index, index_begin, self.lexer.offset);
                    index = 0;
                }
            }

            self.lexer.skip_linespace();
            if (!self.lexer.try_token(.@"]")) {
                try self.diag_simple(.expected_close_bracket);
            }
        } else {
            try self.diag_simple(.expected_open_bracket);
        }

        self.lexer.skip_linespace();
        _ = self.lexer.try_token(.@",");

        self.lexer.skip_linespace();
        if (!self.lexer.try_keyword("isr")) {
            try self.diag_simple(.expected_isr);
        }

        return self.insn_put_internal(p, begin, mode, @intCast(index));
    }

    const Dest = @TypeOf(@as(Instruction.Details, undefined).mov.dest);
    const dest_begin = self.lexer.offset;
    const dest = self.lexer.try_enum(Dest) orelse d: {
        try self.diag_simple(.expected_mov_dest);
        break :d .pins;
    };

    switch (dest) {
        .exec, .pc => {
            if (!self.options.allow_exec) {
                try self.diag_simple_at(.exec_not_allowed, dest_begin);
            } else if (p.is_relocatable) {
                try self.diag_simple_at(.exec_requires_origin, dest_begin);
            }
        },
        .pindirs => {
            const flags: *std.EnumSet(Program_Data.Flags) = &self.programs.items(.flags)[self.current_program()];
            if (p.pio_version == .v0) {
                try self.diag_simple_range(.mov_pindirs_not_supported_rp2040, begin, self.lexer.offset);
            }
            flags.insert(.pio_version_set_implicitly);
        },
        .pins, .x, .y, .isr, .osr => {},
    }

    self.lexer.skip_linespace();
    _ = self.lexer.try_token(.@",");

    self.lexer.skip_linespace();
    if (self.lexer.try_keyword("rxfifo")) {
        var index: i32 = 0;
        var mode: Instruction.Put_Get_Index_Mode = .immediate;

        self.lexer.skip_linespace();
        if (self.lexer.try_token(.@"[")) {
            self.lexer.skip_linespace();
            if (self.lexer.try_keyword("y")) {
                mode = .y;
            } else {
                mode = .immediate;
                const index_begin = self.lexer.offset;
                index = try self.expr_or_default(0);
                if (index < 0 or index >= 4) {
                    try self.diag_range(.rx_fifo_index_out_of_range, index, index_begin, self.lexer.offset);
                    index = 0;
                }
            }

            self.lexer.skip_linespace();
            if (!self.lexer.try_token(.@"]")) {
                try self.diag_simple(.expected_close_bracket);
            }
        } else {
            try self.diag_simple(.expected_open_bracket);
        }

        if (dest != .osr) {
            try self.diag_simple_at(.expected_osr, dest_begin);
        }

        return self.insn_get_internal(p, begin, mode, @intCast(index));
    }

    const Op = @TypeOf(@as(Instruction.Details, undefined).mov.op);
    const op: Op = if (self.lexer.try_token(.@"::"))
        .bitreverse
    else if (self.lexer.try_token(.@"~") or self.lexer.try_token(.@"!"))
        .complement
    else
        .identity;

    self.lexer.skip_linespace();
    const Source = @TypeOf(@as(Instruction.Details, undefined).mov.source);
    const source = self.lexer.try_enum(Source) orelse s: {
        try self.diag_simple(.expected_mov_source);
        break :s .pins;
    };

    return .{
        .delay_and_side_set = undefined,
        .opcode = .mov,
        .details = .{
            .mov = .{
                .source = source,
                .op = op,
                .dest = dest,
            },
        },
    };
}

fn insn_irq(self: *Assembler) Error!Instruction {
    _ = self.lexer.try_token(.@",");

    self.lexer.skip_linespace();
    var mode_begin = self.lexer.offset;
    var mode: Instruction.IRQ_Index_Mode = .absolute_same_pio;
    if (self.lexer.try_enum(IRQ_Index_Mode_Mnemonic)) |m| mode = m.to_mode();

    var wait_until_cleared = false;
    var clear = false;

    self.lexer.skip_linespace();
    _ = self.lexer.try_token(.@",");

    self.lexer.skip_linespace();
    if (self.lexer.try_keyword("set") or self.lexer.try_keyword("nowait")) {
        wait_until_cleared = false;
        clear = false;
    } else if (self.lexer.try_keyword("wait")) {
        wait_until_cleared = true;
        clear = false;
    } else if (self.lexer.try_keyword("clear")) {
        wait_until_cleared = false;
        clear = true;
    }

    self.lexer.skip_linespace();
    _ = self.lexer.try_token(.@",");

    self.lexer.skip_linespace();
    const index_begin = self.lexer.offset;
    var index = try self.value_or_default(0);
    if (index < 0 or index >= 8) {
        try self.diag_range(.irq_index_out_of_range, index, index_begin, self.lexer.offset);
        index = 0;
    }

    self.lexer.skip_linespace();
    _ = self.lexer.try_token(.@",");

    self.lexer.skip_linespace();
    const rel_begin = self.lexer.offset;
    if (self.lexer.try_enum(IRQ_Index_Mode_Mnemonic)) |m| {
        if (mode != .absolute_same_pio) {
            try self.diag_simple_at(.multiple_irq_index_modes, rel_begin);
        } else {
            mode = m.to_mode();
            mode_begin = rel_begin;
        }
    }

    switch (mode) {
        .absolute_same_pio, .relative_same_pio => {},
        .absolute_prev_pio, .absolute_next_pio => {
            const pi = self.current_program();
            const p: *Program = &self.programs.items(.program)[pi];
            const flags: *std.EnumSet(Program_Data.Flags) = &self.programs.items(.flags)[self.current_program()];
            if (p.pio_version == .v0) {
                try self.diag_simple_at(.irq_index_mode_not_supported_rp2040, mode_begin);
            }
            flags.insert(.pio_version_set_implicitly);
        },
    }

    return .{
        .delay_and_side_set = undefined,
        .opcode = .irq,
        .details = .{
            .irq = .{
                .index = @intCast(index),
                .index_mode = mode,
                .wait_until_cleared = wait_until_cleared,
                .clear = clear,
            },
        },
    };
}

fn insn_set(self: *Assembler, p: *const Program) Error!Instruction {
    const Dest = @TypeOf(@as(Instruction.Details, undefined).set.dest);
    const dest: Dest = self.lexer.try_enum(Dest) orelse d: {
        try self.diag_simple(.expected_out_dest);
        break :d .x;
    };

    self.lexer.skip_linespace();
    _ = self.lexer.try_token(.@",");

    self.lexer.skip_linespace();
    const val_begin = self.lexer.offset;
    var val = try self.value_or_default(32);
    if (val < 0 or val >= 32) {
        try self.diag_full_range(.set_value_out_of_range, val, 32, val_begin, self.lexer.offset);
        val = 0;
    }

    const max_val = (@as(i32, 1) << p.set.count) - 1;
    if (val > max_val) {
        try self.diag_full_range(.set_value_out_of_range, val, @intCast(max_val), val_begin, self.lexer.offset);
    }

    return .{
        .delay_and_side_set = undefined,
        .opcode = .set,
        .details = .{
            .set = .{
                .immediate = @intCast(val),
                .dest = dest,
            },
        },
    };
}

fn compute_instruction_delay_and_side_set(
    self: *Assembler,
    side_set_config: pio.Side_Set_Config,
    delay: i32,
    delay_begin: u32,
    delay_end: u32,
    side_set: ?i32,
    side_set_begin: u32,
    side_set_end: u32,
) Error!u5 {
    var result: u5 = 0;
    var max_delay_bits: u3 = 5;

    if (side_set_config.count > 0) {
        max_delay_bits -= side_set_config.count;

        if (side_set_config.optional) {
            if (side_set != null) {
                result |= 0x10;
            }
            max_delay_bits -= 1;
        } else if (side_set == null) {
            try self.diag_simple_at(.expected_side_set, side_set_begin);
        }

        if (side_set) |ss| {
            const ss_u32: u32 = @bitCast(ss);
            const max_ss = (@as(u32, 1) << side_set_config.count) - 1;
            if (ss_u32 > max_ss) {
                try self.diag_full_range(.side_set_out_of_range, ss, @intCast(max_ss), side_set_begin, side_set_end);
            }

            result |= @intCast((ss_u32 & max_ss) << max_delay_bits);
        }
    } else if (side_set) |_| {
        try self.diag_simple_range(.side_set_not_allowed, side_set_begin, side_set_end);
    }

    const delay_u32: u32 = @bitCast(delay);
    const max_delay = (@as(u32, 1) << max_delay_bits) - 1;
    if (delay_u32 > max_delay) {
        try self.diag_full_range(.delay_out_of_range, delay, @intCast(max_delay), delay_begin, delay_end);
    }

    result |= @intCast(delay_u32 & max_delay);
    return result;
}

fn value_or_default(self: *Assembler, default: i32) Error!i32 {
    const result = self.value() catch |err| switch (err) {
        error.OutOfMemory => |e| return e,
        error.UndefinedSymbol => return default,
    };
    if (result) |r| {
        return r;
    } else {
        try self.diag_simple(.expected_value);
        return default;
    }
}

fn expr_or_default(self: *Assembler, default: i32) Error!i32 {
    const result = self.expr() catch |err| switch (err) {
        error.OutOfMemory => |e| return e,
        error.UndefinedSymbol => return default,
    };
    if (result) |r| {
        return r;
    } else {
        try self.diag_simple(.expected_expression);
        return default;
    }
}

fn value(self: *Assembler) Expr_Error!?i32 {
    if (try self.number()) |n| return n;
    if (try self.symbol()) |n| return n;
    if (try self.paren_expr()) |n| return n;
    return null;
}

const Expr_Error = error{
    OutOfMemory,
    UndefinedSymbol,
};
fn paren_expr(self: *Assembler) Expr_Error!?i32 {
    const snapshot = self.lexer.snapshot();
    self.lexer.skip_linespace();
    if (self.lexer.try_token(.@"(")) {
        self.lexer.skip_linespace();
        var result: i32 = 0;
        if (try self.expr()) |r| {
            result = r;
        } else {
            try self.diag_simple(.expected_expression);
        }

        self.lexer.skip_linespace();
        const expected_end_offset = self.lexer.offset;

        while (true) switch (self.lexer.kind) {
            .@")" => {
                if (self.lexer.offset != expected_end_offset) {
                    try self.diag_simple_at(.expected_end_of_expr, expected_end_offset);
                }
                self.lexer.consume();
                return result;
            },
            .eof, .newline => {
                try self.diag_simple_at(.expected_end_of_expr, expected_end_offset);
                return result;
            },
            else => {
                self.lexer.consume();
            },
        };
    }
    self.lexer.reset(snapshot);
    return null;
}

fn expr(self: *Assembler) Expr_Error!?i32 {
    const snapshot = self.lexer.snapshot();
    self.lexer.skip_linespace();

    const lhs_begin_offset = self.lexer.offset;
    if (try self.value()) |lhs| {
        var result = lhs;
        self.lexer.skip_linespace();
        const op = self.lexer.kind;
        switch (self.lexer.kind) {
            .@"+", .@"-", .@"*", .@"/", .@"<<", .@">>" => {
                self.lexer.consume();
                self.lexer.skip_linespace();
                const rhs_begin_offset = self.lexer.offset;
                if (try self.value()) |rhs| {
                    result = try self.compute_expr(lhs, op, rhs, lhs_begin_offset, rhs_begin_offset, self.lexer.offset);
                } else {
                    try self.diag_simple(.expected_value);
                }
            },
            else => {},
        }

        return result;
    }

    self.lexer.reset(snapshot);
    return null;
}

fn compute_expr(self: *Assembler, lhs: i32, op: Lexer.Token_Kind, rhs: i32, lhs_begin_offset: u32, rhs_begin_offset: u32, end_offset: u32) Error!i32 {
    return switch (op) {
        .@"+" => std.math.add(i32, lhs, rhs) catch |err| switch (err) {
            error.Overflow => {
                try self.diag_simple_range(.expression_result_overflows_i32, lhs_begin_offset, end_offset);
                return lhs +% rhs;
            },
        },
        .@"-" => std.math.sub(i32, lhs, rhs) catch |err| switch (err) {
            error.Overflow => {
                try self.diag_simple_range(.expression_result_overflows_i32, lhs_begin_offset, end_offset);
                return lhs -% rhs;
            },
        },
        .@"*" => std.math.mul(i32, lhs, rhs) catch |err| switch (err) {
            error.Overflow => {
                try self.diag_simple_range(.expression_result_overflows_i32, lhs_begin_offset, end_offset);
                return lhs *% rhs;
            },
        },
        .@"/" => std.math.divFloor(i32, lhs, rhs) catch |err| switch (err) {
            error.Overflow => {
                try self.diag_simple_range(.expression_result_overflows_i32, lhs_begin_offset, end_offset);
                return lhs +% rhs;
            },
            error.DivisionByZero => {
                try self.diag_simple_range(.division_by_zero, rhs_begin_offset, end_offset);
                return 0;
            },
        },
        .@"<<" => {
            if (rhs == 0) {
                return lhs;
            } else if (rhs < 0) {
                try self.diag_simple_range(.negative_shift_amount, rhs_begin_offset, end_offset);
                return 0;
            } else if (rhs >= 32) {
                try self.diag_simple_range(.expression_result_overflows_i32, lhs_begin_offset, end_offset);
                return 0;
            }
            return std.math.shlExact(i32, lhs, @intCast(rhs)) catch |err| switch (err) {
                error.Overflow => {
                    try self.diag_simple_range(.expression_result_overflows_i32, lhs_begin_offset, end_offset);
                    return lhs << @intCast(rhs);
                },
            };
        },
        .@">>" => {
            if (rhs == 0) {
                return lhs;
            } else if (rhs < 0) {
                try self.diag_simple_range(.negative_shift_amount, rhs_begin_offset, end_offset);
                return 0;
            } else if (rhs >= 32) {
                return 0;
            }
            return lhs >> @intCast(rhs);
        },
        else => unreachable,
    };
}

fn number(self: *Assembler) Error!?i32 {
    const snapshot = self.lexer.snapshot();
    self.lexer.skip_linespace();
    const begin = self.lexer.offset;
    const negate = self.lexer.try_token(.@"-");
    if (self.lexer.kind == .number) {
        const str = self.lexer.span();
        self.lexer.consume();
        const num: i32 = std.fmt.parseInt(u31, str, 0) catch |err| switch (err) {
            error.Overflow => v: {
                try self.diag_simple_range(.expression_result_overflows_i32, begin, self.lexer.offset);
                break :v 0;
            },
            error.InvalidCharacter => v: {
                try self.diag_simple_range(.invalid_number, begin, self.lexer.offset);
                break :v 0;
            },
        };
        return if (negate) -num else num;
    }
    self.lexer.reset(snapshot);
    return null;
}

fn symbol(self: *Assembler) Expr_Error!?i32 {
    const snapshot = self.lexer.snapshot();
    self.lexer.skip_linespace();
    if (self.lexer.kind == .identifier) {
        const context = self.lexer.offset;
        const name = self.lexer.span();
        self.lexer.consume();

        if (self.symbols.get(.{
            .program = self.current_program(),
            .name = name,
        })) |val| return val;

        if (self.symbols.get(.{
            .program = 0,
            .name = name,
        })) |val| return val;

        try self.diag_simple_at(.unresolvable_symbol, context);
        self.found_unresolvable_symbol = true;
        return error.UndefinedSymbol;
    }
    self.lexer.reset(snapshot);
    return null;
}

fn define_symbol(self: *Assembler, name: []const u8, val: i32, public: bool) Error!void {
    const key: Program_Symbol = .{
        .program = self.current_program(),
        .name = name,
    };
    const gop = try self.symbols.getOrPut(self.gpa, key);
    if (!gop.found_existing) {
        gop.key_ptr.* = key;
    }
    gop.value_ptr.* = val;
    if (public) {
        try self.public_symbols.append(self.gpa, gop.index);
    }
}

fn add_instruction(self: *Assembler, insn: Instruction, begin: u32, end: u32) Error!void {
    const pi = self.current_program();
    if (pi == 0) {
        try self.diag_simple_range(.instruction_outside_program, begin, end);
    } else {
        try self.instructions.ensureUnusedCapacity(self.gpa, 1);
        try self.instruction_source.ensureUnusedCapacity(self.gpa, 1);
        self.instructions.appendAssumeCapacity(insn);
        self.instruction_source.appendAssumeCapacity(self.lexer.source[begin..end]);
        self.programs.items(.program)[self.current_program()].len += 1;
    }
}

inline fn diag(self: *Assembler, comptime kind: Diagnostic.Kind, param: i32) Error!void {
    kind.ensure_num_params(1);
    try self.diag_full_range_unchecked(kind, param, 0, self.lexer.offset, self.lexer.offset + self.lexer.len);
}

inline fn diag_at(self: *Assembler, comptime kind: Diagnostic.Kind, param: i32, begin_offset: u32) Error!void {
    kind.ensure_num_params(1);
    try self.diag_full_at_unchecked(kind, param, 0, begin_offset);
}

inline fn diag_range(self: *Assembler, comptime kind: Diagnostic.Kind, param: i32, begin_offset: u32, end_offset: u32) Error!void {
    kind.ensure_num_params(1);
    try self.diag_full_range_unchecked(kind, param, 0, begin_offset, end_offset);
}

inline fn diag_simple(self: *Assembler, comptime kind: Diagnostic.Kind) Error!void {
    kind.ensure_num_params(0);
    try self.diag_full_range_unchecked(kind, 0, 0, self.lexer.offset, self.lexer.offset + self.lexer.len);
}

inline fn diag_simple_at(self: *Assembler, comptime kind: Diagnostic.Kind, begin_offset: u32) Error!void {
    kind.ensure_num_params(0);
    try self.diag_full_at_unchecked(kind, 0, 0, begin_offset);
}

inline fn diag_simple_range(self: *Assembler, comptime kind: Diagnostic.Kind, begin_offset: u32, end_offset: u32) Error!void {
    kind.ensure_num_params(0);
    try self.diag_full_range_unchecked(kind, 0, 0, begin_offset, end_offset);
}

inline fn diag_full(self: *Assembler, comptime kind: Diagnostic.Kind, param1: i32, param2: i16) Error!void {
    kind.ensure_num_params(2);
    try self.diag_full_range_unchecked(kind, param1, param2, self.lexer.offset, self.lexer.offset + self.lexer.len);
}

inline fn diag_full_at(self: *Assembler, comptime kind: Diagnostic.Kind, param1: i32, param2: i16, begin_offset: u32) Error!void {
    kind.ensure_num_params(2);
    self.diag_full_at_unchecked(kind, param1, param2, begin_offset);
}

inline fn diag_full_range(self: *Assembler, comptime kind: Diagnostic.Kind, param1: i32, param2: i16, begin_offset: u32, end_offset: u32) Error!void {
    kind.ensure_num_params(2);
    try self.diag_full_range_unchecked(kind, param1, param2, begin_offset, end_offset);
}

fn diag_full_at_unchecked(self: *Assembler, kind: Diagnostic.Kind, param1: i32, param2: i16, begin_offset: u32) Error!void {
    if (!self.lexer.error_reported) {
        self.lexer.error_reported = true;
        var lexer: Lexer = .init(self.lexer.source);
        lexer.reset(.{
            .offset = begin_offset,
            .error_reported = false,
        });
        try self.diagnostics.append(self.gpa, .{
            .kind = kind,
            .source_offset = begin_offset,
            .source_len = lexer.len,
            .param1 = param1,
            .param2 = param2,
        });
    }
}

fn diag_full_range_unchecked(self: *Assembler, kind: Diagnostic.Kind, param1: i32, param2: i16, begin_offset: u32, end_offset: u32) Error!void {
    if (!self.lexer.error_reported) {
        self.lexer.error_reported = true;
        try self.diagnostics.append(self.gpa, .{
            .kind = kind,
            .source_offset = begin_offset,
            .source_len = end_offset - begin_offset,
            .param1 = param1,
            .param2 = param2,
        });
    }
}

fn diag_program(self: *Assembler, program_index: usize, comptime kind: Diagnostic.Kind, param1: i32, param2: i16) Error!void {
    kind.ensure_num_params(2);

    const source_offset = self.programs.items(.source_offset)[program_index];

    var lexer: Lexer = .init(self.lexer.source);
    lexer.reset(.{
        .offset = source_offset,
        .error_reported = false,
    });
    _ = lexer.try_directive("program") and lexer.try_token(.identifier);
    const source_end_offset = lexer.offset;

    try self.diagnostics.append(self.gpa, .{
        .kind = kind,
        .source_offset = source_offset,
        .source_len = source_end_offset - source_offset,
        .param1 = param1,
        .param2 = param2,
    });
}

const Program_Symbol = struct {
    program: usize, // 0 == global
    name: []const u8,

    pub const Hash_Context = struct {
        pub fn hash(_: Hash_Context, key: Program_Symbol) u32 {
            var h = std.hash.Wyhash.init(0);
            h.update(std.mem.asBytes(&key.program));
            h.update(key.name);
            return @truncate(h.final());
        }
        pub fn eql(_: Hash_Context, a: Program_Symbol, b: Program_Symbol, idx: usize) bool {
            _ = idx;
            return a.program == b.program and std.mem.eql(u8, a.name, b.name);
        }
    };
};

const Program_Data = struct {
    program: Program,

    /// Start of program in Assembler.instructions.items.
    /// N.B. Program.origin indicates the final location after relocation, which may be different.
    instruction_offset: u32,

    /// Start of the .program directive
    source_offset: u32,

    flags: std.EnumSet(Flags) = .empty,

    pub const Flags = enum {
        pio_version_set,
        pio_version_set_implicitly,
        set_set,
        side_set_set,
        wrap_target_set,
        wrap_source_set,
        fifo_mode_set,
        fifo_mode_set_implicitly,
        status_mode_set,
        clock_div_set,
        in_config_set,
        out_config_set,
    };
};

const FIFO_Mode_Pioasm = enum {
    txrx,
    tx,
    rx,
    txput,
    txget,
    putget,
    getput,

    pub fn to_mode(self: FIFO_Mode_Pioasm) pio.FIFO_Mode {
        return switch (self) {
            .txrx => .tx4_rx4,
            .tx => .tx8,
            .rx => .rx8,
            .txput => .tx4_put4,
            .txget => .tx4_get4,
            .putget, .getput => .tx4_getput4,
        };
    }
};

pub const Mnemonic = enum {
    nop,
    jmp,
    wait,
    in,
    out,
    push,
    pull,
    put,
    get,
    mov,
    irq,
    set,
};

pub const IRQ_Index_Mode_Mnemonic = enum {
    rel,
    prev,
    next,

    pub fn to_mode(self: IRQ_Index_Mode_Mnemonic) Instruction.IRQ_Index_Mode {
        return switch (self) {
            .rel => .relative_same_pio,
            .prev => .absolute_prev_pio,
            .next => .absolute_next_pio,
        };
    }
};

const Assembler = @This();

const Lexer = @import("Lexer.zig");
const Constant = @import("Constant.zig");
const Program = @import("Program.zig");
const Instruction = @import("instruction.zig").Instruction;
const Diagnostic = @import("Diagnostic.zig");
const pio = @import("rp_common").pio;
const std = @import("std");
