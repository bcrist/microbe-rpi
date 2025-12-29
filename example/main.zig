// pub var spi: chip.spi.Controller(.{
//     .format = .spi_mode_0,
//     .bit_rate = 1_000_000,
//     .sck = .GPIO10,
//     .tx = .GPIO11,
//     .rx = .GPIO12,
//     .cs = .GPIO9,
// }) = undefined;

// const Test_PWM = chip.PWM(.{
//     .output = .GPIO20,
//     .clock = .{ .frequency = .init_hz(391) },
//     .max_count = 999,
// });

const TestBus = microbe.bus.Bus(&.{ .GPIO4, .GPIO5, .GPIO6, .GPIO14, .GPIO15 }, .{ .name = "Test", .gpio_config = .{} });

var debug_uart_writer_buf: [256]u8 = undefined;

pub fn main() void {
    debug_uart = .init(&.{}, &debug_uart_writer_buf);
    debug_uart.start();

    // spi = @TypeOf(spi).init();
    // spi.start();

    // Test_PWM.init();
    // Test_PWM.set_threshold(128);
    // Test_PWM.start();

    TestBus.init();
    TestBus.modify_inline(7);
    TestBus.modify_inline(17);
    TestBus.modify_inline(7);

    usb.init();

    // try spi.writer().writeAll("ABC");
    // var result: [3]u8 = undefined;
    // _ = try spi.reader().readAll(&result);

    while (true) {
        usb.update();
        debug_uart.update();

        asdf();

        // if (debug_uart.can_read()) {
        //     writer.writeByte(':') catch unreachable;

        //     while (debug_uart.can_read()) {
        //         const b = reader.readByte() catch |err| {
        //             const s = switch (err) {
        //                 error.Overrun => "!ORE!",
        //                 error.Framing_Error => "!FE!",
        //                 error.Parity_Error => "!PE!",
        //                 error.Break_Interrupt => "!BRK!",
        //                 error.EndOfStream => unreachable,
        //             };
        //             writer.writeAll(s) catch unreachable;
        //             continue;
        //         };

        //         switch (b) {
        //             ' '...'[', ']'...'~' => writer.writeByte(b) catch unreachable,
        //             else => writer.print("\\x{x}", .{ b }) catch unreachable,
        //         }
        //     }

        //     writer.writeAll("\r\n") catch unreachable;

        //     microbe.Tick.delay(.{ .seconds = 2 });
        // }
    }
}

fn asdf() void {
    std.debug.dumpCurrentStackTrace(.{});
}

pub const clocks: chip.clocks.Config = .{
    .xosc = .{},
    .sys_pll = .{ .frequency = .init_mhz(100) },
    .usb_pll = .{ .frequency = .init_mhz(48) },
    .usb = .{ .frequency = .init_mhz(48) },
    .uart_spi = .{},
};

pub const handlers = struct {
    pub const SysTick = chip.timing.handle_tick_interrupt;
};

pub const Debug_UART = chip.UART(.{
    .baud_rate = 9600,
    .tx = .GPIO0,
    .rx = null,
    // .rx = .GPIO1,
});
pub var debug_uart: Debug_UART = undefined;

pub const std_options: std.Options = .{
    .logFn = microbe.default_log,
    .page_size_min = 64,
    .page_size_max = 64,
};

pub const debug_writer = &debug_uart.writer;

pub fn set_debug_writer_mode(mode: microbe.IO_Overflow_Mode) microbe.IO_Overflow_Mode {
    return debug_uart.set_writer_mode(mode);
}

pub const panic = microbe.default_panic;

pub const debug = chip.debug;
pub const std_options_debug_io = chip.std_options_debug_io;
pub const std_options_debug_threaded_io = chip.std_options_debug_threaded_io;

comptime {
    chip.init_exports();
}

const usb = @import("usb.zig");
const chip = @import("chip");
const microbe = @import("microbe");
const std = @import("std");
