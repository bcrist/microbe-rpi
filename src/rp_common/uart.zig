pub const Data_Bits = reg_types.uart.Data_Bits;
pub const Parity = reg_types.uart.Parity;
pub const Stop_Bits = reg_types.uart.Stop_Bits;

pub const Config = struct {
    name: [:0]const u8 = "UART",
    clocks: clocks.Parsed_Config = clocks.get_config(),
    baud_rate: comptime_int,
    data_bits: Data_Bits = .eight,
    parity: Parity = .none,
    stop_bits: Stop_Bits = .one,
    tx: ?Pad_ID,
    rx: ?Pad_ID,
    cts: ?Pad_ID = null,
    rts: ?Pad_ID = null,
};

pub fn UART(comptime config: Config) type {
    return comptime blk: {
        var want_uart0 = false;
        var want_uart1 = false;

        var pads: []const Pad_ID = &.{};
        var output_pads: []const Pad_ID = &.{};
        var input_pads: []const Pad_ID = &.{};

        if (config.tx) |tx| {
            switch (tx) {
                .GPIO0, .GPIO12, .GPIO16, .GPIO28 => want_uart0 = true,
                .GPIO4, .GPIO8, .GPIO20, .GPIO24 => want_uart1 = true,
                else => @compileError("Invalid TX pad ID"),
            }
            pads = pads ++ [_]Pad_ID{tx};
            output_pads = output_pads ++ [_]Pad_ID{tx};

            if (config.cts) |cts| {
                switch (cts) {
                    .GPIO2, .GPIO14, .GPIO18 => want_uart0 = true,
                    .GPIO6, .GPIO10, .GPIO22, .GPIO26 => want_uart1 = true,
                    else => @compileError("Invalid CTS pad ID"),
                }
                if (want_uart0 and want_uart1) {
                    @compileError("CTS and TX pads must be associated with the same UART interface");
                }
                pads = pads ++ [_]Pad_ID{cts};
                input_pads = input_pads ++ [_]Pad_ID{cts};
            }
        }

        if (config.rx) |rx| {
            switch (rx) {
                .GPIO1, .GPIO13, .GPIO17, .GPIO29 => want_uart0 = true,
                .GPIO5, .GPIO9, .GPIO21, .GPIO25 => want_uart1 = true,
                else => @compileError("Invalid RX pad ID"),
            }
            if (want_uart0 and want_uart1) {
                @compileError("TX and RX pads must be associated with the same UART interface");
            }
            pads = pads ++ [_]Pad_ID{rx};
            input_pads = input_pads ++ [_]Pad_ID{rx};

            if (config.rts) |rts| {
                switch (rts) {
                    .GPIO3, .GPIO15, .GPIO19 => want_uart0 = true,
                    .GPIO7, .GPIO11, .GPIO23, .GPIO27 => want_uart1 = true,
                    else => @compileError("Invalid RTS pad ID"),
                }
                if (want_uart0 and want_uart1) {
                    @compileError("RX and RTS pads must be associated with the same UART interface");
                }
                pads = pads ++ [_]Pad_ID{rts};
                output_pads = output_pads ++ [_]Pad_ID{rts};
            }
        }

        if (!want_uart0 and !want_uart1) {
            @compileError("UART without TX or RX is useless!");
        }

        if (config.clocks.uart_spi.frequency == .dc) {
            @compileError("UART clock not configured!");
        }

        if (config.baud_rate == 0) {
            @compileError("Baud rate too low!");
        }

        const sys_clk = config.clocks.sys.frequency;
        const uart_clk = config.clocks.uart_spi.frequency;
        if (uart_clk.hz() * 3 > sys_clk.hz() * 5) {
            @compileError(std.fmt.comptimePrint("System clock must be at least {} for UART clock of {}", .{
                uart_clk.mul_div(3, 5),
                uart_clk,
            }));
        }

        var divisor_64ths = uart_clk.mul_div_freq(4, .init_hz(config.baud_rate));
        if (divisor_64ths < 0x40) divisor_64ths = 0x40;
        if (divisor_64ths > 0x3FFFC0) divisor_64ths = 0x3FFFC0;
        const actual_baud_rate = uart_clk.mul_div(4, divisor_64ths).hz();
        if (actual_baud_rate != config.baud_rate) {
            @compileError(std.fmt.comptimePrint("Cannot achieve baud rate {}; closest possible is {}", .{
                config.baud_rate,
                actual_baud_rate,
            }));
        }

        const div_int: u16 = @intCast(divisor_64ths >> 6);
        const div_frac: u6 = @truncate(divisor_64ths);

        const periph: *volatile reg_types.uart.UART = if (want_uart0) peripherals.UART0 else peripherals.UART1;

        break :blk struct {
            const Self = @This();

            writer: if (config.tx == null) void else std.Io.Writer,
            reader: if (config.rx == null) void else std.Io.Reader,
            write_error: if (config.tx == null) void else ?Write_Error,
            read_error: if (config.rx == null) void else ?Read_Error,
            pending_read_errors: Read_Error_Bitmap,

            const Write_Error = error{WouldBlock};

            const Read_Error = if (config.parity == .none) Read_Error_Base else (Read_Error_Base || error{Parity_Error});
            const Read_Error_Base = error{
                Overrun,
                BreakInterrupt,
                FramingError,
                WouldBlock,
            };

            pub fn init(reader_buf: []u8, writer_buf: []u8) Self {
                { // ensure nothing we need is still in reset:
                    comptime var ensure: reg_types.sys.Reset_Bitmap = .{};
                    ensure.pads_bank0 = true;
                    ensure.io_bank0 = true;
                    resets.ensure_not_in_reset(ensure);
                }
                {
                    if (want_uart0) resets.reset(.uart0);
                    if (want_uart1) resets.reset(.uart1);
                }

                if (config.tx) |tx| {
                    validation.pads.reserve(tx, config.name ++ ".TX");
                    if (config.cts) |cts| {
                        validation.pads.reserve(cts, config.name ++ ".CTS");
                    }
                }
                if (config.rx) |rx| {
                    validation.pads.reserve(rx, config.name ++ ".RX");
                    if (config.rts) |rts| {
                        validation.pads.reserve(rts, config.name ++ ".RTS");
                    }
                }

                periph.control.modify(.{ .enabled = false });

                gpio.set_function_all(pads, .uart);
                gpio.configure(output_pads, .{
                    .speed = .slow,
                    .strength = .@"4mA",
                    .output_disabled = false,
                });
                gpio.configure(input_pads, .{
                    .hysteresis = false,
                    .maintenance = .pull_up,
                    .input_enabled = true,
                });

                periph.baud_rate_int.write(.{
                    .div = div_int,
                });
                periph.baud_rate_frac.write(.{
                    .div_64ths = div_frac,
                });
                periph.line_control.write(.{
                    .parity = config.parity,
                    .stop_bits = config.stop_bits,
                    .data_bits = config.data_bits,
                    .fifos_enabled = true,
                });

                periph.control.write(.{
                    .tx_enabled = config.tx != null,
                    .rx_enabled = config.rx != null,
                    .rx_fifo_controls_rts = config.rts != null,
                    .cts_controls_tx = config.cts != null,
                });

                // periph.fifo_interrupt_threshold.write(.{
                //     .tx = .at_most_one_half_full,
                //     .rx = .at_least_one_half_full,
                // });

                return .{
                    .writer = if (config.tx == null) {} else .{
                        .vtable = &writer_vtable_blocking,
                        .buffer = writer_buf,
                        .end = 0,
                    },
                    .reader = if (config.rx == null) {} else .{
                        .vtable = &reader_vtable_blocking,
                        .buffer = reader_buf,
                        .seek = 0,
                        .end = 0,
                    },
                    .write_error = null,
                    .read_error = if (config.rx == null) {} else null,
                    .pending_read_errors = .{},
                };
            }

            pub fn start(self: *Self) void {
                _ = self;
                periph.control.modify(.{ .enabled = true });
            }

            pub fn stop(self: *Self) void {
                _ = self;
                if (config.tx != null) {
                    while (periph.flags.read().tx_in_progress) {}
                }
                periph.control.modify(.{ .enabled = false });
            }

            pub fn deinit(self: *Self) void {
                _ = self;

                periph.control.write(.{});

                gpio.set_function_all(pads, .disable);

                if (config.tx) |tx| {
                    validation.pads.release(tx, config.name ++ ".TX");
                    if (config.cts) |cts| {
                        validation.pads.release(cts, config.name ++ ".CTS");
                    }
                }
                if (config.rx) |rx| {
                    validation.pads.release(rx, config.name ++ ".RX");
                    if (config.rts) |rts| {
                        validation.pads.release(rts, config.name ++ ".RTS");
                    }
                }

                if (want_uart0) resets.hold_in_reset(.uart0);
                if (want_uart1) resets.hold_in_reset(.uart1);
            }

            pub fn set_reader_mode(self: *Self, mode: microbe.IO_Overflow_Mode) microbe.IO_Overflow_Mode {
                const prev: microbe.IO_Overflow_Mode = if (self.reader.vtable == &reader_vtable_blocking) .block else if (self.reader.vtable == &reader_vtable_nonblocking) .truncate else .err;
                self.reader.vtable = switch (mode) {
                    .block => &reader_vtable_blocking,
                    .err => &reader_vtable_erroring,
                    .truncate => &reader_vtable_nonblocking,
                };
                return prev;
            }

            pub fn set_writer_mode(self: *Self, mode: microbe.IO_Overflow_Mode) microbe.IO_Overflow_Mode {
                const prev: microbe.IO_Overflow_Mode = if (self.writer.vtable == &writer_vtable_blocking) .block else if (self.writer.vtable == &writer_vtable_nonblocking) .truncate else .err;
                self.writer.vtable = switch (mode) {
                    .block => &writer_vtable_blocking,
                    .err => &writer_vtable_erroring,
                    .truncate => &writer_vtable_nonblocking,
                };
                return prev;
            }

            // Call this from your main loop to ensure reader/writer buffers are filled/drained as quickly as possible
            pub fn update(self: *Self) void {
                var flags = periph.flags.read();
                if (config.tx != null) {
                    if (self.writer.end > 0 and flags.tx_fifo_empty) {
                        var bytes_written: usize = 0;
                        for (self.writer.buffered()) |byte| {
                            flags = periph.flags.read();
                            if (flags.tx_fifo_full) break;
                            periph.data.write(.{ .data = byte });
                            bytes_written += 1;
                        }
                        const end = self.writer.end;
                        if (bytes_written < end) {
                            @memmove(self.writer.buffer[0 .. end - bytes_written], self.writer.buffer[bytes_written..end]);
                            self.writer.end = end - bytes_written;
                        } else {
                            self.writer.end = 0;
                        }
                    }
                }

                if (config.rx != null) {
                    const reader_buf_len = self.reader.buffer.len;
                    if (self.reader.bufferedLen() < reader_buf_len and !flags.rx_fifo_empty and self.pending_read_errors == Read_Error_Bitmap{}) {
                        if (self.reader.end == reader_buf_len and self.reader.seek > reader_buf_len / 2) {
                            const buffered = self.reader.buffered();
                            @memmove(self.reader.buffer[0..buffered.len], buffered);
                            self.reader.seek = 0;
                            self.reader.end = buffered.len;
                        }

                        var end = self.reader.end;
                        while (end < reader_buf_len and !flags.rx_fifo_empty) {
                            const item = periph.data.read();
                            if (item.errors.framing_error or item.errors.break_error or item.errors.parity_error) {
                                self.pending_read_errors = item.errors;
                                break;
                            }

                            self.reader.buffer[end] = item.data;
                            end += 1;

                            if (item.errors.overrun) {
                                self.pending_read_errors = item.errors;
                                break;
                            }

                            flags = periph.flags.read();
                        }
                        self.reader.end = end;
                    }
                }
            }

            fn check_pending_read_error(self: *Self) error{ReadFailed}!void {
                const pending_errors = self.pending_read_errors;
                if (pending_errors != Read_Error_Bitmap{}) {
                    if (pending_errors.framing_error) {
                        self.read_error = error.FramingError;
                        self.pending_read_errors.framing_error = false;
                        return error.ReadFailed;
                    } else if (config.parity != .none and pending_errors.parity_error) {
                        self.read_error = error.Parity_Error;
                        self.pending_read_errors.parity_error = false;
                        return error.ReadFailed;
                    } else if (pending_errors.break_error) {
                        self.read_error = error.BreakInterrupt;
                        self.pending_read_errors.break_error = false;
                        return error.ReadFailed;
                    } else if (pending_errors.overrun) {
                        self.read_error = error.Overrun;
                        self.pending_read_errors.overrun = false;
                        return error.ReadFailed;
                    }
                }
            }

            fn stream_some(self: *Self, w: *std.Io.Writer, limit: std.Io.Limit) std.Io.Reader.StreamError!usize {
                var item = periph.data.read();
                if (item.errors != Read_Error_Bitmap{}) {
                    self.pending_read_errors = item.errors;
                    if (item.errors.framing_error or item.errors.parity_error or item.errors.break_error) {
                        try check_pending_read_error();
                        unreachable; // check_pending_read_error() is guaranteed to return an error
                    }
                    std.debug.assert(item.errors.overrun);
                    try w.writeByte(item.data);
                    return 1;
                }

                try w.writeByte(item.data);
                var bytes_written: usize = 1;
                var remaining = limit;

                while (w.end < w.buffer.len and !periph.flags.read().rx_fifo_empty and remaining.subtract(1) != null) {
                    item = periph.data.read();
                    if (item.errors.framing_error or item.errors.break_error or item.errors.parity_error) {
                        self.pending_read_errors = item.errors;
                        break;
                    }
                    w.writeByte(item.data) catch unreachable;
                    bytes_written += 1;

                    if (item.errors.overrun) {
                        self.pending_read_errors = item.errors;
                        break;
                    }
                }

                return bytes_written;
            }

            const reader_vtable_blocking: std.Io.Reader.VTable = .{
                .stream = &stream_blocking,
            };
            fn stream_blocking(r: *std.Io.Reader, w: *std.Io.Writer, limit: std.Io.Limit) std.Io.Reader.StreamError!usize {
                const self: *Self = @alignCast(@fieldParentPtr("reader", r));
                try self.check_pending_read_error();
                const remaining = limit.subtract(1) orelse return 0;
                while (periph.flags.read().rx_fifo_empty) {}
                return self.stream_some(w, remaining);
            }

            const reader_vtable_erroring: std.Io.Reader.VTable = .{
                .stream = &stream_erroring,
            };
            fn stream_erroring(r: *std.Io.Reader, w: *std.Io.Writer, limit: std.Io.Limit) std.Io.Reader.StreamError!usize {
                const self: *Self = @alignCast(@fieldParentPtr("reader", r));
                try self.check_pending_read_error();
                const remaining = limit.subtract(1) orelse return 0;
                if (periph.flags.read().rx_fifo_empty) {
                    self.read_error = error.WouldBlock;
                    return error.ReadFailed;
                }
                return self.stream_some(w, remaining);
            }

            const reader_vtable_nonblocking: std.Io.Reader.VTable = .{
                .stream = &stream_nonblocking,
            };
            fn stream_nonblocking(r: *std.Io.Reader, w: *std.Io.Writer, limit: std.Io.Limit) std.Io.Reader.StreamError!usize {
                const self: *Self = @alignCast(@fieldParentPtr("reader", r));
                try self.check_pending_read_error();
                const remaining = limit.subtract(1) orelse return 0;
                if (periph.flags.read().rx_fifo_empty) return error.EndOfStream;
                return self.stream_some(w, remaining);
            }

            const writer_vtable_blocking: std.Io.Writer.VTable = .{
                .drain = &drain_blocking,
            };
            fn drain_blocking(w: *std.Io.Writer, data: []const []const u8, splat: usize) std.Io.Writer.Error!usize {
                for (w.buffered()) |byte| {
                    while (periph.flags.read().tx_fifo_full) {}
                    periph.data.write(.{ .data = byte });
                }
                w.end = 0;

                var bytes_written: usize = 0;

                for (data[0 .. data.len - 1]) |buf| {
                    for (buf) |byte| {
                        while (periph.flags.read().tx_fifo_full) {}
                        periph.data.write(.{ .data = byte });
                    }
                    bytes_written += buf.len;
                }

                const splat_pattern = data[data.len - 1];
                for (0..splat) |_| {
                    for (splat_pattern) |byte| {
                        while (periph.flags.read().tx_fifo_full) {}
                        periph.data.write(.{ .data = byte });
                    }
                    bytes_written += splat_pattern.len;
                }

                return bytes_written;
            }

            const writer_vtable_erroring: std.Io.Writer.VTable = .{
                .drain = &drain_erroring,
            };
            fn drain_erroring(w: *std.Io.Writer, data: []const []const u8, splat: usize) std.Io.Writer.Error!usize {
                const self: *Self = @alignCast(@fieldParentPtr("writer", w));

                for (0.., w.buffered()) |bytes_written, byte| {
                    if (periph.flags.read().tx_fifo_full) {
                        @memmove(w.buffer[0 .. w.end - bytes_written], w.buffer[bytes_written..w.end]);
                        w.end -= bytes_written;
                        self.write_error = error.WouldBlock;
                        return error.WriteFailed;
                    }
                    periph.data.write(.{ .data = byte });
                }
                w.end = 0;

                var bytes_written: usize = 0;

                for (data[0 .. data.len - 1]) |buf| {
                    for (buf) |byte| {
                        while (periph.flags.read().tx_fifo_full) {}
                        periph.data.write(.{ .data = byte });
                    }
                    bytes_written += buf.len;
                }

                const splat_pattern = data[data.len - 1];
                for (0..splat) |_| {
                    for (splat_pattern) |byte| {
                        while (periph.flags.read().tx_fifo_full) {}
                        periph.data.write(.{ .data = byte });
                    }
                    bytes_written += splat_pattern.len;
                }

                return bytes_written;
            }

            const writer_vtable_nonblocking: std.Io.Writer.VTable = .{
                .drain = &drain_nonblocking,
            };
            fn drain_nonblocking(w: *std.Io.Writer, data: []const []const u8, splat: usize) std.Io.Writer.Error!usize {
                var done = periph.flags.read().tx_fifo_full;

                for (w.buffered()) |byte| {
                    if (done) break;
                    periph.data.write(.{ .data = byte });
                    done = periph.flags.read().tx_fifo_full;
                }
                w.end = 0;

                var bytes_written: usize = 0;

                for (data[0 .. data.len - 1]) |buf| {
                    for (buf) |byte| {
                        if (done) break;
                        periph.data.write(.{ .data = byte });
                        done = periph.flags.read().tx_fifo_full;
                    }
                    bytes_written += buf.len;
                }

                const splat_pattern = data[data.len - 1];
                for (0..splat) |_| {
                    for (splat_pattern) |byte| {
                        if (done) break;
                        periph.data.write(.{ .data = byte });
                        done = periph.flags.read().tx_fifo_full;
                    }
                    bytes_written += splat_pattern.len;
                }

                return bytes_written;
            }
        };
    };
}

const clocks = chip.clocks;
const resets = chip.resets;
const validation = chip.validation;
const peripherals = chip.peripherals;
const gpio = chip.gpio;
const Read_Error_Bitmap = reg_types.uart.Read_Error_Bitmap;
const reg_types = chip.reg_types;
const Pad_ID = chip.Pad_ID;
const chip = @import("chip");
const microbe = @import("microbe");
const std = @import("std");
