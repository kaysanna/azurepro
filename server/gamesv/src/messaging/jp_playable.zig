const PST_START = 1;

pub fn getSaveData(txn: Transaction(.CSProtoPlayableGetSaveData)) !void {
    log.debug("playable save data requested for {d} play ids; none kept", .{txn.request.play_ids.items.len});
    try txn.respond(.{});
}

pub fn uploadSaveData(txn: Transaction(.CSProtoPlayableUploadSaveData)) !void {
    log.debug("playable save upload of {d} entries dropped", .{txn.request.save_data.items.len});
    try txn.respond(.{ .key_id = txn.request.key_id });
}

pub fn start(txn: Transaction(.CSProtoPlayableStart)) !void {
    const play_id = txn.request.playId orelse 0;
    log.info("playable start {d}", .{play_id});
    try txn.respond(.{});
    var buf: [1]pb.PlayableData = undefined;
    var plays: std.ArrayList(pb.PlayableData) = .initBuffer(&buf);
    plays.appendAssumeCapacity(.{ .play_id = play_id, .status = PST_START });
    try txn.any.send(.CSProtoPlayableSync, .{ .plays = plays });
}

pub fn step(txn: Transaction(.CSProtoPlayableStep)) !void {
    const play_id = txn.request.playId orelse 0;
    log.info("playable step {d} -> {d}", .{ play_id, txn.request.finish_step orelse 0 });
    try txn.respond(.{
        .play = .{
            .play_id = play_id,
            .finish_step = txn.request.finish_step,
            .sub_datas = txn.request.sub_datas,
            .status = PST_START,
        },
        .pos = txn.request.pos,
    });
}

pub fn finish(txn: Transaction(.CSProtoPlayableFinish)) !void {
    const play_id = txn.request.playId orelse 0;
    log.info("playable finish {d}", .{play_id});
    try txn.respond(.{ .playId = play_id, .pos = txn.request.pos });
    var buf: [1]u32 = undefined;
    var finished: std.ArrayList(u32) = .initBuffer(&buf);
    finished.appendAssumeCapacity(play_id);
    try txn.any.send(.CSProtoPlayableSync, .{ .finish_plays = finished });
}

pub fn cancel(txn: Transaction(.CSProtoPlayableCancel)) !void {
    log.info("playable cancel {d}", .{txn.request.playId orelse 0});
    try txn.respond(.{});
}

pub fn resetPosition(txn: Transaction(.CSProtoPlayableResetPosition)) !void {
    log.info("playable reset position {d}", .{txn.request.play_id orelse 0});
    try txn.respond(.{});
}

pub fn scoreReward(txn: Transaction(.CSProtoPlayableScoreReward)) !void {
    try txn.respond(.{ .play_id = txn.request.play_id });
}

const Transaction = messaging.Transaction;
const messaging = @import("../messaging.zig");
const pb = @import("proto").pb;
const std = @import("std");
const log = std.log.scoped(.playable);
