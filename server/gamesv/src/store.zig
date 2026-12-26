pub const ParseAttrsetError = error{
    ReadFailed,
    StreamTooLong,
    InvalidFormat,
    MissingAttributes,
};

pub fn parseAttrset(comptime T: type, reader: *Io.Reader, out: *T) ParseAttrsetError!void {
    const Attr = std.meta.FieldEnum(T);
    var set_attrs: std.EnumSet(Attr) = .empty;

    while (try reader.takeDelimiter('\n')) |line| {
        var parts = std.mem.tokenizeAny(u8, unclrf(line), "= ");
        const attr = parts.next() orelse continue;
        const value = parts.next() orelse return error.InvalidFormat;

        if (std.meta.stringToEnum(Attr, attr)) |attr_tag| switch (attr_tag) {
            inline else => |tag| {
                set_attrs.insert(tag);
                const FieldType = @FieldType(T, @tagName(tag));
                switch (@typeInfo(FieldType)) {
                    .int => {
                        @field(out, @tagName(tag)) = std.fmt.parseInt(FieldType, value, 10) catch
                            return error.InvalidFormat;
                    },
                    .@"struct" => {
                        if (@hasDecl(FieldType, "max_length") and
                            FieldType == common.mem.LimitedString(FieldType.max_length))
                        {
                            @field(out, @tagName(tag)).set(value) catch return error.InvalidFormat;
                            continue;
                        }

                        @compileError("unsupported attribute type: " ++ @typeName(FieldType));
                    },
                    .@"enum" => |e| if (e.is_exhaustive) {
                        @field(out, @tagName(tag)) = std.meta.stringToEnum(FieldType, value) orelse
                            return error.InvalidFormat;
                    } else {
                        const int = std.fmt.parseInt(e.tag_type, value, 10) catch return error.InvalidFormat;
                        @field(out, @tagName(tag)) = @enumFromInt(int);
                    },
                    else => @compileError("unsupported attribute type: " ++ @typeName(FieldType)),
                }
            },
        };
    }

    if (!set_attrs.eql(.full)) return error.MissingAttributes;
}

pub fn writeAttrset(comptime T: type, writer: *Io.Writer, data: *const T) Io.Writer.Error!void {
    inline for (@typeInfo(T).@"struct".fields) |field| {
        try writer.writeAll(field.name ++ " = ");

        switch (@typeInfo(field.type)) {
            .int => try writer.print("{d}\n", .{@field(data, field.name)}),
            .@"struct" => {
                if (@hasDecl(field.type, "max_length") and
                    field.type == common.mem.LimitedString(field.type.max_length))
                {
                    try writer.print("{s}\n", .{@field(data, field.name).view()});
                    continue;
                }

                @compileError("unsupported attribute type: " ++ @typeName(field.type));
            },
            .@"enum" => |e| if (e.is_exhaustive) {
                try writer.print("{s}\n", .{@tagName(@field(data, field.name))});
            } else {
                try writer.print("{d}\n", .{@intFromEnum(@field(data, field.name))});
            },
            else => @compileError("unsupported attribute type: " ++ @typeName(field.type)),
        }
    }

    try writer.flush();
}

pub fn stageAttrset(comptime T: type, batch: *backend.Batch, path: []const u8, attrset: *const T) !void {
    var output: Io.Writer.Allocating = .init(batch.staged.arena.allocator());
    defer output.deinit();
    try writeSchemaHash(T, &output.writer);
    try writeAttrset(T, &output.writer, attrset);
    try batch.put(path, output.written());
}

pub const LoadAttrsetError = Io.Cancelable || error{
    InputOutput,
    NotFound,
    MissingAttributes,
    InvalidFormat,
    StreamTooLong,
    Outdated,
} || std.mem.Allocator.Error;

