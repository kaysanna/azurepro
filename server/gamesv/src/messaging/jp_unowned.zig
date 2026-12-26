const pb = @import("proto").pb;
const Transaction = @import("../messaging.zig").Transaction;

pub fn titles(txn: Transaction(.CSProtoTitleGetList)) !void {
    try txn.respond(.{});
}

pub fn diamondShops(txn: Transaction(.CSProtoPlayerMallBatchGetDiamondGoodsList)) !void {
    var response: pb.SCPlayerMallBatchGetDiamondGoodsList = .{};
    for (txn.request.diamond_shop_id_list.items) |id|
        try response.diamond_shop_list.append(txn.any.arena, .{ .diamond_shop_id = id });
    try txn.respond(response);
}

pub fn payShops(txn: Transaction(.CSProtoPlayerMallBatchGetPayGoodsList)) !void {
    var response: pb.SCPlayerMallBatchGetPayGoodsList = .{};
    for (txn.request.pay_shop_id_list.items) |id|
        try response.pay_shop_list.append(txn.any.arena, .{ .pay_shop_id = id });
    try txn.respond(response);
}

pub fn shops(txn: Transaction(.CSProtoListShopArrayItems)) !void {
    var response: pb.SCListShopItemsArray = .{};
    for (txn.request.shop_ids.items) |id| try response.infos.append(txn.any.arena, .{ .shop_id = id });
    try txn.respond(response);
}
