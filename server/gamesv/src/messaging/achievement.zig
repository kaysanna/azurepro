pub fn clientBehaviourRecord(txn: Transaction(.CSProtoClientBehaviourRecord)) !void {
    const log = std.log.scoped(.CSProtoClientBehaviourRecord);
    log.debug("{any}", .{txn.request});

    try txn.respond(.{});
}

const Transaction = messaging.Transaction;

const messaging = @import("../messaging.zig");
const std = @import("std");
