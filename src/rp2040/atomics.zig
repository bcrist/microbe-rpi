//! This file implements "fake" versions of the functions from compiler_rt/atomics.zig
//! These functions do not ensure atomicity between the RP2040's cores!
//!
//! Note that ARMv6-M doesn't support LDREX/STREX or any other primitive that would allow
//! general purpose atomic memory operations, so these only exist in order to work around
//! zig std APIs that require atomics (e.g. std.heap.ArenaAllocator)

const builtin = @import("builtin");
const cpu = builtin.cpu;
const arch = cpu.arch;

const std = @import("std");

inline fn symbol(comptime func: *const anyopaque, comptime name: []const u8) void {
    if (!builtin.is_test) @export(func, .{
        .name = name,
        .linkage = .weak,
        .visibility = .hidden,
    });
}

fn __atomic_load(size: u32, src: [*]u8, dest: [*]u8, model: i32) callconv(.c) void {
    _ = model;
    @memcpy(dest[0..size], src);
}

fn __atomic_store(size: u32, dest: [*]u8, src: [*]u8, model: i32) callconv(.c) void {
    _ = model;
    @memcpy(dest[0..size], src);
}

fn __atomic_exchange(size: u32, ptr: [*]u8, val: [*]u8, old: [*]u8, model: i32) callconv(.c) void {
    _ = model;
    @memcpy(old[0..size], ptr);
    @memcpy(ptr[0..size], val);
}

fn __atomic_compare_exchange(
    size: u32,
    ptr: [*]u8,
    expected: [*]u8,
    desired: [*]u8,
    success: i32,
    failure: i32,
) callconv(.c) i32 {
    _ = success;
    _ = failure;
    for (ptr[0..size], 0..) |b, i| {
        if (expected[i] != b) break;
    } else {
        // The two objects, ptr and expected, are equal
        @memcpy(ptr[0..size], desired);
        return 1;
    }
    @memcpy(expected[0..size], ptr);
    return 0;
}

// Specialized versions of the GCC atomic builtin functions.
// LLVM emits those iff the object size is known and the pointers are correctly
// aligned.
inline fn atomic_load_N(comptime T: type, src: *T, model: i32) T {
    _ = model;
    return src.*;
}

fn __atomic_load_1(src: *u8, model: i32) callconv(.c) u8 {
    return atomic_load_N(u8, src, model);
}

fn __atomic_load_2(src: *u16, model: i32) callconv(.c) u16 {
    return atomic_load_N(u16, src, model);
}

fn __atomic_load_4(src: *u32, model: i32) callconv(.c) u32 {
    return atomic_load_N(u32, src, model);
}

fn __atomic_load_8(src: *u64, model: i32) callconv(.c) u64 {
    return atomic_load_N(u64, src, model);
}

fn __atomic_load_16(src: *u128, model: i32) callconv(.c) u128 {
    return atomic_load_N(u128, src, model);
}

inline fn atomic_store_N(comptime T: type, dst: *T, value: T, model: i32) void {
    _ = model;
    dst.* = value;
}

fn __atomic_store_1(dst: *u8, value: u8, model: i32) callconv(.c) void {
    return atomic_store_N(u8, dst, value, model);
}

fn __atomic_store_2(dst: *u16, value: u16, model: i32) callconv(.c) void {
    return atomic_store_N(u16, dst, value, model);
}

fn __atomic_store_4(dst: *u32, value: u32, model: i32) callconv(.c) void {
    return atomic_store_N(u32, dst, value, model);
}

fn __atomic_store_8(dst: *u64, value: u64, model: i32) callconv(.c) void {
    return atomic_store_N(u64, dst, value, model);
}

fn __atomic_store_16(dst: *u128, value: u128, model: i32) callconv(.c) void {
    return atomic_store_N(u128, dst, value, model);
}

inline fn atomic_exchange_N(comptime T: type, ptr: *T, val: T, model: i32) T {
    _ = model;
    const value = ptr.*;
    ptr.* = val;
    return value;
}

