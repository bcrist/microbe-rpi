pub fn init_exports() void {
    _ = boot._boot3;
    @export(&boot.core0_vt, .{ .name = "_core0_vt", .section = ".core0_vt" });
    @export(&boot.core1_vt, .{ .name = "_core1_vt", .section = ".core1_vt" });
    _ = @import("rp2040/atomics.zig");
}

pub const reg_types = @import("rp2040/reg_types.zig");
pub const peripherals = @import("rp2040/peripherals.zig");

pub const boot = @import("rp2040/boot.zig");
pub const validation = @import("rp_common/validation.zig");

pub const interrupts = @import("rp_common/interrupts.zig");
pub const Interrupt = interrupts.Interrupt;
pub const Exception = interrupts.Exception;

pub const gpio = @import("rp2040/gpio.zig");
pub const dma = @import("rp2040/dma.zig");
pub const clocks = @import("rp2040/clocks.zig");
pub const timing = @import("rp2040/timing.zig");
pub const resets = @import("rp2040/resets.zig");
pub const pwm = @import("rp_common/pwm.zig");
pub const PWM = pwm.PWM;
pub const uart = @import("rp_common/uart.zig");
pub const UART = uart.UART;
// pub const spi = @import("rp_common/spi.zig");
pub const usb = @import("rp_common/usb.zig");

pub const base_name = "RP2040";
pub const core_name = "ARM Cortex-M0+";

pub const debug = @import("rp2040/debug.zig");

/// Expose this in your root module as std_options_debug_io
pub const std_options_debug_io = debug.debug_io;

pub const Pad_ID = enum(u8) {
    GPIO0 = 0, // pin 2
    GPIO1 = 1, // pin 3
    GPIO2 = 2, // pin 4
    GPIO3 = 3, // pin 5
    GPIO4 = 4, // pin 6
    GPIO5 = 5, // pin 7
    GPIO6 = 6, // pin 8
    GPIO7 = 7, // pin 9
    GPIO8 = 8, // pin 11
    GPIO9 = 9, // pin 12
    GPIO10 = 10, // pin 13
    GPIO11 = 11, // pin 14
    GPIO12 = 12, // pin 15
    GPIO13 = 13, // pin 16
    GPIO14 = 14, // pin 17
    GPIO15 = 15, // pin 18
    GPIO16 = 16, // pin 27
    GPIO17 = 17, // pin 28
    GPIO18 = 18, // pin 29
    GPIO19 = 19, // pin 30
    GPIO20 = 20, // pin 31
    GPIO21 = 21, // pin 32
    GPIO22 = 22, // pin 34
    GPIO23 = 23, // pin 35
    GPIO24 = 24, // pin 36
    GPIO25 = 25, // pin 37
    GPIO26 = 26, // pin 38
    GPIO27 = 27, // pin 39
    GPIO28 = 28, // pin 40
    GPIO29 = 29, // pin 41

    // SWD pins:
    SWCLK = 30, // pin 24
    SWDIO = 31, // pin 25

    // QSPI pins:
    SCLK = 32,
    SS = 33,
    SD0 = 34,
    SD1 = 35,
    SD2 = 36,
    SD3 = 37,
};

pub inline fn flush_instruction_cache() void {
    asm volatile ("isb");
}
pub inline fn instruction_fence() void {
    asm volatile ("dsb");
}
pub inline fn memory_fence() void {
    asm volatile ("dmb");
}

pub fn panic_hang() noreturn {
    if (interrupts.is_in_handler()) {
        asm volatile (
            \\ mov sp, %[sp]
            \\ push {%[psr]}
            \\ push {%[hang]}
            \\ push {%[hang]}
            \\ push {r0}
            \\ push {r0,r1,r2,r3}
            \\ bx %[return_to_thread]
            :
            : [sp] "r" (boot.get_initial_stack_pointer()),
              [psr] "r" (0x0100_0000),
              [hang] "r" (&microbe.hang),
              [return_to_thread] "r" (0xFFFFFFF9),
            : .{ .memory = true });
        unreachable;
    } else {
        microbe.hang();
    }
}