pub fn loadAttrset(comptime T: type, io: Io, path: []const u8, out: *T) LoadAttrsetError!void {
    const gpa = std.heap.smp_allocator;
    const bytes = try backend.read(io, gpa, path);
    defer gpa.free(bytes);
    var reader = Io.Reader.fixed(bytes);

    const actual_schema = try readSchemaHash(&reader);
    const expected_schema = computeSchemaHash(T);
    if (actual_schema != expected_schema) {
        std.log.err("save schema mismatch in {s}: {x} expected {x}", .{ path, actual_schema, expected_schema });
        return error.Outdated;
    }

    parseAttrset(T, &reader, out) catch |err| return switch (err) {
        error.ReadFailed => error.InputOutput,
        else => |e| e,
    };
}

pub fn stageEnumMap(
    comptime K: type,
    comptime V: type,
    batch: *backend.Batch,
    path: []const u8,
    data: *const std.EnumMap(K, V),
) !void {
    var output: Io.Writer.Allocating = .init(batch.staged.arena.allocator());
    defer output.deinit();
    const writer = &output.writer;

    try writeSchemaHash(struct { key: K, value: V }, writer);
    try writeTsvHeader(V, writer);
    var iterator = @constCast(data).iterator();
    while (iterator.next()) |entry| {
        try writeTsvField(K, writer, entry.key);
        inline for (std.meta.fields(V)) |field|
            try writeTsvField(field.type, writer, @field(entry.value, field.name));
        try writer.writeByte('\n');
    }
    try batch.put(path, output.written());
}

pub fn stageAutoArrayHashMap(
    comptime K: type,
    comptime V: type,
    batch: *backend.Batch,
    path: []const u8,
    data: *const std.array_hash_map.Auto(K, V),
) !void {
    var output: Io.Writer.Allocating = .init(batch.staged.arena.allocator());
    defer output.deinit();
    const writer = &output.writer;

    try writeSchemaHash(struct { key: K, value: V }, writer);
    try writeTsvHeader(V, writer);
    var iterator = @constCast(data).iterator();
    while (iterator.next()) |entry| {
        try writeTsvField(K, writer, entry.key_ptr.*);
        inline for (std.meta.fields(V)) |field|
            try writeTsvField(field.type, writer, @field(entry.value_ptr.*, field.name));
        try writer.writeByte('\n');
    }
    try batch.put(path, output.written());
}

fn writeValue(
    comptime F: type,
    writer: *Io.Writer,
    value: F,
) !void {
    switch (@typeInfo(F)) {
        .int => try writer.print("{d}", .{value}),
        .@"enum" => |e| if (e.is_exhaustive)
            try writer.print("{t}", .{value})
        else
            try writer.print("{d}", .{@intFromEnum(value)}),
        .array => |array| {
            const sep: u8 = switch (@typeInfo(array.child)) {
                .array => ';',
                else => ',',
            };

            for (value, 0..) |elem, i| {
                if (i != 0)
                    try writer.writeByte(sep);

                try writeValue(array.child, writer, elem);
            }
        },
        .@"struct" => |s| {
            if (@hasDecl(F, "max_length") and
                F == common.mem.LimitedString(F.max_length))
            {
                try writer.print("{s}", .{value.view()});
                return;
            }

            if (@hasDecl(F, "toInt")) {
                try writer.print("{d}", .{value.toInt()});
                return;
            }

            if (s.backing_integer) |backing_integer| {
                try writer.print("{d}", .{@as(backing_integer, @bitCast(value))});
                return;
            }

            @compileError("Unsupported field type: " ++ @typeName(F));
        },
        else => @compileError("Unsupported field type: " ++ @typeName(F)),
    }
}

fn writeTsvField(comptime F: type, writer: *Io.Writer, value: F) !void {
    try writeValue(F, writer, value);
    try writer.writeByte('\t');
}

fn writeTsvHeader(comptime V: type, writer: *Io.Writer) !void {
    writer.printAscii("key\t", .{}) catch return error.InputOutput;

    inline for (@typeInfo(V).@"struct".fields) |field| {
        writer.print("{s}\t", .{field.name}) catch return error.InputOutput;
    }

    writer.writeByte('\n') catch return error.InputOutput;
}

