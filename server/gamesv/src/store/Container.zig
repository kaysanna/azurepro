const std = @import("std");
const Io = std.Io;
const Allocator = std.mem.Allocator;
const Sha256 = std.crypto.hash.sha2.Sha256;
const Snapshot = @This();

pub const magic = "AZUPSAVE";
pub const version = 1;
pub const revision = 3_075_915;
pub const header_len = 64;
pub const max_payload = 64 * 1024 * 1024;
pub const max_records = 4096;
pub const max_path = 1024;
pub const max_account = 127;

arena: std.heap.ArenaAllocator,
records: std.StringHashMapUnmanaged([]const u8) = .empty,
preferred: []const u8 = "azure",

pub fn init(gpa: Allocator) Snapshot {
    return .{ .arena = .init(gpa) };
}

pub fn deinit(self: *Snapshot) void {
    self.arena.deinit();
}

pub fn put(self: *Snapshot, path: []const u8, bytes: []const u8) !void {
    if (!validPath(path)) return error.InvalidRecordPath;
    const gpa = self.arena.allocator();
    if (self.records.getPtr(path)) |entry| {
        const replacement = try gpa.dupe(u8, bytes);
        gpa.free(entry.*);
        entry.* = replacement;
    } else {
        if (self.records.count() == max_records) return error.SaveTooLarge;
        try self.records.put(gpa, try gpa.dupe(u8, path), try gpa.dupe(u8, bytes));
    }
}

pub fn clone(self: *const Snapshot, gpa: Allocator) !Snapshot {
    var copy: Snapshot = .init(gpa);
    errdefer copy.deinit();
    copy.preferred = try copy.arena.allocator().dupe(u8, self.preferred);
    try copy.records.ensureTotalCapacity(copy.arena.allocator(), self.records.count());
    var items = self.records.iterator();
    while (items.next()) |item| try copy.put(item.key_ptr.*, item.value_ptr.*);
    return copy;
}

pub fn validAccount(account: []const u8) bool {
    if (account.len == 0 or account.len > max_account) return false;
    for (account) |c| if (!std.ascii.isAlphanumeric(c) and c != '-' and c != '_') return false;
    return !isDeviceName(account);
}

const alias_prefix = "account/by-open-id/";
const player_prefix = "player/by-id/";

fn isDeviceName(segment: []const u8) bool {
    const base = segment[0..std.mem.indexOfScalar(u8, segment, '.') orelse segment.len];
    for ([_][]const u8{ "CON", "PRN", "AUX", "NUL" }) |reserved| {
        if (std.ascii.eqlIgnoreCase(base, reserved)) return true;
    }
    return base.len == 4 and base[3] >= '0' and base[3] <= '9' and
        (std.ascii.eqlIgnoreCase(base[0..3], "COM") or std.ascii.eqlIgnoreCase(base[0..3], "LPT"));
}

fn validSegment(segment: []const u8) bool {
    if (segment.len == 0 or segment[segment.len - 1] == '.' or isDeviceName(segment)) return false;
    for (segment) |c| if (!std.ascii.isAlphanumeric(c) and c != '-' and c != '_' and c != '.') return false;
    return true;
}

pub fn validPath(path: []const u8) bool {
    if (path.len > max_path) return false;
    if (std.mem.eql(u8, path, "account/counter")) return true;
    if (std.mem.startsWith(u8, path, alias_prefix)) return validAccount(path[alias_prefix.len..]);
    if (!std.mem.startsWith(u8, path, player_prefix)) return false;
    const suffix = path[player_prefix.len..];
    const split = std.mem.indexOfScalar(u8, suffix, '/') orelse return false;
    if (split == 0 or suffix[0] == '0') return false;
    _ = std.fmt.parseUnsigned(u32, suffix[0..split], 10) catch return false;
    for (suffix[0..split]) |c| if (!std.ascii.isDigit(c)) return false;
    var segments = std.mem.splitScalar(u8, suffix[split + 1 ..], '/');
    while (segments.next()) |segment| if (!validSegment(segment)) return false;
    return true;
}