pub inline fn register_has_atomic(reg: *volatile u32, operation: microbe.Register_Atomic_Operation) bool {
    switch (operation) {
        .set_clear_bits, .exclusive => return false,
        .set_bits, .clear_bits, .toggle_bits => {
            const addr = @intFromPtr(reg);
            if ((addr & 0xFFFFF000) == 0x50100000) return false; // USB DPRAM
            if ((addr & 0xE0000000) == 0x40000000) return true; // APB & AHB peripherals
            if ((addr & 0xFF000000) == 0x18000000) return true; // SSI peripheral
            if ((addr & 0xFF000000) == 0x14000000) return true; // XIP control regs
            return false;
        },
    }
}

pub inline fn atomic_toggle_register_bits(comptime reg: *volatile u32, bits_to_toggle: u32) void {
    if (comptime !register_has_atomic(reg, .toggle_bits)) @compileError("unsupported");
    const ptr: *volatile u32 = @ptrFromInt(@intFromPtr(reg) | 0x1000);
    ptr.* = bits_to_toggle;
}

pub inline fn atomic_set_register_bits(comptime reg: *volatile u32, bits_to_set: u32) void {
    if (comptime !register_has_atomic(reg, .set_bits)) @compileError("unsupported");
    const ptr: *volatile u32 = @ptrFromInt(@intFromPtr(reg) | 0x2000);
    ptr.* = bits_to_set;
}

pub inline fn atomic_clear_register_bits(comptime reg: *volatile u32, bits_to_clear: u32) void {
    if (comptime !register_has_atomic(reg, .clear_bits)) @compileError("unsupported");
    const ptr: *volatile u32 = @ptrFromInt(@intFromPtr(reg) | 0x3000);
    ptr.* = bits_to_clear;
}

pub inline fn atomic_set_clear_register_bits(comptime reg: *volatile u32, bits_to_set: u32, bits_to_clear: u32) void {
    _ = reg;
    _ = bits_to_set;
    _ = bits_to_clear;
    @compileError("unsupported");
}

pub inline fn atomic_read_register_exclusive(comptime reg: *volatile u32) u32 {
    _ = reg;
    @compileError("unsupported");
}

pub inline fn atomic_read_register_exclusive_rt(reg: *volatile u32) u32 {
    _ = reg;
    @compileError("unsupported");
}

pub inline fn atomic_write_register_exclusive(comptime reg: *volatile u32, value: u32) void {
    _ = reg;
    _ = value;
    @compileError("unsupported");
}

pub inline fn atomic_write_register_exclusive_rt(reg: *volatile u32, value: u32) void {
    _ = reg;
    _ = value;
    @compileError("unsupported");
}

pub const ROM_Lookup = struct {
    func_table: *const anyopaque,
    data_table: *const anyopaque,
    lookup: *const fn (table: *const anyopaque, code: u32) callconv(.c) *anyopaque,

    pub fn init() ROM_Lookup {
        return .{
            .func_table = vector(0x14),
            .data_table = vector(0x16),
            .lookup = @ptrCast(@alignCast(vector(0x18))),
        };
    }

    fn vector(offset: u8) *const anyopaque {
        const vector_ptr: *const u16 = @ptrFromInt(offset);
        return @ptrFromInt(vector_ptr.*);
    }

    pub fn lookup_fn(self: ROM_Lookup, comptime what: ROM_Function) ROM_Function.Type(what) {
        const raw = self.lookup(self.func_table, @backingInt(what));
        return @ptrCast(@alignCast(raw));
    }

    pub fn lookup_data(self: ROM_Lookup, comptime what: ROM_Data) ROM_Data.Type(what) {
        const raw = self.lookup(self.data_table, @backingInt(what));
        return @ptrCast(@alignCast(raw));
    }
};

