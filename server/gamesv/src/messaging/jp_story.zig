pub fn setStory(txn: Transaction(.CSProtoSetStoryId)) !void {
    const story_id = txn.request.story_id orelse return txn.respondError(.ReqParamsError);
    log.debug("story {d} watched (skipped: {?})", .{ story_id, txn.request.is_skip });
    try txn.respond(.{ .u32 = story_id });
}

const Transaction = messaging.Transaction;
const messaging = @import("../messaging.zig");
const std = @import("std");
const log = std.log.scoped(.story);