pub fn accountPlayerId(bytes: []const u8) !u32 {
    const key, const value = blk: {
        const eq = std.mem.indexOfScalar(u8, bytes, '=') orelse return error.InvalidAccountRecord;
        break :blk .{ std.mem.trim(u8, bytes[0..eq], " \t\r\n"), std.mem.trim(u8, bytes[eq + 1 ..], " \t\r\n") };
    };
    if (!std.mem.eql(u8, key, "player_id")) return error.InvalidAccountRecord;
    if (value.len == 0) return error.InvalidAccountRecord;
    for (value) |c| if (!std.ascii.isDigit(c)) return error.InvalidAccountRecord;
    const id = std.fmt.parseUnsigned(u32, value, 10) catch return error.InvalidAccountRecord;
    if (id == 0) return error.InvalidAccountRecord;
    return id;
}

pub fn nextPlayerId(self: *const Snapshot) !u32 {
    var next: u32 = 1;
    if (self.records.get("account/counter")) |bytes| {
        const value = std.mem.trim(u8, bytes, " \t\r\n");
        for (value) |c| if (!std.ascii.isDigit(c)) return error.InvalidAccountRecord;
        next = std.fmt.parseUnsigned(u32, value, 10) catch return error.InvalidAccountRecord;
    }
    var iter = self.records.iterator();
    while (iter.next()) |entry| {
        const path = entry.key_ptr.*;
        const id = if (std.mem.startsWith(u8, path, alias_prefix))
            try accountPlayerId(entry.value_ptr.*)
        else if (std.mem.startsWith(u8, path, player_prefix)) blk: {
            const tail = path[player_prefix.len..];
            break :blk try std.fmt.parseUnsigned(u32, tail[0 .. std.mem.indexOfScalar(u8, tail, '/').?], 10);
        } else continue;
        if (id >= next) next = std.math.add(u32, id, 1) catch return error.PlayerIdExhausted;
    }
    if (next == 0) return error.InvalidAccountRecord;
    return next;
}

pub fn choosePreferred(self: *Snapshot, requested: []const u8) !void {
    var first: ?[]const u8 = null;
    var azure = false;
    var requested_exists = false;
    var iter = self.records.keyIterator();
    while (iter.next()) |key| {
        if (!std.mem.startsWith(u8, key.*, alias_prefix)) continue;
        const alias = key.*[alias_prefix.len..];
        if (first == null or std.mem.lessThan(u8, alias, first.?)) first = alias;
        azure = azure or std.mem.eql(u8, alias, "azure");
        requested_exists = requested_exists or std.mem.eql(u8, alias, requested);
    }
    const selected = if (requested_exists or first == null) requested else if (azure) "azure" else first.?;
    if (!validAccount(selected)) return error.InvalidAccountRecord;
    self.preferred = try self.arena.allocator().dupe(u8, selected);
}

pub fn validate(self: *const Snapshot) !void {
    if (!validAccount(self.preferred)) return error.InvalidAccountRecord;
    var alias_count: usize = 0;
    var iter = self.records.iterator();
    while (iter.next()) |entry| {
        const path = entry.key_ptr.*;
        if (std.mem.startsWith(u8, path, alias_prefix)) {
            alias_count += 1;
            _ = try accountPlayerId(entry.value_ptr.*);
        } else if (std.mem.startsWith(u8, path, player_prefix)) {
            const id_end = player_prefix.len + std.mem.indexOfScalar(u8, path[player_prefix.len..], '/').?;
            var name: [80]u8 = undefined;
            const basic = try std.fmt.bufPrint(&name, "{s}/basicinfo", .{path[0..id_end]});
            if (!self.records.contains(basic)) return error.InvalidAccountRecord;
        }
    }
    if (alias_count != 0) {
        var name: [alias_prefix.len + max_account]u8 = undefined;
        const preferred = try std.fmt.bufPrint(&name, alias_prefix ++ "{s}", .{self.preferred});
        if (!self.records.contains(preferred)) return error.InvalidAccountRecord;
    }
    if (self.records.get("account/counter")) |bytes| {
        const value = std.mem.trim(u8, bytes, " \t\r\n");
        for (value) |c| if (!std.ascii.isDigit(c)) return error.InvalidAccountRecord;
        const counter = std.fmt.parseUnsigned(u32, value, 10) catch return error.InvalidAccountRecord;
        if (counter == 0) return error.InvalidAccountRecord;
    }
}

