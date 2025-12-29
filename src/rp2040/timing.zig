pub inline fn block_at_least_cycles(min_cycles: u32) void {
    var temp = min_cycles;
    asm volatile (
    // subs => 1 cycle
    // bhi (taken) => 2 cycles
    // bhi (not taken) => 1 cycle
    // => 3 cycles per loop iteration, except last is 2 cycles
    // final nop makes last iteration 3 cycles as well
        \\1: subs %[reg], #3
        \\bhi 1b
        \\nop
        : [reg] "+r" (temp),
        :
        : .{});
}

// note this assumes there will not be any bus stalls while loading instructions
pub inline fn block_exact_cycles(comptime cycles: comptime_int) void {
    comptime var remaining = cycles;
    inline while (remaining >= 9) {
        comptime var loop_cycles = remaining / 3;
        comptime {
            if (loop_cycles > 255) loop_cycles = (remaining - 1) / 3;
            if (loop_cycles > std.math.maxInt(u32)) loop_cycles = std.math.maxInt(u32);
            remaining -= loop_cycles * 3;
            if (loop_cycles > 255) {
                // temp variable initialization will use something like:
                //      * `ldr r0, .some_constant_label`
                //      * `movs r0, #imm`, `adds r0, #imm`
                //      * `movs r0, #imm`, `lsls r0, #imm`
                //      * `movs r0, #imm`, `mvns r0, r0`
                // instead of a single `movs`; will be 2 cycles instead of 1
                remaining -= 1;
            }
        }
        // subs => 1 cycle
        // bhi (taken) => 2 cycles
        // bhi (not taken) => 1 cycle
        // => 3 cycles per loop iteration, except last is 2 cycles
        // but initialization of temp adds at least one cycle, so we can pretend that every iteration is exactly 3 cycles
        var temp: u32 = comptime loop_cycles;
        asm volatile (
            \\1: subs %[reg], #1
            \\bhi 1b
            : [reg] "+r" (temp),
            :
            : .{});
    }
    switch (remaining) {
        0 => {},
        1 => asm volatile ("nop"),
        2 => asm volatile (
            \\b 1f
            \\1:
        ),
        3 => asm volatile (
            \\b 1f
            \\1:
            \\nop
        ),
        4 => asm volatile (
            \\b 1f
            \\1:
            \\b 2f
            \\2:
        ),
        5 => asm volatile (
            \\b 1f
            \\1:
            \\b 2f
            \\2:
            \\nop
        ),
        6 => asm volatile ( // this is the same code size as the generic subs/bhi loop, but avoids clobbering a register
            \\b 1f
            \\1:
            \\b 2f
            \\2:
            \\b 3f
            \\3:
        ),
        7 => asm volatile ( // this is the same code size as the generic subs/bhi loop, but avoids clobbering a register
            \\b 1f
            \\1:
            \\b 2f
            \\2:
            \\b 3f
            \\3:
            \\nop
        ),
        8 => asm volatile ( // this is the same code size as the generic subs/bhi loop, but avoids clobbering a register
            \\b 1f
            \\1:
            \\b 2f
            \\2:
            \\b 3f
            \\3:
            \\b 4f
            \\4:
        ),
        else => unreachable,
    }
}

var current_tick_raw: u32 = 0;
pub fn current_tick() microbe.Tick {
    return @fromBackingInt(@intCast(current_tick_raw));
}

pub fn block_until_tick(tick: microbe.Tick) void {
    while (current_tick().is_before(tick)) {
        asm volatile ("" ::: .{ .memory = true });
    }
}

pub fn get_tick_frequency() microbe.Frequency {
    return clocks.get_config().tick.frequency;
}

pub fn handle_tick_interrupt() callconv(.c) void {
    if (peripherals.SYSTICK.control_status.read().overflow_flag) {
        current_tick_raw +%= 1;
    }
}

pub fn current_microtick() microbe.Microtick {
    var h = peripherals.TIMER.read_tick_unlatched.high.read();
    while (true) {
        const l = peripherals.TIMER.read_tick_unlatched.low.read();
        const h2 = peripherals.TIMER.read_tick_unlatched.high.read();
        if (h == h2) {
            const combined = (@as(u64, h) << 32) | l;
            return @fromBackingInt(@intCast(combined));
        }
        h = h2;
    }
}

pub fn block_until_microtick(tick: microbe.Microtick) void {
    while (current_microtick().is_before(tick)) {
        asm volatile ("" ::: .{ .memory = true });
    }
}

pub fn get_microtick_frequency() microbe.Frequency {
    return clocks.get_config().microtick.frequency;
}

const clocks = @import("clocks.zig");
const peripherals = @import("peripherals.zig");
const microbe = @import("microbe");
const std = @import("std");
