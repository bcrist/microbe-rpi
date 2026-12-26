test "addition" {
    try pioz_comparison("addition.pio", &.{"addition"});
}
test "apa102" {
    try pioz_comparison("apa102.pio", &.{ "apa102_mini", "apa102_rgb555" });
}
test "blink" {
    try pioz_comparison("blink.pio", &.{"blink"});
}
test "clocked_input" {
    try pioz_comparison("clocked_input.pio", &.{"clocked_input"});
}
test "differential_manchester" {
    try pioz_comparison("differential_manchester.pio", &.{ "differential_manchester_tx", "differential_manchester_rx" });
}
test "hello" {
    try pioz_comparison("hello.pio", &.{"hello"});
}
test "hub75" {
    try pioz_comparison("hub75.pio", &.{ "hub75_row", "hub75_data_rgb888" });
}
test "i2c" {
    try pioz_comparison("i2c.pio", &.{ "i2c", "set_scl_sda" });
}
test "irq" {
    try pioz_comparison("irq.pio", &.{"irq"});
}
test "manchester_encoding" {
    try pioz_comparison("manchester_encoding.pio", &.{ "manchester_tx", "manchester_rx" });
}
test "movrx" {
    try pioz_comparison("movrx.pio", &.{"movrx"});
}
test "nec_carrier_burst" {
    try pioz_comparison("nec_carrier_burst.pio", &.{"nec_carrier_burst"});
}
test "nec_carrier_control" {
    try pioz_comparison("nec_carrier_control.pio", &.{"nec_carrier_control"});
}
test "nec_receive" {
    try pioz_comparison("nec_receive.pio", &.{"nec_receive"});
}
test "pio_serialiser" {
    try pioz_comparison("pio_serialiser.pio", &.{"pio_serialiser"});
}
test "pwm" {
    try pioz_comparison("pwm.pio", &.{"pwm"});
}
test "quadrature_encoder" {
    try pioz_comparison("quadrature_encoder.pio", &.{"quadrature_encoder"});
}
test "resistor_dac" {
    try pioz_comparison("resistor_dac.pio", &.{"resistor_dac_5bit"});
}
test "spi" {
    try pioz_comparison("spi.pio", &.{ "spi_cpha0", "spi_cpha1", "spi_cpha0_cs", "spi_cpha1_cs" });
}
test "squarewave" {
    try pioz_comparison("squarewave.pio", &.{"squarewave"});
}
test "squarewave_fast" {
    try pioz_comparison("squarewave_fast.pio", &.{"squarewave_fast"});
}
test "squarewave_wrap" {
    try pioz_comparison("squarewave_wrap.pio", &.{"squarewave_wrap"});
}
test "st7789_lcd" {
    try pioz_comparison("st7789_lcd.pio", &.{"st7789_lcd"});
}
test "uart_rx" {
    try pioz_comparison("uart_rx.pio", &.{ "uart_rx_mini", "uart_rx" });
}
test "uart_tx" {
    try pioz_comparison("uart_tx.pio", &.{"uart_tx"});
}
test "ws2812" {
    try pioz_comparison("ws2812.pio", &.{ "ws2812", "ws2812_parallel" });
}

test "errors" {
    try pioz_diag("overlapping_programs.pio", .{ .allow_exec = true });
    try pioz_diag("insufficient_memory.pio", .{ .allow_exec = true });
    try pioz_diag("bad_syntax.pio", .{ .allow_exec = true });
    try pioz_diag("no_exec.pio", .{ .allow_exec = false });
}

fn pioz_diag(comptime path: []const u8, options: pioz.Assembler.Options) !void {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();

    try @import("console").init(std.testing.io);
    defer @import("console").deinit(std.testing.io);

    const source = @embedFile(root_path ++ path);
    const results = try pioz.assemble(std.testing.allocator, arena.allocator(), source, options);

    try std.testing.expect(results.diagnostics.len > 0);

    var serialized_diagnostics: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer serialized_diagnostics.deinit();

    try pioz.Diagnostic.format_all(std.testing.allocator, results.diagnostics, source, .{ .writer = &serialized_diagnostics.writer, .mode = .no_color });

    errdefer {
        var buf: [64]u8 = undefined;
        const stderr = std.debug.lockStderr(&buf);
        defer std.debug.unlockStderr();
        stderr.terminal().writer.writeAll("\n") catch {};
        pioz.Diagnostic.format_all(std.testing.allocator, results.diagnostics, source, stderr.terminal()) catch {};
    }

    const expected = try strip_cr(arena.allocator(), @embedFile(root_path ++ path ++ ".stderr"));
    try std.testing.expectEqualStrings(expected, serialized_diagnostics.written());
}

