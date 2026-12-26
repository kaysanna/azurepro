const std = @import("std");

pub const Error = std.mem.Allocator.Error || error{ InvalidBlock, OutputTooLarge };

pub fn decode(allocator: std.mem.Allocator, input: []const u8, max_output: usize) Error!std.ArrayList(u8) {
    var output: std.ArrayList(u8) = .empty;
    errdefer output.deinit(allocator);
    var cursor: usize = 0;

    while (cursor < input.len) {
        const token = input[cursor];
        cursor += 1;

        const literal_len = try readLength(input, &cursor, token >> 4);
        if (literal_len > input.len - cursor) return error.InvalidBlock;
        const literals = try extend(&output, allocator, literal_len, max_output);
        @memcpy(literals, input[cursor..][0..literal_len]);
        cursor += literal_len;
        if (cursor == input.len) return output;

        if (input.len - cursor < 2) return error.InvalidBlock;
        const distance = std.mem.readInt(u16, input[cursor..][0..2], .little);
        cursor += 2;
        if (distance == 0 or distance > output.items.len) return error.InvalidBlock;

        const match_len = std.math.add(usize, 4, try readLength(input, &cursor, token & 0xf)) catch
            return error.OutputTooLarge;
        const match_start = output.items.len;
        _ = try extend(&output, allocator, match_len, max_output);
        for (match_start..output.items.len) |i| output.items[i] = output.items[i - distance];
    }
    return error.InvalidBlock;
}

fn readLength(input: []const u8, cursor: *usize, initial: u8) Error!usize {
    var length: usize = initial;
    if (initial != 0xf) return length;
    while (cursor.* < input.len) {
        const extra = input[cursor.*];
        cursor.* += 1;
        length = std.math.add(usize, length, extra) catch return error.OutputTooLarge;
        if (extra != 255) return length;
    }
    return error.InvalidBlock;
}

fn extend(output: *std.ArrayList(u8), allocator: std.mem.Allocator, count: usize, max_output: usize) Error![]u8 {
    if (count > max_output - output.items.len) return error.OutputTooLarge;
    const required = output.items.len + count;
    if (required > output.capacity) {
        const reserve = @max(required, @min(max_output, output.capacity *| 2));
        try output.ensureTotalCapacityPrecise(allocator, reserve);
    }
    return output.addManyAsSliceAssumeCapacity(count);
}
