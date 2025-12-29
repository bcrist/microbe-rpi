pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();

    var arg_iter = try init.minimal.args.iterateAllocator(arena);
    defer arg_iter.deinit();
    std.debug.assert(arg_iter.skip());
    const input_path = arg_iter.next() orelse return error.ExpectedInputPath;
    const output_path = arg_iter.next() orelse return error.ExpectedOutputPath;

    while (arg_iter.next()) |arg| {
        log.err("Unrecognized command line argument: {q}", .{arg});
    }

    const file_contents = try std.Io.Dir.cwd().readFileAlloc(init.io, input_path, arena, .unlimited);

    if (file_contents.len < 252) {
        log.err("input binary too small; expected >= 252 bytes in {s}", .{input_path});
        return error.InvalidBinary;
    }

    const raw_boot2 = file_contents[0..252];
    const crc_impl = std.hash.crc.@"CRC-32/MPEG-2";
    const crc = crc_impl.hash(raw_boot2);
    var crc_reader = std.Io.Reader.fixed(file_contents[252..256]);

    const previous_crc = try crc_reader.takeInt(u32, .little);
    if (previous_crc != crc) {
        log.info("Replacing boot2 checksum: {X} -> {X}", .{ previous_crc, crc });
    }

    var crc_writer = std.Io.Writer.fixed(file_contents[252..256]);
    try crc_writer.writeInt(u32, crc, .little);

    try std.Io.Dir.cwd().writeFile(init.io, .{
        .sub_path = output_path,
        .data = file_contents,
    });
}

const log = std.log.scoped(.boot2_checksum);

const std = @import("std");
