const std = @import("std");
const proto = @import("proto");
const pb = proto.pb;
const messaging = @import("../messaging.zig");
const AnyTransaction = messaging.AnyTransaction;
const Transaction = messaging.Transaction;
const store = @import("../store.zig");
const encoding = @import("../encoding.zig");
const Progress = @import("../logic/PlayerStore/WorldProgress.zig");
const catalog = @import("../logic/jp_endgame_rewards.zig");
const grading = @import("../logic/jp_hero_grading.zig");
const flow = @import("jp_endgame_flow.zig");
const log = std.log.scoped(.jp_endgame);
const mode: pb.AbyssModeType = .AbyssModeType_AbyssModeRotation;

pub fn data(txn: Transaction(.CSProtoAbyssData)) !void {
    try txn.respond(.{});
    try flow.sendData(txn.any);
}

pub fn passReward(txn: Transaction(.CSProtoAbyssGetPassReward)) !void {
    const progress = &txn.any.player_store.world_progress;
    if (!try claim(txn, .pass)) return;
    var levels: std.ArrayList(pb.AbyssLevelInfo) = try .initCapacity(txn.any.arena, catalog.rows.len);
    for (catalog.rows) |row| levels.appendAssumeCapacity(levelInfo(progress, row.level));
    try txn.respond(.{ .mode = mode, .level_info = levels });
}

pub fn starReward(txn: Transaction(.CSProtoAbyssGetStarReward)) !void {
    const progress = &txn.any.player_store.world_progress;
    if (!try claim(txn, .star)) return;
    try txn.respond(.{ .mode = mode, .reward_info = try starRewardInfo(txn.any.arena, progress) });
}

fn claim(txn: anytype, kind: Progress.EndgameRewardKind) messaging.HandlerError!bool {
    if (txn.request.mode != mode) {
        try txn.respondError(.AbyssInvalidMode);
        return false;
    }
    const player = txn.any.player_store;
    const gpa = txn.any.gpa;
    const arena = txn.any.arena;
    var candidate = try player.world_progress.clone(gpa);
    defer candidate.deinit(gpa);
    const claimed = candidate.claimEndgameRewards(gpa, kind) catch |err| {
        if (err == error.OutOfMemory) return error.OutOfMemory;
        log.err("cannot grant Abyss rewards: {t}", .{err});
        try txn.respondError(.ReqParamsError);
        return false;
    };
    if (!claimed) {
        try txn.respondError(if (kind == .pass) .AbyssPassedRewardAlready else .AbyssStarRewardAlready);
        return false;
    }

    const new_dress = candidate.itemCount(Progress.profile_dress_type, catalog.profile_dress_id) !=
        player.world_progress.itemCount(Progress.profile_dress_type, catalog.profile_dress_id);
    const dress_ids: std.ArrayList(u32) = if (new_dress) try grading.profileDressIds(arena, &candidate) else .empty;
    save(txn.any, &candidate) catch |err| switch (err) {
        error.Canceled => return error.Canceled,
        error.OutOfMemory => return error.OutOfMemory,
        else => {
            try txn.respondError(.DB);
            return false;
        },
    };
    try txn.any.send(.CSProtoSyncPlayerData, .{
        .attr_infos = try encoding.packPlayerWallet(arena, player),
        .sbag_infos = try encoding.packInventory(arena, player),
    });
    if (new_dress) try txn.any.send(.CSProtoPlayerCardDressInfo, .{ .id = dress_ids });
    return true;
}

pub fn recordClear(txn: *AnyTransaction, level: u32, elapsed_seconds: u32) messaging.HandlerError!void {
    const progress = &txn.player_store.world_progress;
    const previous = progress.endgameClear(level);
    if (previous.passed and previous.seconds <= elapsed_seconds) return;
    var candidate = try progress.clone(txn.gpa);
    defer candidate.deinit(txn.gpa);
    const changed = candidate.recordEndgameClear(txn.gpa, level, elapsed_seconds) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.InvalidProgress => {
            log.err("invalid Abyss clear for level {d} at {d}s", .{ level, elapsed_seconds });
            return error.WriteFailed;
        },
    };
    if (!changed) return;
    save(txn, &candidate) catch |err| switch (err) {
        error.Canceled => return error.Canceled,
        error.OutOfMemory => return error.OutOfMemory,
        else => return error.WriteFailed,
    };
}

fn save(txn: *AnyTransaction, candidate: *Progress) store.player.SaveError!void {
    const player = txn.player_store;
    store.player.saveWorldProgressValue(txn.io, player.id, candidate) catch |err| {
        log.err("cannot save Abyss progress: {t}", .{err});
        return err;
    };
    std.mem.swap(Progress, &player.world_progress, candidate);
}

pub fn levelInfo(progress: *const Progress, level: u32) pb.AbyssLevelInfo {
    const clear = progress.endgameClear(level);
    return .{
        .cur_level = level,
        .star_num = clear.stars,
        .passed = clear.passed,
        .pass_level_reward_flag = clear.pass_reward_claimed,
    };
}

pub fn starRewardInfo(arena: std.mem.Allocator, progress: *const Progress) !pb.AbyssStarRewardInfo {
    var rewards: std.ArrayList(pb.AbyssStarRewardNode) = try .initCapacity(arena, catalog.rows.len);
    for (catalog.rows) |row| rewards.appendAssumeCapacity(.{
        .stage_num = row.star_requirement,
        .reward_flag = progress.endgameStarRewardClaimed(row.level),
    });
    return .{ .reward_list = rewards };
}

pub fn totalStars(progress: *const Progress) u32 {
    return progress.endgameTotalStars();
}
