const Transaction = @import("../messaging.zig").Transaction;
const pb = @import("proto").pb;

pub fn enemyInfo(txn: Transaction(.CSProtoWorldObjEnemyInfo)) !void {
    try txn.respond(.{ .play_id = txn.request.play_id });
}

pub fn objectStates(txn: Transaction(.CSProtoClientQueryObjInfo)) !void {
    const player = txn.any.player_store;
    const map_id = txn.any.services.effectiveMap(player).id;
    var response: pb.SCClientQueryObjInfo = .{};
    for (txn.request.obj_id.items) |id| try response.data_list.append(txn.any.arena, .{
        .obj_id = id,
        .state = if (player.world_progress.object(map_id, id).complete != 0)
            .QueryObjState_QueryObjStateComplete
        else
            .QueryObjState_QueryObjStateUnComplete,
    });
    try txn.respond(response);
}
