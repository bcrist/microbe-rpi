pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();

    var arg_iter = try init.minimal.args.iterateAllocator(arena);
    defer arg_iter.deinit();
    std.debug.assert(arg_iter.skip());
    const input_path = arg_iter.next() orelse return error.ExpectedInputPath;
    const output_path = arg_iter.next() orelse return error.ExpectedOutputPath;
    const cdif_path = arg_iter.next() orelse return error.ExpectedCdifPath;
    const cdif_header_offset_str = arg_iter.next() orelse return error.ExpectedCdifHeaderOffset;
    const cdif_header_offset = try std.fmt.parseUnsigned(u32, cdif_header_offset_str, 0);

    const file_contents = try std.Io.Dir.cwd().readFileAlloc(init.io, input_path, arena, .unlimited);
    const cdif_contents = try std.Io.Dir.cwd().readFileAlloc(init.io, cdif_path, arena, .unlimited);

    if (cdif_header_offset + @sizeOf(CDIF_Header) > file_contents.len) {
        log.err("Invalid CDIF header offset: {} (expected <= {})", .{
            cdif_header_offset,
            file_contents.len - @sizeOf(CDIF_Header),
        });
        std.process.exit(1);
    }

    const align_offset: usize = std.mem.alignForward(usize, file_contents.len, 4) - file_contents.len;

    const cdif_length = cdif_contents.len - @sizeOf(CDIF_Header);
    const cdif_without_header = cdif_contents[0..cdif_length];

    var cdif_header: CDIF_Header = undefined;
    @memcpy(std.mem.asBytes(&cdif_header), cdif_contents[cdif_length..]);
    const header_ptr_adjust: u32 = @intCast(0x1000_0000 + file_contents.len + align_offset);
    cdif_header.strings_ptr += header_ptr_adjust;
    cdif_header.eval_ptr += header_ptr_adjust;
    cdif_header.regions_ptr += header_ptr_adjust;

    const buffer = try arena.alloc(u8, file_contents.len + align_offset + cdif_without_header.len);
    var writer = std.Io.Writer.fixed(buffer);
    writer.writeAll(file_contents) catch unreachable;
    writer.splatByteAll(0, align_offset) catch unreachable;
    writer.writeAll(cdif_without_header) catch unreachable;

    @memcpy(writer.buffer[cdif_header_offset..][0..@sizeOf(CDIF_Header)], std.mem.asBytes(&cdif_header));

    try std.Io.Dir.cwd().writeFile(init.io, .{
        .sub_path = output_path,
        .data = writer.buffered(),
    });
}

const CDIF_Header = extern struct {
    strings_ptr: u32,
    eval_ptr: u32,
    regions_ptr: u32,
    n_regions: u32,
};

const log = std.log.scoped(.boot2_checksum);

const std = @import("std");
