const open_from = 1;
const open_until = 4_102_444_800;

pub fn sync(any: *AnyTransaction) !void {
    var windows: std.ArrayList(pb.CommonTimeId) = try .initCapacity(any.arena, tables.gacha.list.len);
    for (tables.gacha.list) |banner| windows.appendAssumeCapacity(.{
        .time_id = banner.time_id,
        .start_time = open_from,
        .end_time = open_until,
    });
    try any.send(.CSProtoSyncCommonTimeConf, .{ .data_list = windows });
    try any.send(.CSProtoGachaData, try packAll(any));
}

pub fn packAll(any: *AnyTransaction) !pb.SCGetGachaInfo {
    var banners: std.ArrayList(pb.GachaPoolInfo) = try .initCapacity(any.arena, tables.gacha.list.len);
    for (0..tables.gacha.list.len) |index| banners.appendAssumeCapacity(try pack(any, index));
    return .{ .gacha_pools = banners };
}

pub fn pack(any: *AnyTransaction, index: usize) !pb.GachaPoolInfo {
    var pool: pb.GachaPool = .{ .pool_id = tables.gacha.list[index].id, .pool_draw_count = 0 };
    const target = any.services.jp_gacha_targets[index];
    if (target != 0) try pool.aimed_item_ids.append(any.arena, target);
    return .{ .gacha_pool = pool };
}

pub fn packById(any: *AnyTransaction, id: ?u32) !?pb.GachaPool {
    const index = tables.gacha.indexOf(id orelse 0) orelse return null;
    return (try pack(any, index)).gacha_pool;
}

const AnyTransaction = messaging.AnyTransaction;
const messaging = @import("../messaging.zig");
const tables = @import("../tables.zig");
const proto = @import("proto");
const pb = proto.pb;
const std = @import("std");
