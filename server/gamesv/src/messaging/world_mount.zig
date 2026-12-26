pub fn worldMapPlayerStatus(txn: Transaction(.CSProtoWorldMapPlayerStatus)) !void {
    const log = std.log.scoped(.CSProtoWorldMapPlayerStatus);

    const status = std.enums.fromInt(
        pb.WorldMapPlayerStatusType,
        txn.request.status orelse return txn.respondError(.ParamError),
    ) orelse return txn.respondError(.ParamError);

    if (comptime proto.is_jp) {
        if (status == .WMPST_COUNT) return txn.respondError(.ParamError);
        if (status == .WMPST_MOUNT) {
            const guid = txn.request.arg orelse return txn.respondError(.ParamError);
            const id: PlayerStore.Pet.ID = @bitCast(guid);
            if (txn.any.player_store.pet.available(id) == null) return txn.respondError(.PetNotExist);
            if (tables.mount.getById(id.config_id) == null) return txn.respondError(.ParamError);
        }
    }

    log.debug("status: {}, arg: {?}", .{
        status,
        txn.request.arg,
    });

    const previous_mount = txn.any.player_store.world.mount;
    try txn.respond(.{});

    switch (status) {
        .WMPST_NORMAL => {
            if (txn.any.player_store.world.mount > 0) {
                try txn.any.send(.CSProtoRideMountInfo, .{
                    .ride_id = 0,
                    .last_ride_id = if (proto.is_jp) txn.any.player_store.world.mount else null,
                });

                txn.any.player_store.world.mount = 0;
                txn.any.player_store.world.mount_status = 0;
            }
        },
        .WMPST_MOUNT => {
            if (comptime proto.is_jp)
                try @import("jp_pet_stats.zig").syncOwnedMount(txn.any, @bitCast(txn.request.arg.?));
            try txn.any.send(.CSProtoRideMountInfo, pb.PlayerMountInfo{
                .ride_id = txn.request.arg,
                .last_ride_id = if (proto.is_jp) txn.request.arg else null,
            });

            const guid = txn.request.arg orelse 0;
            if (proto.is_jp and txn.any.player_store.world.mount != guid)
                txn.any.player_store.world.mount_status = @intFromEnum(pb.WorldMapPlayerMountStatusType.WMPMST_GROUND);
            txn.any.player_store.world.mount = guid;
        },
        else => {},
    }

    if (comptime proto.is_jp) {
        if (previous_mount != txn.any.player_store.world.mount)
            @import("jp_mount_actions.zig").mountChanged(txn.any);
        if (status == .WMPST_NORMAL or status == .WMPST_MOUNT)
            try sendJpMountSync(txn.any);
    } else try sendWorldMapSync(txn.any, null);
}

pub fn worldMapPlayerMountStatus(txn: Transaction(.CSProtoWorldMapPlayerMountStatus)) !void {
    const log = std.log.scoped(.CSProtoWorldMapPlayerStatus);

    const status = std.enums.fromInt(
        pb.WorldMapPlayerMountStatusType,
        txn.request.u32 orelse return txn.respondError(.ParamError),
    ) orelse return txn.respondError(.ParamError);

    if (comptime proto.is_jp) {
        if (status == .WorldMapPlayerMountStatusType_WmpmstCount or txn.any.player_store.world.mount == 0)
            return txn.respondError(.ParamError);
    }

    log.debug("mount status: {}", .{status});

    try txn.respond(.{});

    txn.any.player_store.world.mount_status = @intCast(@intFromEnum(status));

    if (comptime proto.is_jp) try sendJpMountSync(txn.any) else try sendWorldMapSync(txn.any, null);
}

pub fn sendJpMountSync(txn: *AnyTransaction) !void {
    const player_store = txn.player_store;
    const map_id = txn.services.effectiveMap(player_store).id;
    const guid = player_store.world.mount;
    var players = [_]pb.WorldMapPlayer{.{
        .player_id = player_store.id.toInt(),
        .status = @intCast(@intFromEnum(if (guid == 0)
            pb.WorldMapPlayerStatusType.WMPST_NORMAL
        else
            pb.WorldMapPlayerStatusType.WMPST_MOUNT)),
        .mount = guid,
        .mount_status = player_store.world.mount_status,
    }};
    try txn.send(.CSProtoWorldMapSync, .{
        .cmd = @intFromEnum(pb.WorldMapCmdType.WMCT_MOUNT),
        .creator_id = player_store.id.toInt(),
        .player_id = player_store.id.toInt(),
        .map_id = map_id,
        .map_info = .{ .map_id = map_id, .players = .{ .items = &players, .capacity = players.len } },
    });
}

pub fn worldMapPlayerPlayerAction(txn: Transaction(.CSProtoWorldMapPlayerPlayerAction)) !void {
    if (comptime proto.is_jp) return @import("jp_mount_actions.zig").settle(txn);
    try txn.respond(.{});
}

const PlayerStore = logic.PlayerStore;
const AnyTransaction = messaging.AnyTransaction;
const Transaction = messaging.Transaction;
const pb = proto.pb;
const messaging = @import("../messaging.zig");
const tables = @import("../tables.zig");
const logic = @import("../logic.zig");
const proto = @import("proto");
const std = @import("std");
const scene = @import("world_sync.zig");
const sendWorldMapSync = scene.sendWorldMapSync;