fn __atomic_exchange_1(ptr: *u8, val: u8, model: i32) callconv(.c) u8 {
    return atomic_exchange_N(u8, ptr, val, model);
}

fn __atomic_exchange_2(ptr: *u16, val: u16, model: i32) callconv(.c) u16 {
    return atomic_exchange_N(u16, ptr, val, model);
}

fn __atomic_exchange_4(ptr: *u32, val: u32, model: i32) callconv(.c) u32 {
    return atomic_exchange_N(u32, ptr, val, model);
}

fn __atomic_exchange_8(ptr: *u64, val: u64, model: i32) callconv(.c) u64 {
    return atomic_exchange_N(u64, ptr, val, model);
}

fn __atomic_exchange_16(ptr: *u128, val: u128, model: i32) callconv(.c) u128 {
    return atomic_exchange_N(u128, ptr, val, model);
}

inline fn atomic_compare_exchange_N(
    comptime T: type,
    ptr: *T,
    expected: *T,
    desired: T,
    success: i32,
    failure: i32,
) i32 {
    _ = success;
    _ = failure;
    const value = ptr.*;
    if (value == expected.*) {
        ptr.* = desired;
        return 1;
    }
    expected.* = value;
    return 0;
}

fn __atomic_compare_exchange_1(ptr: *u8, expected: *u8, desired: u8, success: i32, failure: i32) callconv(.c) i32 {
    return atomic_compare_exchange_N(u8, ptr, expected, desired, success, failure);
}

fn __atomic_compare_exchange_2(ptr: *u16, expected: *u16, desired: u16, success: i32, failure: i32) callconv(.c) i32 {
    return atomic_compare_exchange_N(u16, ptr, expected, desired, success, failure);
}

fn __atomic_compare_exchange_4(ptr: *u32, expected: *u32, desired: u32, success: i32, failure: i32) callconv(.c) i32 {
    return atomic_compare_exchange_N(u32, ptr, expected, desired, success, failure);
}

fn __atomic_compare_exchange_8(ptr: *u64, expected: *u64, desired: u64, success: i32, failure: i32) callconv(.c) i32 {
    return atomic_compare_exchange_N(u64, ptr, expected, desired, success, failure);
}

fn __atomic_compare_exchange_16(ptr: *u128, expected: *u128, desired: u128, success: i32, failure: i32) callconv(.c) i32 {
    return atomic_compare_exchange_N(u128, ptr, expected, desired, success, failure);
}

inline fn fetch_op_N(comptime T: type, comptime op: std.builtin.AtomicRmwOp, ptr: *T, val: T, model: i32) T {
    _ = model;
    const Updater = struct {
        fn update(new: T, old: T) T {
            return switch (op) {
                .Add => old +% new,
                .Sub => old -% new,
                .And => old & new,
                .Nand => ~(old & new),
                .Or => old | new,
                .Xor => old ^ new,
                .Max => @max(old, new),
                .Min => @min(old, new),
                else => @compileError("unsupported atomic op"),
            };
        }
    };

    const value = ptr.*;
    ptr.* = Updater.update(val, value);
    return value;
}

fn __atomic_fetch_add_1(ptr: *u8, val: u8, model: i32) callconv(.c) u8 {
    return fetch_op_N(u8, .Add, ptr, val, model);
}

fn __atomic_fetch_add_2(ptr: *u16, val: u16, model: i32) callconv(.c) u16 {
    return fetch_op_N(u16, .Add, ptr, val, model);
}

fn __atomic_fetch_add_4(ptr: *u32, val: u32, model: i32) callconv(.c) u32 {
    return fetch_op_N(u32, .Add, ptr, val, model);
}

fn __atomic_fetch_add_8(ptr: *u64, val: u64, model: i32) callconv(.c) u64 {
    return fetch_op_N(u64, .Add, ptr, val, model);
}

fn __atomic_fetch_add_16(ptr: *u128, val: u128, model: i32) callconv(.c) u128 {
    return fetch_op_N(u128, .Add, ptr, val, model);
}

