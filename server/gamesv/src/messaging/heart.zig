pub fn ping(txn: Transaction(.CSProtoPing)) !void {
    if (comptime proto.is_jp) {
        try @import("jp_weakness.zig").sync(txn.any, null);
        try @import("jp_solo_material.zig").observeOutcome(txn.any);
    }
    try txn.respond(.{
        .time_zone = 3,
        .time = @intCast(txn.any.time.toSeconds()),
        .time_msec = @intCast(@mod(txn.any.time.toMilliseconds(), 1000)),
        .client_ts = txn.request.client_ts,
    });
}

pub fn recycle(_: Transaction(.CSProtoRecycle)) !void {}

const Transaction = messaging.Transaction;

const messaging = @import("../messaging.zig");
const proto = @import("proto");
