gamesv_address: net.Ip4Address,
hot_revision: []const u8,
resource_root: ?[]const u8 = null,

const net = @import("std").Io.net;
