pub fn gachaData(txn: Transaction(.CSProtoGachaData)) !void {
    try txn.respond(try banners.packAll(txn.any));
}

pub fn gachaDraw(txn: Transaction(.CSProtoGachaDraw)) !void {
    const index = tables.gacha.indexOf(txn.request.pool_id orelse 0) orelse
        return txn.respondError(.GachaPoolIsNotOpen);
    const count = txn.request.draw_count orelse 1;
    if (count == 0 or count > 10) return txn.respondError(.ReqParamsError);

    const banner = tables.gacha.list[index];
    var rolls: [2]u64 = undefined;
    txn.any.io.random(std.mem.asBytes(&rolls));
    var results: std.ArrayList(pb.GachaResult) = try .initCapacity(txn.any.arena, count);
    for (0..count) |position| {
        const left = count - position;
        const item = if (left == 1)
            tables.gacha.pick(banner.top, rolls[0])
        else if (left == 2)
            tables.gacha.pick(banner.middle, rolls[1])
        else
            banner.common;
        results.appendAssumeCapacity(.{
            .main_item = .{
                .item_type = item.type,
                .item_id = item.id,
                .item_num = 1,
                .first_get = false,
            },
            .gacha_surprise = .{ .surprise_type = .SurpriseType_SurpriseTypeUnspecified },
        });
    }
    try txn.respond(.{ .gacha_results = results, .pool_info = try banners.pack(txn.any, index) });
}

pub fn gachaAimTarget(txn: Transaction(.CSProtoGachaAimTarget)) !void {
    const index = tables.gacha.indexOf(txn.request.pool_id orelse 0) orelse
        return txn.respondError(.GachaPoolIsNotOpen);
    txn.any.services.jp_gacha_targets[index] = txn.request.item_id orelse 0;
    try txn.respond(.{ .gacha_pool = (try banners.pack(txn.any, index)).gacha_pool });
}

pub fn gachaHistory(txn: Transaction(.CSProtoGachaHistory)) !void {
    try txn.any.send(.CSProtoGachaHistoryNtf, .{ .total_count = 0, .next_cursor = 0, .has_more = false });
    try txn.respond(.{});
}

pub fn gachaStep(txn: Transaction(.CSProtoGachaStep)) !void {
    try txn.respond(.{ .gachaPool = try banners.packById(txn.any, txn.request.u32) });
}

pub fn gachaUp(txn: Transaction(.CSProtoGachaUp)) !void {
    try txn.respond(.{ .gachaPool = try banners.packById(txn.any, txn.request.u32) });
}

pub fn gachaGetNewPlayerHero(txn: Transaction(.CSProtoGachaGetNewPlayerHero)) !void {
    try txn.respond(.{ .gachaPool = try banners.packById(txn.any, txn.request.pool_id) });
}

const banners = @import("jp_gacha_banners.zig");
const Transaction = messaging.Transaction;
const messaging = @import("../messaging.zig");
const tables = @import("../tables.zig");
const proto = @import("proto");
const pb = proto.pb;
const std = @import("std");