pub fn checksum(bytes: []const u8) ![32]u8 {
    if (bytes.len < header_len or !std.mem.eql(u8, bytes[0..8], magic)) return error.InvalidSave;
    if (std.mem.readInt(u32, bytes[8..12], .little) != version) return error.UnsupportedSaveVersion;
    if (std.mem.readInt(u32, bytes[12..16], .little) != revision) return error.UnsupportedSaveRevision;
    if (std.mem.readInt(u16, bytes[22..24], .little) != 0) return error.InvalidSave;
    const payload_len = std.mem.readInt(u64, bytes[24..32], .little);
    if (payload_len > max_payload or bytes.len - header_len != payload_len) return error.InvalidSave;
    var digest: [32]u8 = undefined;
    var hasher = Sha256.init(.{});
    hasher.update(bytes[0..32]);
    hasher.update(bytes[header_len..]);
    hasher.final(&digest);
    if (!std.mem.eql(u8, &digest, bytes[32..64])) return error.SaveChecksumMismatch;
    return digest;
}

pub fn decode(gpa: Allocator, bytes: []const u8) !Snapshot {
    _ = try checksum(bytes);
    const count = std.mem.readInt(u32, bytes[16..20], .little);
    const preferred_len = std.mem.readInt(u16, bytes[20..22], .little);
    if (count > max_records or preferred_len > max_account or preferred_len > bytes.len - header_len)
        return error.InvalidSave;
    var result: Snapshot = .init(gpa);
    errdefer result.deinit();
    var rest = bytes[header_len..];
    result.preferred = try result.arena.allocator().dupe(u8, rest[0..preferred_len]);
    rest = rest[preferred_len..];
    var previous: []const u8 = "";
    for (0..count) |_| {
        if (rest.len < 10) return error.InvalidSave;
        const name_len = std.mem.readInt(u16, rest[0..2], .little);
        const data_len = std.mem.readInt(u64, rest[2..10], .little);
        rest = rest[10..];
        if (name_len == 0 or name_len > max_path or name_len > rest.len or data_len > rest.len - name_len)
            return error.InvalidSave;
        const path = rest[0..name_len];
        if (!std.mem.lessThan(u8, previous, path)) return error.InvalidSave;
        rest = rest[name_len..];
        try result.put(path, rest[0..@intCast(data_len)]);
        rest = rest[@intCast(data_len)..];
        previous = path;
    }
    if (rest.len != 0) return error.InvalidSave;
    try result.validate();
    return result;
}

fn lessThan(_: void, a: []const u8, b: []const u8) bool {
    return std.mem.lessThan(u8, a, b);
}

pub fn encode(self: *const Snapshot, gpa: Allocator) ![]u8 {
    try self.validate();
    const keys = try gpa.alloc([]const u8, self.records.count());
    defer gpa.free(keys);
    var iter = self.records.keyIterator();
    var payload_len = self.preferred.len;
    for (keys) |*key| {
        key.* = iter.next().?.*;
        const size = self.records.get(key.*).?.len;
        if (size > max_payload - payload_len or 10 + key.len > max_payload - payload_len - size)
            return error.SaveTooLarge;
        payload_len += 10 + key.len + size;
    }
    std.mem.sort([]const u8, keys, {}, lessThan);
    const bytes = try gpa.alloc(u8, header_len + payload_len);
    errdefer gpa.free(bytes);
    var writer = Io.Writer.fixed(bytes);
    try writer.writeAll(magic);
    try writer.writeInt(u32, version, .little);
    try writer.writeInt(u32, revision, .little);
    try writer.writeInt(u32, @intCast(keys.len), .little);
    try writer.writeInt(u16, @intCast(self.preferred.len), .little);
    try writer.writeInt(u16, 0, .little);
    try writer.writeInt(u64, @intCast(payload_len), .little);
    try writer.splatByteAll(0, 32);
    try writer.writeAll(self.preferred);
    for (keys) |key| {
        const data = self.records.get(key).?;
        try writer.writeInt(u16, @intCast(key.len), .little);
        try writer.writeInt(u64, @intCast(data.len), .little);
        try writer.writeAll(key);
        try writer.writeAll(data);
    }
    std.debug.assert(writer.end == bytes.len);
    var hasher = Sha256.init(.{});
    hasher.update(bytes[0..32]);
    hasher.update(bytes[header_len..]);
    hasher.final(bytes[32..64]);
    return bytes;
}