fn __atomic_fetch_sub_1(ptr: *u8, val: u8, model: i32) callconv(.c) u8 {
    return fetch_op_N(u8, .Sub, ptr, val, model);
}

fn __atomic_fetch_sub_2(ptr: *u16, val: u16, model: i32) callconv(.c) u16 {
    return fetch_op_N(u16, .Sub, ptr, val, model);
}

fn __atomic_fetch_sub_4(ptr: *u32, val: u32, model: i32) callconv(.c) u32 {
    return fetch_op_N(u32, .Sub, ptr, val, model);
}

fn __atomic_fetch_sub_8(ptr: *u64, val: u64, model: i32) callconv(.c) u64 {
    return fetch_op_N(u64, .Sub, ptr, val, model);
}

fn __atomic_fetch_sub_16(ptr: *u128, val: u128, model: i32) callconv(.c) u128 {
    return fetch_op_N(u128, .Sub, ptr, val, model);
}

fn __atomic_fetch_and_1(ptr: *u8, val: u8, model: i32) callconv(.c) u8 {
    return fetch_op_N(u8, .And, ptr, val, model);
}

fn __atomic_fetch_and_2(ptr: *u16, val: u16, model: i32) callconv(.c) u16 {
    return fetch_op_N(u16, .And, ptr, val, model);
}

fn __atomic_fetch_and_4(ptr: *u32, val: u32, model: i32) callconv(.c) u32 {
    return fetch_op_N(u32, .And, ptr, val, model);
}

fn __atomic_fetch_and_8(ptr: *u64, val: u64, model: i32) callconv(.c) u64 {
    return fetch_op_N(u64, .And, ptr, val, model);
}

fn __atomic_fetch_and_16(ptr: *u128, val: u128, model: i32) callconv(.c) u128 {
    return fetch_op_N(u128, .And, ptr, val, model);
}

fn __atomic_fetch_or_1(ptr: *u8, val: u8, model: i32) callconv(.c) u8 {
    return fetch_op_N(u8, .Or, ptr, val, model);
}

fn __atomic_fetch_or_2(ptr: *u16, val: u16, model: i32) callconv(.c) u16 {
    return fetch_op_N(u16, .Or, ptr, val, model);
}

fn __atomic_fetch_or_4(ptr: *u32, val: u32, model: i32) callconv(.c) u32 {
    return fetch_op_N(u32, .Or, ptr, val, model);
}

fn __atomic_fetch_or_8(ptr: *u64, val: u64, model: i32) callconv(.c) u64 {
    return fetch_op_N(u64, .Or, ptr, val, model);
}

fn __atomic_fetch_or_16(ptr: *u128, val: u128, model: i32) callconv(.c) u128 {
    return fetch_op_N(u128, .Or, ptr, val, model);
}

fn __atomic_fetch_xor_1(ptr: *u8, val: u8, model: i32) callconv(.c) u8 {
    return fetch_op_N(u8, .Xor, ptr, val, model);
}

fn __atomic_fetch_xor_2(ptr: *u16, val: u16, model: i32) callconv(.c) u16 {
    return fetch_op_N(u16, .Xor, ptr, val, model);
}

fn __atomic_fetch_xor_4(ptr: *u32, val: u32, model: i32) callconv(.c) u32 {
    return fetch_op_N(u32, .Xor, ptr, val, model);
}

fn __atomic_fetch_xor_8(ptr: *u64, val: u64, model: i32) callconv(.c) u64 {
    return fetch_op_N(u64, .Xor, ptr, val, model);
}

fn __atomic_fetch_xor_16(ptr: *u128, val: u128, model: i32) callconv(.c) u128 {
    return fetch_op_N(u128, .Xor, ptr, val, model);
}

fn __atomic_fetch_nand_1(ptr: *u8, val: u8, model: i32) callconv(.c) u8 {
    return fetch_op_N(u8, .Nand, ptr, val, model);
}

fn __atomic_fetch_nand_2(ptr: *u16, val: u16, model: i32) callconv(.c) u16 {
    return fetch_op_N(u16, .Nand, ptr, val, model);
}