fn writeSchemaHash(comptime V: type, writer: *Io.Writer) !void {
    try writer.print("# schema={x:0>16}\n", .{computeSchemaHash(V)});
}

fn readSchemaHash(reader: *Io.Reader) !u64 {
    const prefix = "# schema=";
    const line = (reader.takeDelimiter('\n') catch return error.InvalidFormat) orelse return error.InvalidFormat;
    if (!std.mem.startsWith(u8, line, prefix)) return error.InvalidFormat;
    return std.fmt.parseUnsigned(u64, unclrf(line)[prefix.len..], 16) catch return error.InvalidFormat;
}

const LoadTableError = error{
    InputOutput,
    InvalidFormat,
    NotFound,
    Outdated,
} || Io.Cancelable || std.mem.Allocator.Error;

pub fn loadEnumMap(
    comptime K: type,
    comptime V: type,
    io: Io,
    path: []const u8,
    out: *std.EnumMap(K, V),
) LoadTableError!void {
    const gpa = std.heap.smp_allocator;
    const bytes = try backend.read(io, gpa, path);
    defer gpa.free(bytes);
    var fixed_reader = Io.Reader.fixed(bytes);
    const reader = &fixed_reader;

    const actual_schema = try readSchemaHash(reader);
    const expected_schema = computeSchemaHash(struct { key: K, value: V });
    const Hero = @import("logic.zig").PlayerStore.Hero;
    const is_hero_table = K == Hero.ID and (V == Hero.Item or V == Hero.LegacyItem);
    const previous_roster_schema = @import("proto").is_jp and K == Hero.ID and
        (actual_schema == computeSchemaHashForRoster(struct { key: K, value: V }, .before_1_1) or
            actual_schema == computeSchemaHashForRoster(struct { key: K, value: V }, .before_chiyo));
    const legacy_hero_schema = if (comptime is_hero_table)
        actual_schema == computeSchemaHash(struct { key: Hero.ID, value: Hero.LegacyItem }) or
            actual_schema == 0xb99e44ea63284644 or
            (@import("proto").is_jp and (actual_schema == 0xe4fdc4ba29f8627a or
                actual_schema == computeSchemaHashForRoster(struct { key: Hero.ID, value: Hero.LegacyItem }, .before_1_1) or
                actual_schema == computeSchemaHashForRoster(struct { key: Hero.ID, value: Hero.LegacyItem }, .before_chiyo)))
    else
        false;
    if (actual_schema != expected_schema and !legacy_hero_schema and !previous_roster_schema) {
        std.log.err("save schema mismatch in {s}: {x} expected {x}", .{ path, actual_schema, expected_schema });
        return error.Outdated;
    }

    const header = reader.takeDelimiter('\n') catch return error.InvalidFormat;

    if (header == null) return error.InvalidFormat;
    if (legacy_hero_schema or previous_roster_schema) {
        var columns = std.mem.splitScalar(u8, unclrf(header.?), '\t');
        if (!std.mem.eql(u8, columns.next() orelse "", "key")) return error.InvalidFormat;
        if (legacy_hero_schema) {
            inline for (std.meta.fields(Hero.LegacyItem)) |field| {
                if (!std.mem.eql(u8, columns.next() orelse "", field.name)) return error.InvalidFormat;
            }
        } else {
            inline for (std.meta.fields(V)) |field| {
                if (!std.mem.eql(u8, columns.next() orelse "", field.name)) return error.InvalidFormat;
            }
        }
        if (!std.mem.eql(u8, columns.next() orelse "", "") or columns.next() != null) return error.InvalidFormat;
    }

    while (true) {
        const maybe_line = reader.takeDelimiter('\n') catch return error.InvalidFormat;

        const line = maybe_line orelse break;

        var row = std.mem.splitScalar(u8, unclrf(line), '\t');
        const key = try parseTsvField(K, &row);
        var value: V = undefined;

        inline for (@typeInfo(V).@"struct".fields) |field| {
            @field(value, field.name) = if (comptime V == Hero.Item and std.mem.eql(u8, field.name, "grade"))
                if (legacy_hero_schema) .zero else try parseTsvField(field.type, &row)
            else
                try parseTsvField(field.type, &row);
        }

        out.put(key, value);
    }
}

