pub const CpuContext = extern struct {
    /// The numbered general-purpose registers R0 - R15.
    r: [16]Gpr,

    pub const Gpr = u32;

    const native_arch = @import("builtin").target.cpu.arch;

    pub inline fn current() CpuContext {
        var ctx: CpuContext = undefined;
        if (!native_arch.isThumb() or @import("builtin").target.cpu.has(.arm, .thumb2)) {
            asm volatile (
                \\ // For compatibility with Thumb, we can't write r13 (sp) or r15 (pc) with stm.
                \\ stm r0, {r0-r12}
                \\ str r13, [r0, #0x34]
                \\ str r14, [r0, #0x38]
                \\ mov r1, pc
                \\ str r1, [r0, #0x3c]
                :
                : [r] "{r0}" (&ctx.r),
                : .{ .r1 = true, .memory = true });
        } else {
            // thumb1 only supports STM with writeback enabled, and in that case r0 shouldn't be
            // included in the register list, as that creates an ambiguity between whether r0 is
            // modified before or after r0 is written to memory.  So to avoid this we store it
            // separately.
            //
            // Additionally STR cannot store R8-R15 directly on thumb1, so we copy them to R1-R2
            // and STM those.  We could save a couple extra bytes/cycles by doing two groups of
            // 4xMOV+STM instead of four groups of 2xMOV+STM, but that would require clobbering
            // five registers instead of three, and that probably negates the advantage.
            asm volatile (
                \\ str r0, [r0, #-4]
                \\ stm r0!, {r1-r7}
                \\ // r0 is now &ctx.r[8]
                \\ mov r1, r8
                \\ mov r2, r9
                \\ stm r0!, [r1-r2]
                \\ // r0 is now &ctx.r[10]
                \\ mov r1, r10
                \\ mov r2, r11
                \\ stm r0!, [r1-r2]
                \\ // r0 is now &ctx.r[12]
                \\ mov r1, r12
                \\ mov r2, r13
                \\ stm r0!, [r1-r2]
                \\ // r0 is now &ctx.r[14]
                \\ mov r1, r14
                \\ mov r2, r15
                \\ stm r0!, [r1-r2]
                :
                : [r] "{r0}" (&ctx.r[1]),
                : .{ .r0 = true, .r1 = true, .r2 = true, .memory = true });
        }
        return ctx;
    }

    const fp_reg = if (native_arch.isThumb()) 7 else 11;

    pub fn getFp(ctx: *const CpuContext) usize {
        return ctx.r[fp_reg];
    }
    pub fn getPc(ctx: *const CpuContext) usize {
        return ctx.r[15];
    }

    pub fn dwarfRegisterBytes(ctx: *CpuContext, register_num: u16) std.debug.cpu_context.DwarfRegisterError![]u8 {
        // DWARF for the Arm(r) Architecture § 4.1 "DWARF register names"
        switch (register_num) {
            0...15 => return @ptrCast(&ctx.r[register_num]),

            64...95 => return error.UnsupportedRegister, // S0 - S31
            96...103 => return error.UnsupportedRegister, // F0 - F7
            104...111 => return error.UnsupportedRegister, // wCGR0 - wCGR7, or ACC0 - ACC7
            112...127 => return error.UnsupportedRegister, // wR0 - wR15
            128 => return error.UnsupportedRegister, // SPSR
            129 => return error.UnsupportedRegister, // SPSR_FIQ
            130 => return error.UnsupportedRegister, // SPSR_IRQ
            131 => return error.UnsupportedRegister, // SPSR_ABT
            132 => return error.UnsupportedRegister, // SPSR_UND
            133 => return error.UnsupportedRegister, // SPSR_SVC
            134...142 => return error.UnsupportedRegister, // Reserved
            143 => return error.UnsupportedRegister, // RA_AUTH_CODE
            144...150 => return error.UnsupportedRegister, // R8_USR - R14_USR
            151...157 => return error.UnsupportedRegister, // R8_FIQ - R14_FIQ
            158...159 => return error.UnsupportedRegister, // R13_IRQ - R14_IRQ
            160...161 => return error.UnsupportedRegister, // R13_ABT - R14_ABT
            162...163 => return error.UnsupportedRegister, // R13_UND - R14_UND
            164...165 => return error.UnsupportedRegister, // R13_SVC - R14_SVC
            166...191 => return error.UnsupportedRegister, // Reserved
            192...199 => return error.UnsupportedRegister, // wC0 - wC7
            200...255 => return error.UnsupportedRegister, // Reserved
            256...287 => return error.UnsupportedRegister, // D0 - D31
            288...319 => return error.UnsupportedRegister, // Reserved for FP/NEON
            320 => return error.UnsupportedRegister, // TPIDRURO
            321 => return error.UnsupportedRegister, // TPIDRURW
            322 => return error.UnsupportedRegister, // TPIDPR
            323 => return error.UnsupportedRegister, // HTPIDPR
            324...8191 => return error.UnsupportedRegister, // Reserved
            8192...16383 => return error.UnsupportedRegister, // Unspecified vendor co-processor register

            else => return error.InvalidRegister,
        }
    }
};

pub const SelfInfo = struct {
    pub const init: SelfInfo = .{};

    pub fn deinit(self: *SelfInfo, io: std.Io) void {
        _ = self;
        _ = io;
    }

    pub fn symbol_iterator(self: *SelfInfo, address: usize, include_inline_callers: bool) !Symbol_Iterator {
        _ = self;
        _ = include_inline_callers;
        return .{ .address = address };
    }

    pub const Symbol_Iterator = struct {
        done: bool = false,
        address: usize,
        line: usize = 0,
        column: usize = 0,
        func_name: ?*const microbe.cdif.String_Header = null,
        file_name: ?*const microbe.cdif.String_Header = null,

        pub fn next(self: *Symbol_Iterator) bool {
            if (@hasDecl(config, "cdif_header")) {
                if (self.done) return false;
                self.done = true;
                const empty_str = config.cdif_header.get_string(0);
                const result: microbe.cdif.Eval_Result = config.cdif_header.eval(self.address);
                self.func_name = if (result.func_name == empty_str) null else result.func_name;
                self.file_name = if (result.file_name == empty_str) null else result.file_name;
                self.line = result.line;
                self.column = result.column;
                return true;
            }
            return false;
        }

        pub fn have_file_name(self: *const Symbol_Iterator) bool {
            return self.file_name != null;
        }

        pub fn write_file_name(self: *const Symbol_Iterator, w: *std.Io.Writer) std.Io.Writer.Error!void {
            if (self.file_name) |str| {
                try str.write(w);
            }
        }

        pub fn have_function_name(self: *const Symbol_Iterator) bool {
            return self.func_name != null;
        }

        pub fn write_function_name(self: *const Symbol_Iterator, w: *std.Io.Writer) std.Io.Writer.Error!void {
            if (self.func_name) |str| {
                try str.write(w);
            }
        }

        pub fn have_module_name(self: *const Symbol_Iterator) bool {
            _ = self;
            return true;
        }

        pub fn write_module_name(self: *const Symbol_Iterator, w: *std.Io.Writer) std.Io.Writer.Error!void {
            _ = self;
            try w.writeAll(config.firmware_name);
        }
    };

    pub fn getSymbols(
        self: *SelfInfo,
        io: std.Io,
        symbol_allocator: std.mem.Allocator,
        text_arena: std.mem.Allocator,
        address: usize,
        include_inline_callers: bool,
        symbols: *std.ArrayList(std.debug.Symbol),
    ) std.debug.SelfInfoError!void {
        _ = self;
        _ = io;
        _ = include_inline_callers;

        if (@hasDecl(config, "cdif_header")) {
            const result = config.cdif_header.eval(address);
            const func_name = try result.func_name.compose(text_arena);
            var source_loc: ?std.debug.SourceLocation = null;
            const file_name = try result.file_name.compose(text_arena);
            if (file_name.len > 0) {
                source_loc = .{
                    .line = result.line,
                    .column = result.column,
                    .file_name = file_name,
                };
            }

            try symbols.append(symbol_allocator, .{
                .name = if (func_name.len > 0) func_name else null,
                .compile_unit_name = null,
                .source_location = source_loc,
            });
        }
    }

    pub inline fn getModuleName(self: *SelfInfo, io: std.Io, address: usize) std.debug.SelfInfoError![]const u8 {
        _ = self;
        _ = io;
        _ = address;
        return config.firmware_name;
    }
    pub inline fn getModuleSlide(self: *SelfInfo, io: std.Io, address: usize) std.debug.SelfInfoError!usize {
        _ = self;
        _ = io;
        _ = address;
        return 0;
    }

    pub const can_unwind = config.stack_trace_mode == .cdif;

    pub const UnwindContext = struct {
        pc: usize,
        lr: usize,
        sp: usize,

        pub fn init(ctx: *const std.debug.cpu_context.Native) UnwindContext {
            return .{
                .pc = ctx.r[15],
                .lr = ctx.r[14],
                .sp = ctx.r[13],
            };
        }

        pub fn deinit(self: *UnwindContext) void {
            _ = self;
        }

        /// Returns the frame pointer associated with the last unwound stack frame.
        /// If the frame pointer is unknown, 0 may be returned instead.
        pub fn getFp(self: *UnwindContext) usize {
            _ = self;
            return 0;
        }
    };

    /// Unwinds a single stack frame, returning the frame's return address, or 0 if the end of the stack has been reached.
    pub fn unwindFrame(self: *SelfInfo, io: std.Io, context: *UnwindContext) std.debug.SelfInfoError!usize {
        _ = self;
        _ = io;
        if (@hasDecl(config, "cdif_header")) {
            switch (config.cdif_header.eval(context.pc).ret_addr) {
                .none => return 0,
                .default_register => {
                    context.pc = context.lr;
                    context.lr = 0;
                },
                .sp_rel => |offset| {
                    // stored in memory at SP + offset
                    context.pc = @as(*usize, @ptrFromInt(context.sp + offset)).*;
                    context.lr = 0;
                    context.sp += offset + 4;
                },
                .mem => |addr| {
                    context.pc = @as(*usize, @ptrFromInt(addr)).*;
                },
            }
            const thumb_bit: usize = 1;
            return context.pc & ~thumb_bit;
        }

        return 0;
    }
};

pub fn getDebugInfoAllocator() std.mem.Allocator {
    return boot.heap.allocator();
}

pub fn printLineFromFile(io: std.Io, writer: *std.Io.Writer, source_location: std.debug.SourceLocation) !void {
    _ = io;
    _ = writer;
    _ = source_location;
    return error.UnsupportedOperation;
}

pub const debug_io: std.Io = .{
    .userdata = null,
    .vtable = &.{
        .checkCancel = &checkCancel,
        .swapCancelProtection = swapCancelProtection,
        .lockStderr = lockStderr,
        .tryLockStderr = tryLockStderr,
        .unlockStderr = unlockStderr,
        .fileIsTty = fileIsTty,
        .fileEnableAnsiEscapeCodes = fileEnableAnsiEscapeCodes,
        .fileSupportsAnsiEscapeCodes = fileSupportsAnsiEscapeCodes,
        .operate = operate,

        .now = now,
        .clockResolution = clockResolution,
        .sleep = sleep,
        .crashHandler = crashHandler,
        .async = async,
        .concurrent = concurrent,
        .await = await,
        .cancel = cancel,
        .groupAsync = groupAsync,
        .groupConcurrent = groupConcurrent,
        .groupAwait = groupAwait,
        .groupCancel = groupCancel,
        .recancel = recancel,
        .futexWait = futexWait,
        .futexWaitUncancelable = futexWaitUncancelable,
        .futexWake = futexWake,
        .batchAwaitAsync = batchAwaitAsync,
        .batchAwaitConcurrent = batchAwaitConcurrent,
        .batchCancel = batchCancel,
        .dirCreateDir = dirCreateDir,
        .dirCreateDirPath = dirCreateDirPath,
        .dirCreateDirPathOpen = dirCreateDirPathOpen,
        .dirOpenDir = dirOpenDir,
        .dirStat = dirStat,
        .dirStatFile = dirStatFile,
        .dirAccess = dirAccess,
        .dirCreateFile = dirCreateFile,
        .dirCreateFileAtomic = dirCreateFileAtomic,
        .dirOpenFile = dirOpenFile,
        .dirClose = dirClose,
        .dirRead = dirRead,
        .dirRealPath = dirRealPath,
        .dirRealPathFile = dirRealPathFile,
        .dirDeleteFile = dirDeleteFile,
        .dirDeleteDir = dirDeleteDir,
        .dirRename = dirRename,
        .dirRenamePreserve = dirRenamePreserve,
        .dirSymLink = dirSymLink,
        .dirReadLink = dirReadLink,
        .dirSetOwner = dirSetOwner,
        .dirSetFileOwner = dirSetFileOwner,
        .dirSetPermissions = dirSetPermissions,
        .dirSetFilePermissions = dirSetFilePermissions,
        .dirSetTimestamps = dirSetTimestamps,
        .dirHardLink = dirHardLink,
        .fileStat = fileStat,
        .fileLength = fileLength,
        .fileClose = fileClose,
        .fileWritePositional = fileWritePositional,
        .fileWriteFilePositional = fileWriteFilePositional,
        .fileWriteFileStreaming = fileWriteFileStreaming,
        .fileReadPositional = fileReadPositional,
        .fileSeekBy = fileSeekBy,
        .fileSeekTo = fileSeekTo,
        .fileSync = fileSync,
        .fileSetLength = fileSetLength,
        .fileSetOwner = fileSetOwner,
        .fileSetPermissions = fileSetPermissions,
        .fileSetTimestamps = fileSetTimestamps,
        .fileLock = fileLock,
        .fileTryLock = fileTryLock,
        .fileUnlock = fileUnlock,
        .fileDowngradeLock = fileDowngradeLock,
        .fileRealPath = fileRealPath,
        .fileHardLink = fileHardLink,
        .fileMemoryMapCreate = fileMemoryMapCreate,
        .fileMemoryMapDestroy = fileMemoryMapDestroy,
        .fileMemoryMapSetLength = fileMemoryMapSetLength,
        .fileMemoryMapRead = fileMemoryMapRead,
        .fileMemoryMapWrite = fileMemoryMapWrite,
        .processExecutableOpen = processExecutableOpen,
        .processExecutablePath = processExecutablePath,
        .processCurrentPath = processCurrentPath,
        .processSetCurrentDir = processSetCurrentDir,
        .processSetCurrentPath = processSetCurrentPath,
        .processReplace = processReplace,
        .processSpawn = processSpawn,
        .childWait = childWait,
        .childKill = childKill,
        .progressParentFile = progressParentFile,
        .inheritParentDir = inheritParentDir,
        .inheritParentFile = inheritParentFile,
        .random = random,
        .randomSecure = randomSecure,
        .netListenIp = netListenIp,
        .netAccept = netAccept,
        .netBindIp = netBindIp,
        .netConnectIp = netConnectIp,
        .netListenUnix = netListenUnix,
        .netConnectUnix = netConnectUnix,
        .netSocketCreatePair = netSocketCreatePair,
        .netWriteFile = netWriteFile,
        .netClose = netClose,
        .netShutdown = netShutdown,
        .netInterfaceNameResolve = netInterfaceNameResolve,
        .netInterfaceName = netInterfaceName,
        .netLookup = netLookup,
    },
};

fn unimplemented(func_name: []const u8) std.Io.Cancelable!noreturn {
    if (@hasDecl(root, "debug_writer")) {
        root.debug_writer.writeAll(func_name) catch {};
        root.debug_writer.writeAll(" not implemented!\n") catch {};
        root.debug_writer.flush() catch {};
    }
    return error.Canceled;
}

fn checkCancel(userdata: ?*anyopaque) std.Io.Cancelable!void {
    _ = userdata;
}

fn swapCancelProtection(userdata: ?*anyopaque, new: std.Io.CancelProtection) std.Io.CancelProtection {
    // TODO store in userdata?
    _ = userdata;
    _ = new;
    return .unblocked;
}

var stderr_writer: std.Io.File.Writer = .{
    .io = debug_io,
    .interface = std.Io.File.Writer.initInterface(&.{}),
    .file = .{
        .handle = {},
        .flags = .{ .nonblocking = false },
    },
    .mode = .streaming,
};
fn lockStderr(userdata: ?*anyopaque, mode: ?std.Io.Terminal.Mode) std.Io.Cancelable!std.Io.LockedStderr {
    _ = userdata;
    _ = mode;
    return .{
        .file_writer = &stderr_writer,
        .terminal_mode = .escape_codes,
    };
}
fn tryLockStderr(userdata: ?*anyopaque, mode: ?std.Io.Terminal.Mode) std.Io.Cancelable!?std.Io.LockedStderr {
    return try lockStderr(userdata, mode);
}
fn unlockStderr(userdata: ?*anyopaque) void {
    _ = userdata;
}

fn fileIsTty(userdata: ?*anyopaque, file: std.Io.File) std.Io.Cancelable!bool {
    _ = userdata;
    _ = file;
    return true;
}

fn fileEnableAnsiEscapeCodes(userdata: ?*anyopaque, file: std.Io.File) std.Io.File.EnableAnsiEscapeCodesError!void {
    _ = userdata;
    _ = file;
}

fn fileSupportsAnsiEscapeCodes(userdata: ?*anyopaque, file: std.Io.File) std.Io.Cancelable!bool {
    _ = userdata;
    _ = file;
    return true;
}

fn operate(userdata: ?*anyopaque, op: std.Io.Operation) std.Io.Cancelable!std.Io.Operation.Result {
    _ = userdata;
    switch (op) {
        .file_read_streaming => {
            return .{ .file_read_streaming = error.AccessDenied };
        },
        .file_write_streaming => |details| {
            if (chip.interrupts.is_in_handler()) {
                return .{ .file_write_streaming = error.DeviceBusy };
            } else if (@hasDecl(root, "debug_writer")) {
                const bytes = root.debug_writer.writeSplatHeader(details.header, details.data, details.splat) catch |err| switch (err) {
                    error.WriteFailed => return .{ .file_write_streaming = error.InputOutput },
                };
                return .{ .file_write_streaming = bytes };
            } else {
                return .{ .file_write_streaming = error.NotOpenForWriting };
            }
        },
        .device_io_control,
        .net_receive,
        .net_send,
        .net_read,
        .net_write,
        => try unimplemented("operate"),
    }
}

fn now(_: ?*anyopaque, clk: std.Io.Clock) std.Io.Timestamp {
    _ = clk;
    unimplemented("now") catch {};
    return .{
        .nanoseconds = 0,
    };
}

fn clockResolution(_: ?*anyopaque, clk: std.Io.Clock) std.Io.Clock.ResolutionError!std.Io.Duration {
    _ = clk;
    unimplemented("clockResolution") catch {};
    return error.ClockUnavailable;
}

fn sleep(_: ?*anyopaque, timeout: std.Io.Timeout) std.Io.Cancelable!void {
    _ = timeout;
    try unimplemented("sleep");
}

fn crashHandler(_: ?*anyopaque) void {
    unimplemented("crashHandler") catch {};
    microbe.hang();
}

fn async(
    userdata: ?*anyopaque,
    result: []u8,
    result_alignment: std.mem.Alignment,
    context: []const u8,
    context_alignment: std.mem.Alignment,
    start: *const fn (context: *const anyopaque, result: *anyopaque) void,
) ?*std.Io.AnyFuture {
    _ = userdata;
    _ = result;
    _ = result_alignment;
    _ = context;
    _ = context_alignment;
    _ = start;
    unimplemented("async") catch {};
    return null;
}

fn concurrent(
    userdata: ?*anyopaque,
    result_len: usize,
    result_alignment: std.mem.Alignment,
    context: []const u8,
    context_alignment: std.mem.Alignment,
    start: *const fn (context: *const anyopaque, result: *anyopaque) void,
) std.Io.ConcurrentError!*std.Io.AnyFuture {
    _ = userdata;
    _ = result_len;
    _ = result_alignment;
    _ = context;
    _ = context_alignment;
    _ = start;
    unimplemented("concurrent") catch {};
    return error.ConcurrencyUnavailable;
}

fn await(
    userdata: ?*anyopaque,
    any_future: *std.Io.AnyFuture,
    result: []u8,
    result_alignment: std.mem.Alignment,
) void {
    _ = userdata;
    _ = any_future;
    _ = result;
    _ = result_alignment;
    unimplemented("await") catch {};
}

fn cancel(
    userdata: ?*anyopaque,
    any_future: *std.Io.AnyFuture,
    result: []u8,
    result_alignment: std.mem.Alignment,
) void {
    _ = userdata;
    _ = any_future;
    _ = result;
    _ = result_alignment;
    unimplemented("cancel") catch {};
}

fn groupAsync(
    userdata: ?*anyopaque,
    group: *std.Io.Group,
    context: []const u8,
    context_alignment: std.mem.Alignment,
    start: *const fn (context: *const anyopaque) void,
) void {
    _ = userdata;
    _ = group;
    _ = context;
    _ = context_alignment;
    _ = start;
    unimplemented("groupAsync") catch {};
}

fn groupConcurrent(
    userdata: ?*anyopaque,
    group: *std.Io.Group,
    context: []const u8,
    context_alignment: std.mem.Alignment,
    start: *const fn (context: *const anyopaque) void,
) std.Io.ConcurrentError!void {
    _ = userdata;
    _ = group;
    _ = context;
    _ = context_alignment;
    _ = start;
    unimplemented("groupConcurrent") catch {};
    return error.ConcurrencyUnavailable;
}

fn groupAwait(_: ?*anyopaque, group: *std.Io.Group, token: *anyopaque) std.Io.Cancelable!void {
    _ = group;
    _ = token;
    try unimplemented("groupAwait");
}

fn groupCancel(_: ?*anyopaque, group: *std.Io.Group, token: *anyopaque) void {
    _ = group;
    _ = token;
    unimplemented("groupCancel") catch {};
}

fn recancel(_: ?*anyopaque) void {
    unimplemented("recancel") catch {};
}

fn futexWait(_: ?*anyopaque, ptr: *const u32, expected: u32, timeout: std.Io.Timeout) std.Io.Cancelable!void {
    _ = ptr;
    _ = expected;
    _ = timeout;
    try unimplemented("futexWait");
}
fn futexWaitUncancelable(_: ?*anyopaque, ptr: *const u32, expected: u32) void {
    _ = ptr;
    _ = expected;
    unimplemented("futexWaitUncancelable") catch {};
}
fn futexWake(_: ?*anyopaque, ptr: *const u32, max_waiters: u32) void {
    _ = ptr;
    _ = max_waiters;
    unimplemented("futexWake") catch {};
}

fn batchAwaitAsync(_: ?*anyopaque, b: *std.Io.Batch) std.Io.Cancelable!void {
    _ = b;
    try unimplemented("batch");
}
fn batchAwaitConcurrent(_: ?*anyopaque, b: *std.Io.Batch, timeout: std.Io.Timeout) std.Io.Batch.AwaitConcurrentError!void {
    _ = b;
    _ = timeout;
    try unimplemented("batch");
}
fn batchCancel(_: ?*anyopaque, b: *std.Io.Batch) void {
    _ = b;
    unimplemented("batch") catch {};
}

fn dirCreateDir(_: ?*anyopaque, dir: std.Io.Dir, name: []const u8, perms: std.Io.Dir.Permissions) std.Io.Dir.CreateDirError!void {
    _ = dir;
    _ = name;
    _ = perms;
    try unimplemented("dirCreateDir");
}
fn dirCreateDirPath(_: ?*anyopaque, dir: std.Io.Dir, name: []const u8, perms: std.Io.Dir.Permissions) std.Io.Dir.CreateDirPathError!std.Io.Dir.CreatePathStatus {
    _ = dir;
    _ = name;
    _ = perms;
    try unimplemented("dirCreateDirPath");
}
fn dirCreateDirPathOpen(_: ?*anyopaque, dir: std.Io.Dir, name: []const u8, perms: std.Io.Dir.Permissions, options: std.Io.Dir.OpenOptions) std.Io.Dir.CreateDirPathOpenError!std.Io.Dir {
    _ = dir;
    _ = name;
    _ = perms;
    _ = options;
    try unimplemented("dirCreateDirPathOpen");
}
fn dirOpenDir(_: ?*anyopaque, dir: std.Io.Dir, name: []const u8, options: std.Io.Dir.OpenOptions) std.Io.Dir.OpenError!std.Io.Dir {
    _ = dir;
    _ = name;
    _ = options;
    try unimplemented("dirOpenDir");
}
fn dirStat(_: ?*anyopaque, dir: std.Io.Dir) std.Io.Dir.StatError!std.Io.Dir.Stat {
    _ = dir;
    try unimplemented("dirStat");
}
fn dirStatFile(_: ?*anyopaque, dir: std.Io.Dir, name: []const u8, options: std.Io.Dir.StatFileOptions) std.Io.Dir.StatFileError!std.Io.File.Stat {
    _ = dir;
    _ = name;
    _ = options;
    try unimplemented("dirStatFile");
}
fn dirAccess(_: ?*anyopaque, dir: std.Io.Dir, name: []const u8, options: std.Io.Dir.AccessOptions) std.Io.Dir.AccessError!void {
    _ = dir;
    _ = name;
    _ = options;
    try unimplemented("dirAccess");
}
fn dirCreateFile(_: ?*anyopaque, dir: std.Io.Dir, name: []const u8, options: std.Io.Dir.CreateFileOptions) std.Io.File.OpenError!std.Io.File {
    _ = dir;
    _ = name;
    _ = options;
    try unimplemented("dirCreateFile");
}
fn dirCreateFileAtomic(_: ?*anyopaque, dir: std.Io.Dir, name: []const u8, options: std.Io.Dir.CreateFileAtomicOptions) std.Io.Dir.CreateFileAtomicError!std.Io.File.Atomic {
    _ = dir;
    _ = name;
    _ = options;
    try unimplemented("dirCreateFileAtomic");
}
fn dirOpenFile(_: ?*anyopaque, dir: std.Io.Dir, name: []const u8, options: std.Io.Dir.OpenFileOptions) std.Io.File.OpenError!std.Io.File {
    _ = dir;
    _ = name;
    _ = options;
    try unimplemented("dirOpenFile");
}
fn dirClose(_: ?*anyopaque, dirs: []const std.Io.Dir) void {
    _ = dirs;
    unimplemented("dirClose") catch {};
}
fn dirRead(_: ?*anyopaque, reader: *std.Io.Dir.Reader, entries: []std.Io.Dir.Entry) std.Io.Dir.Reader.Error!usize {
    _ = reader;
    _ = entries;
    try unimplemented("dirRead");
}
fn dirRealPath(_: ?*anyopaque, dir: std.Io.Dir, out_buffer: []u8) std.Io.Dir.RealPathError!usize {
    _ = dir;
    _ = out_buffer;
    try unimplemented("dirRealPath");
}
fn dirRealPathFile(_: ?*anyopaque, dir: std.Io.Dir, path_name: []const u8, out_buffer: []u8) std.Io.Dir.RealPathFileError!usize {
    _ = dir;
    _ = path_name;
    _ = out_buffer;
    try unimplemented("dirRealPathFile");
}
fn dirDeleteFile(_: ?*anyopaque, dir: std.Io.Dir, name: []const u8) std.Io.Dir.DeleteFileError!void {
    _ = dir;
    _ = name;
    try unimplemented("dirDeleteFile");
}
fn dirDeleteDir(_: ?*anyopaque, dir: std.Io.Dir, name: []const u8) std.Io.Dir.DeleteDirError!void {
    _ = dir;
    _ = name;
    try unimplemented("dirDeleteDir");
}
fn dirRename(_: ?*anyopaque, old_dir: std.Io.Dir, old_sub_path: []const u8, new_dir: std.Io.Dir, new_sub_path: []const u8) std.Io.Dir.RenameError!void {
    _ = old_dir;
    _ = old_sub_path;
    _ = new_dir;
    _ = new_sub_path;
    try unimplemented("dirRename");
}
fn dirRenamePreserve(_: ?*anyopaque, old_dir: std.Io.Dir, old_sub_path: []const u8, new_dir: std.Io.Dir, new_sub_path: []const u8) std.Io.Dir.RenamePreserveError!void {
    _ = old_dir;
    _ = old_sub_path;
    _ = new_dir;
    _ = new_sub_path;
    try unimplemented("dirRenamePreserve");
}
fn dirSymLink(_: ?*anyopaque, dir: std.Io.Dir, target_path: []const u8, sym_link_path: []const u8, flags: std.Io.Dir.SymLinkFlags) std.Io.Dir.SymLinkError!void {
    _ = dir;
    _ = target_path;
    _ = sym_link_path;
    _ = flags;
    try unimplemented("dirSymLink");
}
fn dirReadLink(_: ?*anyopaque, dir: std.Io.Dir, sub_path: []const u8, buffer: []u8) std.Io.Dir.ReadLinkError!usize {
    _ = dir;
    _ = sub_path;
    _ = buffer;
    try unimplemented("dirReadLink");
}
fn dirSetOwner(_: ?*anyopaque, dir: std.Io.Dir, uid: ?std.Io.File.Uid, gid: ?std.Io.File.Gid) std.Io.Dir.SetOwnerError!void {
    _ = dir;
    _ = uid;
    _ = gid;
    try unimplemented("dirSetOwner");
}
fn dirSetFileOwner(_: ?*anyopaque, dir: std.Io.Dir, name: []const u8, uid: ?std.Io.File.Uid, gid: ?std.Io.File.Gid, options: std.Io.Dir.SetFileOwnerOptions) std.Io.Dir.SetFileOwnerError!void {
    _ = dir;
    _ = name;
    _ = uid;
    _ = gid;
    _ = options;
    try unimplemented("dirSetFileOwner");
}
fn dirSetPermissions(_: ?*anyopaque, dir: std.Io.Dir, perms: std.Io.Dir.Permissions) std.Io.Dir.SetPermissionsError!void {
    _ = dir;
    _ = perms;
    try unimplemented("dirSetPermissions");
}
fn dirSetFilePermissions(_: ?*anyopaque, dir: std.Io.Dir, name: []const u8, perms: std.Io.File.Permissions, options: std.Io.Dir.SetFilePermissionsOptions) std.Io.Dir.SetFilePermissionsError!void {
    _ = dir;
    _ = name;
    _ = perms;
    _ = options;
    try unimplemented("dirSetFilePermissions");
}
fn dirSetTimestamps(_: ?*anyopaque, dir: std.Io.Dir, name: []const u8, options: std.Io.Dir.SetTimestampsOptions) std.Io.Dir.SetTimestampsError!void {
    _ = dir;
    _ = name;
    _ = options;
    try unimplemented("dirSetTimestamps");
}
fn dirHardLink(_: ?*anyopaque, old_dir: std.Io.Dir, old_sub_path: []const u8, new_dir: std.Io.Dir, new_sub_path: []const u8, options: std.Io.Dir.HardLinkOptions) std.Io.Dir.HardLinkError!void {
    _ = old_dir;
    _ = old_sub_path;
    _ = new_dir;
    _ = new_sub_path;
    _ = options;
    try unimplemented("dirHardLink");
}

fn fileStat(_: ?*anyopaque, file: std.Io.File) std.Io.File.StatError!std.Io.File.Stat {
    _ = file;
    try unimplemented("fileStat");
}
fn fileLength(_: ?*anyopaque, file: std.Io.File) std.Io.File.LengthError!u64 {
    _ = file;
    try unimplemented("fileLength");
}
fn fileClose(_: ?*anyopaque, files: []const std.Io.File) void {
    _ = files;
    unimplemented("fileClose") catch {};
}
fn fileWritePositional(_: ?*anyopaque, file: std.Io.File, header: []const u8, data: []const []const u8, splat: usize, offset: u64) std.Io.File.WritePositionalError!usize {
    _ = file;
    _ = header;
    _ = data;
    _ = splat;
    _ = offset;
    try unimplemented("fileWritePositional");
}
fn fileWriteFilePositional(_: ?*anyopaque, file: std.Io.File, header: []const u8, reader: *std.Io.File.Reader, limit: std.Io.Limit, offset: u64) std.Io.File.WriteFilePositionalError!usize {
    _ = file;
    _ = header;
    _ = reader;
    _ = limit;
    _ = offset;
    try unimplemented("fileWriteFilePositional");
}
fn fileWriteFileStreaming(_: ?*anyopaque, file: std.Io.File, header: []const u8, reader: *std.Io.File.Reader, limit: std.Io.Limit) std.Io.File.Writer.WriteFileError!usize {
    _ = file;
    _ = header;
    _ = reader;
    _ = limit;
    try unimplemented("fileWriteFileStreaming");
}
fn fileReadPositional(_: ?*anyopaque, file: std.Io.File, data: []const []u8, offset: u64) std.Io.File.ReadPositionalError!usize {
    _ = file;
    _ = data;
    _ = offset;
    try unimplemented("fileReadPositional");
}
fn fileSeekBy(_: ?*anyopaque, file: std.Io.File, relative_offset: i64) std.Io.File.SeekError!void {
    _ = file;
    _ = relative_offset;
    try unimplemented("fileSeekBy");
}
fn fileSeekTo(_: ?*anyopaque, file: std.Io.File, absolute_offset: u64) std.Io.File.SeekError!void {
    _ = file;
    _ = absolute_offset;
    try unimplemented("fileSeekTo");
}
fn fileSync(_: ?*anyopaque, file: std.Io.File) std.Io.File.SyncError!void {
    _ = file;
    try unimplemented("fileSync");
}
fn fileSetLength(_: ?*anyopaque, file: std.Io.File, len: u64) std.Io.File.SetLengthError!void {
    _ = file;
    _ = len;
    try unimplemented("fileSetLength");
}
fn fileSetOwner(_: ?*anyopaque, file: std.Io.File, uid: ?std.Io.File.Uid, gid: ?std.Io.File.Gid) std.Io.File.SetOwnerError!void {
    _ = file;
    _ = uid;
    _ = gid;
    try unimplemented("fileSetOwner");
}
fn fileSetPermissions(_: ?*anyopaque, file: std.Io.File, perms: std.Io.File.Permissions) std.Io.File.SetPermissionsError!void {
    _ = file;
    _ = perms;
    try unimplemented("fileSetPermissions");
}
fn fileSetTimestamps(_: ?*anyopaque, file: std.Io.File, options: std.Io.File.SetTimestampsOptions) std.Io.File.SetTimestampsError!void {
    _ = file;
    _ = options;
    try unimplemented("fileSetTimestamps");
}
fn fileLock(_: ?*anyopaque, file: std.Io.File, lock: std.Io.File.Lock) std.Io.File.LockError!void {
    _ = file;
    _ = lock;
    try unimplemented("fileLock");
}
fn fileTryLock(_: ?*anyopaque, file: std.Io.File, lock: std.Io.File.Lock) std.Io.File.LockError!bool {
    _ = file;
    _ = lock;
    try unimplemented("fileTryLock");
}
fn fileUnlock(_: ?*anyopaque, file: std.Io.File) void {
    _ = file;
    unimplemented("fileUnlock") catch {};
}
fn fileDowngradeLock(_: ?*anyopaque, file: std.Io.File) std.Io.File.DowngradeLockError!void {
    _ = file;
    try unimplemented("fileDowngradeLock");
}
fn fileRealPath(_: ?*anyopaque, file: std.Io.File, out_buffer: []u8) std.Io.File.RealPathError!usize {
    _ = file;
    _ = out_buffer;
    try unimplemented("fileRealPath");
}
fn fileHardLink(_: ?*anyopaque, file: std.Io.File, dir: std.Io.Dir, name: []const u8, options: std.Io.File.HardLinkOptions) std.Io.File.HardLinkError!void {
    _ = file;
    _ = dir;
    _ = name;
    _ = options;
    try unimplemented("fileHardLink");
}

fn fileMemoryMapCreate(_: ?*anyopaque, file: std.Io.File, options: std.Io.File.MemoryMap.CreateOptions) std.Io.File.MemoryMap.CreateError!std.Io.File.MemoryMap {
    _ = file;
    _ = options;
    try unimplemented("fileMemoryMapCreate");
}
fn fileMemoryMapDestroy(_: ?*anyopaque, mm: *std.Io.File.MemoryMap) void {
    _ = mm;
    unimplemented("fileMemoryMapDestroy") catch {};
}
fn fileMemoryMapSetLength(_: ?*anyopaque, mm: *std.Io.File.MemoryMap, len: usize) std.Io.File.MemoryMap.SetLengthError!void {
    _ = mm;
    _ = len;
    try unimplemented("fileMemoryMapSetLength");
}
fn fileMemoryMapRead(_: ?*anyopaque, mm: *std.Io.File.MemoryMap) std.Io.File.ReadPositionalError!void {
    _ = mm;
    try unimplemented("fileMemoryMapRead");
}
fn fileMemoryMapWrite(_: ?*anyopaque, mm: *std.Io.File.MemoryMap) std.Io.File.WritePositionalError!void {
    _ = mm;
    try unimplemented("fileMemoryMapWrite");
}

fn processExecutableOpen(_: ?*anyopaque, options: std.Io.Dir.OpenFileOptions) std.process.OpenExecutableError!std.Io.File {
    _ = options;
    try unimplemented("processExecutableOpen");
}
fn processExecutablePath(_: ?*anyopaque, buffer: []u8) std.process.ExecutablePathError!usize {
    _ = buffer;
    try unimplemented("processExecutablePath");
}

fn processCurrentPath(_: ?*anyopaque, buffer: []u8) std.process.CurrentPathError!usize {
    _ = buffer;
    try unimplemented("processCurrentPath");
}
fn processSetCurrentDir(_: ?*anyopaque, dir: std.Io.Dir) std.process.SetCurrentDirError!void {
    _ = dir;
    try unimplemented("processSetCurrentDir");
}
fn processSetCurrentPath(_: ?*anyopaque, path: []const u8) std.process.SetCurrentPathError!void {
    _ = path;
    try unimplemented("processSetCurrentPath");
}
fn processReplace(_: ?*anyopaque, options: std.process.ReplaceOptions) std.process.ReplaceError {
    _ = options;
    try unimplemented("processReplace");
}
fn processSpawn(_: ?*anyopaque, options: std.process.SpawnOptions) std.process.SpawnError!std.process.Child {
    _ = options;
    try unimplemented("processSpawn");
}
fn childWait(_: ?*anyopaque, child: *std.process.Child) std.process.Child.WaitError!std.process.Child.Term {
    _ = child;
    try unimplemented("childWait");
}
fn childKill(_: ?*anyopaque, child: *std.process.Child) void {
    _ = child;
    unimplemented("childKill") catch {};
}

fn progressParentFile(_: ?*anyopaque) std.Progress.ParentFileError!std.Io.File {
    unimplemented("progressParentFile") catch {};
    return error.UnsupportedOperation;
}
fn inheritParentDir(_: ?*anyopaque, handle: std.Io.Dir.Handle) std.Io.InheritParentHandleError!std.Io.Dir {
    _ = handle;
    try unimplemented("inheritParentDir");
}
fn inheritParentFile(_: ?*anyopaque, handle: std.Io.File.Handle, flags: std.Io.File.Flags) std.Io.InheritParentHandleError!std.Io.File {
    _ = handle;
    _ = flags;
    try unimplemented("inheritParentFile");
}

fn random(_: ?*anyopaque, buffer: []u8) void {
    _ = buffer;
    unimplemented("random") catch {};
}
fn randomSecure(_: ?*anyopaque, buffer: []u8) std.Io.RandomSecureError!void {
    _ = buffer;
    try unimplemented("randomSecure");
}

fn netListenIp(_: ?*anyopaque, address: *const std.Io.net.IpAddress, options: std.Io.net.IpAddress.ListenOptions) std.Io.net.IpAddress.ListenError!std.Io.net.Socket {
    _ = address;
    _ = options;
    try unimplemented("netListenIp");
}
fn netAccept(_: ?*anyopaque, server: std.Io.net.Socket.Handle, options: std.Io.net.Server.AcceptOptions) std.Io.net.Server.AcceptError!std.Io.net.Socket {
    _ = server;
    _ = options;
    try unimplemented("netAccept");
}
fn netBindIp(_: ?*anyopaque, address: *const std.Io.net.IpAddress, options: std.Io.net.IpAddress.BindOptions) std.Io.net.IpAddress.BindError!std.Io.net.Socket {
    _ = address;
    _ = options;
    try unimplemented("netBindIp");
}
fn netConnectIp(_: ?*anyopaque, address: *const std.Io.net.IpAddress, options: std.Io.net.IpAddress.ConnectOptions) std.Io.net.IpAddress.ConnectError!std.Io.net.Socket {
    _ = address;
    _ = options;
    try unimplemented("netConnectIp");
}
fn netListenUnix(_: ?*anyopaque, address: *const std.Io.net.UnixAddress, options: std.Io.net.UnixAddress.ListenOptions) std.Io.net.UnixAddress.ListenError!std.Io.net.Socket.Handle {
    _ = address;
    _ = options;
    try unimplemented("netListenUnix");
}
fn netConnectUnix(_: ?*anyopaque, address: *const std.Io.net.UnixAddress) std.Io.net.UnixAddress.ConnectError!std.Io.net.Socket.Handle {
    _ = address;
    try unimplemented("netConnectUnix");
}
fn netSocketCreatePair(_: ?*anyopaque, options: std.Io.net.Socket.CreatePairOptions) std.Io.net.Socket.CreatePairError![2]std.Io.net.Socket {
    _ = options;
    try unimplemented("netSocketCreatePair");
}
fn netWriteFile(_: ?*anyopaque, socket: std.Io.net.Socket.Handle, header: []const u8, reader: *std.Io.File.Reader, limit: std.Io.Limit) std.Io.net.Stream.Writer.WriteFileError!usize {
    _ = socket;
    _ = header;
    _ = reader;
    _ = limit;
    try unimplemented("netWriteFile");
}
fn netClose(_: ?*anyopaque, sockets: []const std.Io.net.Socket) void {
    _ = sockets;
    unimplemented("netClose") catch {};
}
fn netShutdown(_: ?*anyopaque, handle: std.Io.net.Socket.Handle, how: std.Io.net.ShutdownHow) std.Io.net.ShutdownError!void {
    _ = handle;
    _ = how;
    try unimplemented("netShutdown");
}
fn netInterfaceNameResolve(_: ?*anyopaque, name: *const std.Io.net.Interface.Name) std.Io.net.Interface.Name.ResolveError!std.Io.net.Interface {
    _ = name;
    try unimplemented("netInterfaceNameResolve");
}
fn netInterfaceName(_: ?*anyopaque, interface: std.Io.net.Interface) std.Io.net.Interface.NameError!std.Io.net.Interface.Name {
    _ = interface;
    try unimplemented("netInterfaceName");
}
fn netLookup(_: ?*anyopaque, hostname: std.Io.net.HostName, queue: *std.Io.Queue(std.Io.net.HostName.LookupResult), options: std.Io.net.HostName.LookupOptions) std.Io.net.HostName.LookupError!void {
    _ = hostname;
    _ = queue;
    _ = options;
    try unimplemented("netLookup");
}

const boot = @import("boot.zig");
const config = @import("config");
const microbe = @import("microbe");
const root = @import("root");
const chip = @import("chip");
const std = @import("std");