pub const ROM_Function = enum(u16) {
    popcount32 = rom_table_code("P3"),
    reverse32 = rom_table_code("R3"),
    clz32 = rom_table_code("L3"),
    ctz32 = rom_table_code("T3"),

    memset = rom_table_code("MS"),
    memset4 = rom_table_code("S4"), // align(4) memset
    memcpy = rom_table_code("MC"),
    memcpy44 = rom_table_code("C4"), // align(4) memcpy

    connect_internal_flash = rom_table_code("IF"),
    flash_exit_xip = rom_table_code("EX"),
    flash_range_erase = rom_table_code("RE"),
    flash_range_program = rom_table_code("RP"),
    flash_flush_cache = rom_table_code("FC"),
    flash_enter_cmd_xip = rom_table_code("CX"),

    reset_to_usb_boot = rom_table_code("UB"),

    pub fn Type(comptime self: ROM_Function) type {
        return switch (self) {
            .popcount32 => *const fn (u32) callconv(.c) u32,
            .reverse32 => *const fn (u32) callconv(.c) u32,
            .clz32 => *const fn (u32) callconv(.c) u32,
            .ctz32 => *const fn (u32) callconv(.c) u32,
            .memset => *const fn (ptr: [*]u8, val: u8, len: u32) callconv(.c) [*]u8,
            .memset4 => *const fn (ptr: [*]u8, val: u8, len: u32) callconv(.c) [*]u8,
            .memcpy => *const fn (dest: [*]u8, src: [*]u8, len: u32) callconv(.c) [*]u8,
            .memcpy44 => *const fn (dest: [*]u8, src: [*]u8, len: u32) callconv(.c) [*]u8,
            .connect_internal_flash => *const fn () callconv(.c) void,
            .flash_exit_xip => *const fn () callconv(.c) void,
            .flash_range_erase => *const fn (addr: u32, len_bytes: usize, block_size: u32, block_cmd: u8) callconv(.c) void,
            .flash_range_program => *const fn (addr: u32, data: [*]u8, len_bytes: usize) callconv(.c) void,
            .flash_flush_cache => *const fn () callconv(.c) void,
            .flash_enter_cmd_xip => *const fn () callconv(.c) void,
            .reset_to_usb_boot => *const fn (activity_pin_mask: u32, mode: u32) callconv(.c) noreturn,
        };
    }
};

pub const ROM_Data = enum(u16) {
    bootrom_git_revision = rom_table_code("GR"),
    copyright_string = rom_table_code("CR"),
    soft_f32_table = rom_table_code("SF"),
    soft_f64_table = rom_table_code("SD"),
    soft_float_table_size = rom_table_code("FZ"), // number of pointers in table, not bytes
    soft_f32_lib_start = rom_table_code("FS"),
    soft_f32_lib_end = rom_table_code("FE"),
    soft_f64_lib_start = rom_table_code("DS"),
    soft_f64_lib_end = rom_table_code("DE"),

    pub fn Type(comptime self: ROM_Function) type {
        return switch (self) {
            .bootrom_git_revision => *const u32,
            .copyright_string => [*:0]const u8,
            .soft_f32_table => [*]const *const anyopaque,
            .soft_f64_table => [*]const *const anyopaque,
            .soft_float_table_size => *const u8,
            .soft_f32_lib_start => [*]const anyopaque,
            .soft_f32_lib_end => [*]const anyopaque,
            .soft_f64_lib_start => [*]const anyopaque,
            .soft_f64_lib_end => [*]const anyopaque,
        };
    }
};

fn rom_table_code(code: *const [2]u8) u16 {
    const b0: u16 = code[0];
    const b1: u16 = code[1];
    return (b1 << 8) | b0;
}

const Reset_To_USB_Boot_Options = struct {
    activity_led_pad: ?Pad_ID = null,
    interfaces: enum(u32) {
        both = 0,
        picoboot_only = 1,
        mass_storage_only = 2,
    } = .both,
};

// N.B. when using USB, make sure to reset the bus before calling this, or the device may not be re-enumerated correctly.
pub fn reset_to_usb_boot(options: Reset_To_USB_Boot_Options) noreturn {
    // The bootrom does enable ROSC, but it doesn't wait for it to become stable or reset the output divisor
    // before switching the sys clock to it.  And if it's force disabled through the PSM, it won't handle that.
    // So we need to ensure that it's running at approximately POR speed before allowing the reboot to begin:
    peripherals.PSM.FRCE_OFF.clear_bits(.rosc);
    while (peripherals.PSM.DONE.read().rosc == 0) {}
    if (peripherals.ROSC.control.read().enabled != .enabled) {
        clocks.rosc.enable(.default);
        clocks.rosc.wait_for_stable();
    } else {
        peripherals.ROSC.output_divisor.write(.{}); // reset to /16
    }

    const activity: u32 = if (options.activity_led_pad) |pad| @as(u32, 1) << @intCast(@backingInt(pad)) else 0;
    const lookup: ROM_Lookup = .init();
    const func = lookup.lookup_fn(.reset_to_usb_boot);
    func(activity, @backingInt(options.interfaces));
}

const microbe = @import("microbe");
const std = @import("std");