pub fn loadAutoArrayHashMap(
    comptime K: type,
    comptime V: type,
    gpa: std.mem.Allocator,
    io: Io,
    path: []const u8,
    out: *std.array_hash_map.Auto(K, V),
) LoadTableError!void {
    const bytes = try backend.read(io, gpa, path);
    defer gpa.free(bytes);
    var fixed_reader = Io.Reader.fixed(bytes);
    const reader = &fixed_reader;

    const actual_schema = try readSchemaHash(reader);
    const expected_schema = computeSchemaHash(struct { key: K, value: V });
    const legacy_pet_schema = !@import("proto").is_jp and K == @import("logic.zig").PlayerStore.Pet.ID and V == @import("logic.zig").PlayerStore.Pet.Item and actual_schema == 0x611d226298f74cbd;
    if (actual_schema != expected_schema and !legacy_pet_schema) {
        std.log.err("save schema mismatch in {s}: {x} expected {x}", .{ path, actual_schema, expected_schema });
        return error.Outdated;
    }

    const header = reader.takeDelimiter('\n') catch return error.InvalidFormat;

    if (header == null)
        return error.InvalidFormat;

    while (true) {
        const maybe_line = reader.takeDelimiter('\n') catch return error.InvalidFormat;

        const line = maybe_line orelse break;

        var row = std.mem.splitScalar(u8, unclrf(line), '\t');
        const key = try parseTsvField(K, &row);
        var value: V = undefined;

        inline for (@typeInfo(V).@"struct".fields) |field| {
            @field(value, field.name) = try parseTsvField(field.type, &row);
        }

        try out.put(gpa, key, value);
    }
}

fn parseValue(comptime F: type, text: []const u8) LoadTableError!F {
    switch (@typeInfo(F)) {
        .int => {
            return std.fmt.parseInt(F, text, 10) catch error.InvalidFormat;
        },
        .@"enum" => |e| if (e.is_exhaustive) {
            if (std.meta.stringToEnum(F, text)) |value| return value;
            if (comptime @import("proto").is_jp and F == @import("tables.zig").hero.Id) {
                const aliases = .{
                    .{ "PENG PENG", 101007 }, .{ "TUSHAN XIAOYU", 101010 },
                    .{ "SYMPHORIA TARANDELION", 107001 }, .{ "KATARU", 108005 },
                    .{ "MORWYN HALKON", 109001 }, .{ "SHALLE ENSYS", 109002 },
                    .{ "AGNES", 112002 },
                };
                inline for (aliases) |alias| {
                    if (std.mem.eql(u8, text, alias[0])) return std.enums.fromInt(F, alias[1]) orelse error.InvalidFormat;
                }
            }
            return error.InvalidFormat;
        } else {
            return @enumFromInt(
                std.fmt.parseInt(
                    e.tag_type,
                    text,
                    10,
                ) catch return error.InvalidFormat,
            );
        },
        .array => |array| {
            var result: [array.len]array.child = undefined;

            const sep: u8 = switch (@typeInfo(array.child)) {
                .array => ';',
                else => ',',
            };

            var it = std.mem.splitScalar(u8, text, sep);

            for (0..array.len) |i| {
                result[i] = try parseValue(
                    array.child,
                    it.next() orelse return error.InvalidFormat,
                );
            }

            if (it.next() != null) return error.InvalidFormat;

            return result;
        },
        .@"struct" => |s| {
            if (@hasDecl(F, "max_length") and
                F == common.mem.LimitedString(F.max_length))
            {
                return F.init(text) catch error.InvalidFormat;
            }

            if (@hasDecl(F, "fromInt")) {
                const fn_info = @typeInfo(@TypeOf(@field(F, "fromInt"))).@"fn";

                if (fn_info.params.len == 1) {
                    if (fn_info.params[0].type) |int_type| {
                        return F.fromInt(
                            std.fmt.parseInt(
                                int_type,
                                text,
                                10,
                            ) catch return error.InvalidFormat,
                        );
                    }
                }
            }

            if (s.backing_integer) |backing_integer|
                return @bitCast(
                    std.fmt.parseInt(
                        backing_integer,
                        text,
                        10,
                    ) catch return error.InvalidFormat,
                );

            @compileError("Unsupported field type: " ++ @typeName(F));
        },
        else => @compileError("Unsupported field type: " ++ @typeName(F)),
    }
}

