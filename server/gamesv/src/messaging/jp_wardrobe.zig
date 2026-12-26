pub fn clothesInfoChange(txn: Transaction(.CSProtoPlayerClothesInfoChange)) !void {
    const player = txn.any.player_store;
    if (!Wardrobe.valid(txn.request)) return txn.respondError(.ClothesItemConfValid);

    const bytes = try txn.any.gpa.alloc(u8, proto.encodingLength(txn.request.*));
    if (bytes.len > Wardrobe.max_bytes) {
        txn.any.gpa.free(bytes);
        return txn.respondError(.ReqParamsError);
    }
    var writer = std.Io.Writer.fixed(bytes);
    proto.encode(&writer, txn.request.*) catch unreachable;
    player.wardrobe.replace(txn.any.gpa, bytes);

    store.player.saveWardrobe(txn.any.io, player) catch |err| {
        log.warn("failed to save the wardrobe: {t}", .{err});
    };

    try txn.any.send(.CSProtoSyncPlayerData, pb.PlayerData{
        .basic_info = try encoding.packBasicInfo(txn.any.arena, player, txn.any.services.account.view()),
    });
    try txn.respond(.{});
}

pub fn presetClothesInfo(txn: Transaction(.CSProtoPresetClothesInfoReq)) !void {
    try txn.respond(.{});
}

const Wardrobe = logic.PlayerStore.Wardrobe;
const Transaction = messaging.Transaction;
const messaging = @import("../messaging.zig");
const logic = @import("../logic.zig");
const encoding = @import("../encoding.zig");
const store = @import("../store.zig");
const proto = @import("proto");
const pb = proto.pb;
const std = @import("std");
const log = std.log.scoped(.wardrobe);