fn __atomic_fetch_nand_4(ptr: *u32, val: u32, model: i32) callconv(.c) u32 {
    return fetch_op_N(u32, .Nand, ptr, val, model);
}

fn __atomic_fetch_nand_8(ptr: *u64, val: u64, model: i32) callconv(.c) u64 {
    return fetch_op_N(u64, .Nand, ptr, val, model);
}

fn __atomic_fetch_nand_16(ptr: *u128, val: u128, model: i32) callconv(.c) u128 {
    return fetch_op_N(u128, .Nand, ptr, val, model);
}

fn __atomic_fetch_umax_1(ptr: *u8, val: u8, model: i32) callconv(.c) u8 {
    return fetch_op_N(u8, .Max, ptr, val, model);
}

fn __atomic_fetch_umax_2(ptr: *u16, val: u16, model: i32) callconv(.c) u16 {
    return fetch_op_N(u16, .Max, ptr, val, model);
}

fn __atomic_fetch_umax_4(ptr: *u32, val: u32, model: i32) callconv(.c) u32 {
    return fetch_op_N(u32, .Max, ptr, val, model);
}

fn __atomic_fetch_umax_8(ptr: *u64, val: u64, model: i32) callconv(.c) u64 {
    return fetch_op_N(u64, .Max, ptr, val, model);
}

fn __atomic_fetch_umax_16(ptr: *u128, val: u128, model: i32) callconv(.c) u128 {
    return fetch_op_N(u128, .Max, ptr, val, model);
}

fn __atomic_fetch_umin_1(ptr: *u8, val: u8, model: i32) callconv(.c) u8 {
    return fetch_op_N(u8, .Min, ptr, val, model);
}

fn __atomic_fetch_umin_2(ptr: *u16, val: u16, model: i32) callconv(.c) u16 {
    return fetch_op_N(u16, .Min, ptr, val, model);
}

fn __atomic_fetch_umin_4(ptr: *u32, val: u32, model: i32) callconv(.c) u32 {
    return fetch_op_N(u32, .Min, ptr, val, model);
}

fn __atomic_fetch_umin_8(ptr: *u64, val: u64, model: i32) callconv(.c) u64 {
    return fetch_op_N(u64, .Min, ptr, val, model);
}

fn __atomic_fetch_umin_16(ptr: *u128, val: u128, model: i32) callconv(.c) u128 {
    return fetch_op_N(u128, .Min, ptr, val, model);
}