fn parseTsvField(
    comptime F: type,
    row: *std.mem.SplitIterator(u8, .scalar),
) LoadTableError!F {
    const text = row.next() orelse return error.InvalidFormat;

    return parseValue(F, text);
}

const Roster = enum {
    current,
    before_1_1,
    before_chiyo,

    fn omits(roster: Roster, id: u32) bool {
        return switch (id) {
            101012, 101013, 199011, 199012 => roster != .current,
            104001 => roster == .before_chiyo,
            else => false,
        };
    }
};

fn computeSchemaHash(comptime T: type) u64 {
    return computeSchemaHashForRoster(T, .current);
}

fn computeSchemaHashForRoster(comptime T: type, comptime roster: Roster) u64 {
    var h: u64 = 0xcbf29ce484222325;
    hashType(&h, T, roster);
    return h;
}

fn hashType(h: *u64, comptime T: type, comptime roster: Roster) void {
    if (T == @import("tables.zig").hero.Id) {
        const info = @typeInfo(T).@"enum";
        hashStr(h, "azurepro.hero_id.v1");
        hashType(h, info.tag_type, roster);
        const omitted = comptime count: {
            var count: usize = 0;
            for (info.fields) |field| count += @intFromBool(roster.omits(field.value));
            break :count count;
        };
        hashU64(h, info.fields.len - omitted);
        inline for (info.fields) |field| {
            if (comptime !roster.omits(field.value)) {
                hashStr(h, field.name);
                hashU64(h, field.value);
            }
        }
        return;
    }
    if (T == @import("tables.zig").pet_grade.Grade) {
        const info = @typeInfo(T).@"enum";
        hashStr(h, "azurepro.jp.pet_grade.v1");
        hashType(h, info.tag_type, roster);
        hashU64(h, info.fields.len);
        inline for (info.fields) |field| {
            hashStr(h, field.name);
            hashU64(h, field.value);
        }
        return;
    }
    switch (@typeInfo(T)) {
        .@"struct" => |s| {
            hashU64(h, @as(u64, @intCast(s.fields.len)));

            inline for (s.fields) |field| {
                hashStr(h, field.name);
                hashType(h, field.type, roster);
            }
        },
        else => hashStr(h, @typeName(T)),
    }
}

fn hashStr(h: *u64, s: []const u8) void {
    hashU64(h, @as(u64, @intCast(s.len)));
    hashBytes(h, s);
}

fn hashBytes(h: *u64, bytes: []const u8) void {
    for (bytes) |b| {
        h.* ^= b;
        h.* = h.* *% 0x100000001b3;
    }
}

fn hashU64(h: *u64, value: u64) void {
    const bytes = [_]u8{
        @truncate(value >> 0),
        @truncate(value >> 8),
        @truncate(value >> 16),
        @truncate(value >> 24),
        @truncate(value >> 32),
        @truncate(value >> 40),
        @truncate(value >> 48),
        @truncate(value >> 56),
    };
    hashBytes(h, &bytes);
}

fn unclrf(line: []const u8) []const u8 {
    return if (line.len != 0 and line[line.len - 1] == '\r') line[0 .. line.len - 1] else line;
}

pub const backend = @import("store/backend.zig");
pub const Account = @import("store/Account.zig");
pub const player = @import("store/player.zig");

const Io = std.Io;

const logic = @import("logic.zig");
const common = @import("common");
const std = @import("std");
