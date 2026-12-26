const std = @import("std");
const pb = @import("proto").pb;
const logic = @import("../logic.zig");
const store = @import("../store.zig");
const encoding = @import("../encoding.zig");
const rules = @import("../logic/jp_mount_actions.zig");
const messaging = @import("../messaging.zig");
const Transaction = messaging.Transaction;
const log = std.log.scoped(.jp_mount_actions);

pub fn mountChanged(txn: *messaging.AnyTransaction) void {
    const sequence = &txn.services.jp_mount_action_sequence;
    if (rules.isFresh(sequence.*, txn.seq_no)) sequence.* = txn.seq_no;
}

pub fn settle(txn: Transaction(.CSProtoWorldMapPlayerPlayerAction)) !void {
    const any = txn.any;
    const player = any.player_store;
    const action = std.enums.fromInt(rules.Action, txn.request.action orelse return txn.respondError(.ParamError)) orelse
        return txn.respondError(.ParamError);
    const guid = player.world.mount;
    if (guid == 0) return txn.respondError(.ParamError);
    const id: logic.PlayerStore.Pet.ID = @bitCast(guid);
    const pet = player.pet.available(id) orelse return txn.respondError(.PetNotExist);
    const cost = rules.cost(id.config_id, action) orelse return txn.respondError(.ParamError);
    const sequence = &any.services.jp_mount_action_sequence;
    if (!rules.isFresh(sequence.*, any.seq_no)) return txn.respond(.{});
    if (cost == 0) {
        sequence.* = any.seq_no;
        return txn.respond(.{});
    }

    const old = player.world_progress.petMountSatiety(guid);
    if (old < cost) return txn.respondError(.PetSatietyInvalid);
    var candidate = try player.world_progress.clone(any.gpa);
    defer candidate.deinit(any.gpa);
    const balance = candidate.spendPetMountSatiety(any.gpa, guid, cost) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.InvalidProgress => return txn.respondError(.DB),
        error.InsufficientSatiety => return txn.respondError(.PetSatietyInvalid),
    };
    var pets_buffer: [1]pb.PetbaseInfo = undefined;
    var pets: std.ArrayList(pb.PetbaseInfo) = .initBuffer(&pets_buffer);
    if (rules.published(old) != rules.published(balance)) {
        const displayed = try @import("jp_endgame_loadout.zig").petForClient(any, id, pet);
        pets.appendAssumeCapacity(try encoding.packOwnedPetInfo(any.arena, id, displayed, player.pet.getPetRouletteIndex(id), &candidate));
    }

    store.player.saveWorldProgressValue(any.io, player.id, &candidate) catch |err| {
        if (err == error.Canceled) return error.Canceled;
        log.err("failed to save mount satiety: {t}", .{err});
        return txn.respondError(.DB);
    };
    std.mem.swap(logic.PlayerStore.WorldProgress, &player.world_progress, &candidate);
    sequence.* = any.seq_no;

    try txn.respond(.{});
    if (pets.items.len != 0) try any.send(.CSProtoPetInfoSync, .{ .pet_infos = .{ .pets = pets } });
}