fn strip_cr(arena: std.mem.Allocator, in: []const u8) ![]const u8 {
    if (std.mem.findScalar(u8, in, '\r') == null) return in;

    var writer: std.Io.Writer.Allocating = .init(arena);
    try writer.ensureUnusedCapacity(in.len);

    var start: usize = 0;
    while (start < in.len) {
        const end = std.mem.findScalarPos(u8, in, start, '\r') orelse in.len;
        writer.writer.writeAll(in[start..end]) catch unreachable;
        start = end + 1;
    }
    return writer.written();
}

fn pioz_comparison(comptime path: []const u8, comptime program_names: []const []const u8) !void {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();

    try @import("console").init(std.testing.io);
    defer @import("console").deinit(std.testing.io);

    const source = @embedFile(root_path ++ path);
    const results = try pioz.assemble(std.testing.allocator, arena.allocator(), source, .{
        .allow_exec = true,
    });

    if (results.diagnostics.len > 0) {
        var buf: [64]u8 = undefined;
        const stderr = std.debug.lockStderr(&buf);
        defer std.debug.unlockStderr();
        try pioz.Diagnostic.format_all(std.testing.allocator, results.diagnostics, source, stderr.terminal());
    }
    try std.testing.expectEqual(0, results.diagnostics.len);
    try std.testing.expectEqual(program_names.len, results.programs.len);

    inline for (program_names) |program_name| {
        errdefer std.debug.print("for program {s}\n", .{program_name});
        const expected_insns = @field(c, program_name ++ "_program_instructions");
        for (results.programs) |program| {
            if (std.mem.eql(u8, program.name, program_name)) {
                errdefer std.debug.print("at program origin {d}\n", .{program.origin});
                const program_insns = results.instructions[program.origin..][0..program.len];
                for (0.., program_insns, expected_insns) |addr, actual, expected| {
                    errdefer std.debug.print("at address {d}\n", .{addr});

                    const expected_insn: pioz.Instruction = @bitCast(expected);
                    var actual_insn: pioz.Instruction = @bitCast(actual);

                    if (actual_insn.opcode == .jmp and program.origin > 0) {
                        actual_insn.details.jmp.addr -= program.origin;
                    }
                    const final_actual: u16 = @bitCast(actual_insn);

                    errdefer {
                        std.debug.print("expected op {t}, found {t}\n", .{
                            expected_insn.opcode,
                            actual_insn.opcode,
                        });
                        std.debug.print("expected details ", .{});
                        dump_insn_details(expected_insn);
                        std.debug.print("\nfound details ", .{});
                        dump_insn_details(actual_insn);
                        std.debug.print("\nexpected delay and side set 0b{b:0>5}, found 0b{b:0>5}\n", .{
                            expected_insn.delay_and_side_set,
                            actual_insn.delay_and_side_set,
                        });
                    }

                    try std.testing.expectEqual(expected, final_actual);
                }
                break;
            }
        } else {
            std.log.debug("Program '{s}' not found in {s}", .{ program_name, path });
            return error.TestProgramNotFound;
        }
    }
}

fn dump_insn_details(insn: pioz.Instruction) void {
    switch (insn.opcode) {
        .jmp => std.debug.print("{any}", .{insn.details.jmp}),
        .wait => {
            if (insn.details.wait_irq._reserved5 == 2) {
                std.debug.print("wait_irq={any}", .{insn.details.wait_irq});
            } else {
                std.debug.print("{any}", .{insn.details.wait});
            }
        },
        .in => std.debug.print("{any}", .{insn.details.in}),
        .out => std.debug.print("{any}", .{insn.details.out}),
        .push_pull_put_get => {
            if (insn.details.push_pull_put_get.is_put_get) {
                if (insn.details.push_pull_put_get.is_pull_get) {
                    std.debug.print("get={any}", .{insn.details.get});
                } else {
                    std.debug.print("put={any}", .{insn.details.put});
                }
            } else {
                if (insn.details.push_pull_put_get.is_pull_get) {
                    std.debug.print("pull={any}", .{insn.details.pull});
                } else {
                    std.debug.print("push={any}", .{insn.details.push});
                }
            }
        },
        .mov => std.debug.print("{any}", .{insn.details.mov}),
        .irq => std.debug.print("{any}", .{insn.details.irq}),
        .set => std.debug.print("{any}", .{insn.details.set}),
    }
}

const root_path = "pioz/";
const c = @import("c_header");
const pioz = @import("pioz");
const std = @import("std");