comptime {
    if (builtin.object_format != .c) {
        // symbol(&__atomic_load, "__atomic_load");
        // symbol(&__atomic_store, "__atomic_store");
        // symbol(&__atomic_exchange, "__atomic_exchange");
        // symbol(&__atomic_compare_exchange, "__atomic_compare_exchange");

        // symbol(&__atomic_fetch_add_1, "__atomic_fetch_add_1");
        // symbol(&__atomic_fetch_add_2, "__atomic_fetch_add_2");
        symbol(&__atomic_fetch_add_4, "__atomic_fetch_add_4");
        // symbol(&__atomic_fetch_add_8, "__atomic_fetch_add_8");
        // symbol(&__atomic_fetch_add_16, "__atomic_fetch_add_16");

        // symbol(&__atomic_fetch_sub_1, "__atomic_fetch_sub_1");
        // symbol(&__atomic_fetch_sub_2, "__atomic_fetch_sub_2");
        // symbol(&__atomic_fetch_sub_4, "__atomic_fetch_sub_4");
        // symbol(&__atomic_fetch_sub_8, "__atomic_fetch_sub_8");
        // symbol(&__atomic_fetch_sub_16, "__atomic_fetch_sub_16");

        // symbol(&__atomic_fetch_and_1, "__atomic_fetch_and_1");
        // symbol(&__atomic_fetch_and_2, "__atomic_fetch_and_2");
        // symbol(&__atomic_fetch_and_4, "__atomic_fetch_and_4");
        // symbol(&__atomic_fetch_and_8, "__atomic_fetch_and_8");
        // symbol(&__atomic_fetch_and_16, "__atomic_fetch_and_16");

        // symbol(&__atomic_fetch_or_1, "__atomic_fetch_or_1");
        // symbol(&__atomic_fetch_or_2, "__atomic_fetch_or_2");
        symbol(&__atomic_fetch_or_4, "__atomic_fetch_or_4");
        // symbol(&__atomic_fetch_or_8, "__atomic_fetch_or_8");
        // symbol(&__atomic_fetch_or_16, "__atomic_fetch_or_16");

        // symbol(&__atomic_fetch_xor_1, "__atomic_fetch_xor_1");
        // symbol(&__atomic_fetch_xor_2, "__atomic_fetch_xor_2");
        // symbol(&__atomic_fetch_xor_4, "__atomic_fetch_xor_4");
        // symbol(&__atomic_fetch_xor_8, "__atomic_fetch_xor_8");
        // symbol(&__atomic_fetch_xor_16, "__atomic_fetch_xor_16");

        // symbol(&__atomic_fetch_nand_1, "__atomic_fetch_nand_1");
        // symbol(&__atomic_fetch_nand_2, "__atomic_fetch_nand_2");
        // symbol(&__atomic_fetch_nand_4, "__atomic_fetch_nand_4");
        // symbol(&__atomic_fetch_nand_8, "__atomic_fetch_nand_8");
        // symbol(&__atomic_fetch_nand_16, "__atomic_fetch_nand_16");

        // symbol(&__atomic_fetch_umax_1, "__atomic_fetch_umax_1");
        // symbol(&__atomic_fetch_umax_2, "__atomic_fetch_umax_2");
        // symbol(&__atomic_fetch_umax_4, "__atomic_fetch_umax_4");
        // symbol(&__atomic_fetch_umax_8, "__atomic_fetch_umax_8");
        // symbol(&__atomic_fetch_umax_16, "__atomic_fetch_umax_16");

        // symbol(&__atomic_fetch_umin_1, "__atomic_fetch_umin_1");
        // symbol(&__atomic_fetch_umin_2, "__atomic_fetch_umin_2");
        // symbol(&__atomic_fetch_umin_4, "__atomic_fetch_umin_4");
        // symbol(&__atomic_fetch_umin_8, "__atomic_fetch_umin_8");
        // symbol(&__atomic_fetch_umin_16, "__atomic_fetch_umin_16");

        // symbol(&__atomic_load_1, "__atomic_load_1");
        // symbol(&__atomic_load_2, "__atomic_load_2");
        symbol(&__atomic_load_4, "__atomic_load_4");
        // symbol(&__atomic_load_8, "__atomic_load_8");
        // symbol(&__atomic_load_16, "__atomic_load_16");

        // symbol(&__atomic_store_1, "__atomic_store_1");
        // symbol(&__atomic_store_2, "__atomic_store_2");
        symbol(&__atomic_store_4, "__atomic_store_4");
        // symbol(&__atomic_store_8, "__atomic_store_8");
        // symbol(&__atomic_store_16, "__atomic_store_16");

        // symbol(&__atomic_exchange_1, "__atomic_exchange_1");
        // symbol(&__atomic_exchange_2, "__atomic_exchange_2");
        symbol(&__atomic_exchange_4, "__atomic_exchange_4");
        // symbol(&__atomic_exchange_8, "__atomic_exchange_8");
        // symbol(&__atomic_exchange_16, "__atomic_exchange_16");

        // symbol(&__atomic_compare_exchange_1, "__atomic_compare_exchange_1");
        // symbol(&__atomic_compare_exchange_2, "__atomic_compare_exchange_2");
        symbol(&__atomic_compare_exchange_4, "__atomic_compare_exchange_4");
        // symbol(&__atomic_compare_exchange_8, "__atomic_compare_exchange_8");
        // symbol(&__atomic_compare_exchange_16, "__atomic_compare_exchange_16");
    }
}
