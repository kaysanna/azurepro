const std = @import("std");
const pb = @import("proto").pb;
const messaging = @import("../messaging.zig");
const store = @import("../store.zig");
const encoding = @import("../encoding.zig");
const catalog = @import("../logic/jp_pet_catalog.zig");
const PlayerStore = @import("../logic/PlayerStore.zig");
const Progress = PlayerStore.WorldProgress;

pub fn petHandbookRewardGet(txn: messaging.Transaction(.CSProtoPetHandbookRewardGet)) !void {
    const player = txn.any.player_store;
    const arena = txn.any.arena;
    var claims: std.ArrayList(Progress.CatalogClaim) = .empty;
    var totals: std.array_hash_map.Auto(u64, u32) = .empty;
    for (catalog.rows, catalog.owned(player)) |entry, measures| {
        if (measures.count == 0) continue;
        const level = catalog.progress(entry, measures).level;
        const claimed = player.world_progress.petCatalogClaimed(entry.pet_id);
        if (claimed >= level) continue;
        try claims.append(arena, .{ .pet_id = entry.pet_id, .level = level });
        for (entry.levels[claimed..level]) |row| {
            for (row.rewards) |item| {
                const item_type, const item_id, const count = item;
                const key = (@as(u64, item_type) << 32) | item_id;
                const total = try totals.getOrPut(arena, key);
                if (total.found_existing) {
                    total.value_ptr.* = std.math.add(u32, total.value_ptr.*, count) catch return txn.respondError(.ReqParamsError);
                } else total.value_ptr.* = count;
            }
        }
    }
    if (claims.items.len == 0) return txn.respondError(.PetHandbookRewardClaimed);

    var rewards: std.ArrayList(Progress.Reward) = try .initCapacity(arena, totals.count());
    var drops: std.ArrayList(pb.CommonItem) = try .initCapacity(arena, totals.count());
    for (totals.keys(), totals.values()) |key, count| {
        const item: Progress.Reward = .{ .item_type = @intCast(key >> 32), .item_id = @truncate(key), .count = count };
        rewards.appendAssumeCapacity(item);
        drops.appendAssumeCapacity(encoding.packInventoryItem(item));
    }

    var candidate = try player.world_progress.clone(txn.any.gpa);
    defer candidate.deinit(txn.any.gpa);
    candidate.applyPetCatalogRewards(txn.any.gpa, claims.items, rewards.items) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return txn.respondError(.ReqParamsError),
    };
    store.player.saveWorldProgressValue(txn.any.io, player.id, &candidate) catch |err| {
        std.log.scoped(.jp_pet_catalog).err("cannot save handbook rewards: {t}", .{err});
        return txn.respondError(.DB);
    };
    std.mem.swap(Progress, &player.world_progress, &candidate);

    const gold = player.world_progress.goldBalance(@intCast(player.basic_info.gold.toInt()));
    try txn.any.send(.CSProtoSyncPlayerData, .{
        .attr_infos = try encoding.packGoldInfo(arena, gold),
        .sbag_infos = try encoding.packInventory(arena, player),
    });
    try sync(txn.any);
    try txn.respond(.{ .reward = .{ .rewards = drops } });
}

pub fn sync(txn: *messaging.AnyTransaction) !void {
    var infos: std.ArrayList(pb.PetHandbookInfo) = .empty;
    for (catalog.rows, catalog.owned(txn.player_store)) |entry, measures| {
        if (measures.count == 0) continue;
        const state = catalog.progress(entry, measures);
        var tasks: std.ArrayList(pb.PetHandbookInvestigate) = try .initCapacity(txn.arena, state.tasks.len);
        for (state.tasks) |task| tasks.appendAssumeCapacity(.{ .task_id = task.id, .count = task.count, .complete = task.complete });
        try infos.append(txn.arena, .{
            .pet_id = entry.pet_id,
            .tasks = tasks,
            .lv = state.level,
            .exp = state.exp,
            .had = true,
            .rewarded_lv = txn.player_store.world_progress.petCatalogClaimed(entry.pet_id),
        });
    }
    try txn.send(.CSProtoPetHandbookInfoSync, .{ .infos = infos });
}
