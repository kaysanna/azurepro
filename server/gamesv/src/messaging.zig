const log = std.log.scoped(.@"gamesv::messaging");

pub const Error = HandlerError || error{
    MalformedMessage,
    UnexpectedMessage,
};

pub const HandlerError = Io.Cancelable || Allocator.Error || Io.Writer.Error;

const MsgGenCode = struct {
    const Entry = struct {
        request_name: ?[]const u8 = null,
        response_name: ?[]const u8 = null,
    };
    entries: []const Entry,
};

fn messageEntry(comptime id: proto.CSProtoIDType) MsgGenCode.Entry {
    return @as(MsgGenCode, @import("msg_gen_code")).entries[@intFromEnum(id)];
}

pub fn Transaction(comptime id: proto.CSProtoIDType) type {
    const entry = messageEntry(id);

    return struct {
        pub const proto_id = id;
        pub const Request = if (entry.request_name) |name| @field(proto.pb, name) else void;
        pub const Response = if (entry.response_name) |name| @field(proto.pb, name) else noreturn;

        any: *AnyTransaction,
        request: *const Request,

        pub inline fn respond(txn: @This(), response: Response) Io.Writer.Error!void {
            return txn.any.send(proto_id, response);
        }

        pub inline fn respondError(txn: @This(), err_code: proto.ErrCode) Io.Writer.Error!void {
            return txn.any.sendError(proto_id, err_code);
        }

        pub inline fn respondErrorMsg(txn: @This(), err_code: proto.ErrCode, response: Response) Io.Writer.Error!void {
            return txn.any.sendErrorMsg(proto_id, err_code, response);
        }
    };
}

pub const AnyTransaction = struct {
    io: Io,
    gpa: Allocator,
    arena: Allocator,
    time: Io.Timestamp,
    sink: *Io.Writer,
    seq_no: channel.Sequence,
    push_seq: channel.Sequence,
    assets: *Assets,
    player_store: *logic.PlayerStore,
    services: *logic.Services,

    pub fn send(txn: *AnyTransaction, comptime id: proto.CSProtoIDType, message: @field(
        proto.pb,
        messageEntry(id).response_name orelse
            @compileError("no response for " ++ @tagName(id)),
    )) Io.Writer.Error!void {
        try channel.writeMsg(
            txn.sink,
            &.{
                .flag = 0,
                .msg_id = @intFromEnum(id),
                .error_id = 0,
                .seq_no = txn.seq_no,
                .push_seq = txn.push_seq,
                .unk_1 = 0,
                .unk_2 = 0,
            },
            message,
        );
    }

    pub fn sendError(
        txn: *AnyTransaction,
        comptime id: proto.CSProtoIDType,
        err_code: proto.ErrCode,
    ) Io.Writer.Error!void {
        std.log.scoped(.protocol).warn("rejected {t}: {t}", .{ id, err_code });
        try channel.writeMsg(
            txn.sink,
            &.{
                .flag = 0,
                .msg_id = @intFromEnum(id),
                .error_id = @intCast(@intFromEnum(err_code)),
                .seq_no = txn.seq_no,
                .push_seq = txn.push_seq,
                .unk_1 = 0,
                .unk_2 = 0,
            },
            .{},
        );
    }

    pub fn sendErrorMsg(
        txn: *AnyTransaction,
        comptime id: proto.CSProtoIDType,
        err_code: proto.ErrCode,
        message: @field(
            proto.pb,
            messageEntry(id).response_name orelse
                @compileError("no response for " ++ @tagName(id)),
        ),
    ) Io.Writer.Error!void {
        std.log.scoped(.protocol).warn("rejected {t}: {t}", .{ id, err_code });
        try channel.writeMsg(
            txn.sink,
            &.{
                .flag = 0,
                .msg_id = @intFromEnum(id),
                .error_id = @intCast(@intFromEnum(err_code)),
                .seq_no = txn.seq_no,
                .push_seq = txn.push_seq,
                .unk_1 = 0,
                .unk_2 = 0,
            },
            message,
        );
    }
};

const BoundProtoID = blk: {
    var field_names: []const [:0]const u8 = &.{};
    var field_values: []const u16 = &.{};

    for (namespaces) |ns| for (@typeInfo(ns).@"struct".decls) |decl| {
        const info = @typeInfo(@TypeOf(@field(ns, decl.name))).@"fn";
        if (info.params.len != 1 or @typeInfo(info.params[0].type.?) != .@"struct") continue;

        const proto_id = info.params[0].type.?.proto_id;
        field_names = field_names ++ @as([1][:0]const u8, .{@tagName(proto_id)});
        field_values = field_values ++ @as([1]u16, .{@intFromEnum(proto_id)});
    };

    break :blk @Enum(u16, .exhaustive, field_names, @ptrCast(field_values));
};

pub fn dispatch(
    io: Io,
    gpa: Allocator,
    assets: *Assets,
    player_store: *logic.PlayerStore,
    services: *logic.Services,
    msg: *channel.NetMsg,
    body_reader: *Io.Reader,
    sink: *Io.Writer,
) Error!void {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();

    var any_txn: AnyTransaction = .{
        .io = io,
        .gpa = gpa,
        .arena = arena.allocator(),
        .time = .now(io, .real),
        .sink = sink,
        .seq_no = msg.data.seq_no,
        .push_seq = msg.data.push_seq,
        .assets = assets,
        .player_store = player_store,
        .services = services,
    };

    if (comptime proto.is_jp) player_store.today = @import("logic/jp_hero_bond.zig").day(any_txn.time.toSeconds());

    const recv_proto_id = std.enums.fromInt(BoundProtoID, msg.data.msg_id) orelse {
        if (std.enums.fromInt(proto.CSProtoIDType, msg.data.msg_id)) |id| {
            log.warn("unhandled message: {t}", .{id});
        } else {
            log.debug("received illegal message id: {d}", .{msg.data.msg_id});
        }

        msg.reader.interface.discardAll(msg.reader.remaining()) catch
            return error.MalformedMessage;

        return;
    };

    if ((recv_proto_id == .CSProtoEnterGame) != (player_store.id == .none))
        return error.UnexpectedMessage;

    @setEvalBranchQuota(50_000);
    switch (recv_proto_id) {
        inline else => |proto_id| lookup: inline for (namespaces) |ns| {
            inline for (@typeInfo(ns).@"struct".decls) |decl| {
                const info = @typeInfo(@TypeOf(@field(ns, decl.name))).@"fn";
                if (info.params.len != 1 or @typeInfo(info.params[0].type.?) != .@"struct") continue;
                const Txn = info.params[0].type.?;
                if (@intFromEnum(proto_id) != @intFromEnum(Txn.proto_id)) continue;

                const request = if (Txn.Request != void)
                    proto.decode(Txn.Request, arena.allocator(), body_reader) catch |err| {
                        log.debug("failed to decode '" ++ @typeName(Txn.Request) ++ "': {t}", .{err});
                        return;
                    }
                else {};

                const txn: Txn = .{ .any = &any_txn, .request = &request };

                @field(ns, decl.name)(txn) catch |err| switch (@as(HandlerError, err)) {
                    error.OutOfMemory, error.Canceled, error.WriteFailed => |e| return e,
                };

                break :lookup;
            }
        } else comptime unreachable,
    }
}

const namespaces: []const type = &.{
    @import("messaging/jp_endgame_requests.zig"),
    @import("messaging/jp_campaign.zig"),
    @import("messaging/jp_bootstrap.zig"),
    @import("messaging/jp_world.zig"),
    @import("messaging/jp_summons.zig"),
    @import("messaging/jp_bullets.zig"),
    @import("messaging/jp_combat_replies.zig"),
    @import("messaging/jp_shields.zig"),
    @import("messaging/jp_joint_strike.zig"),
    @import("messaging/jp_hero_grading.zig"),
    struct {
        const bond = @import("messaging/jp_hero_bond.zig");
        pub const sendHeroGift = bond.sendHeroGift;
        pub const homeHeroStoryReward = bond.homeHeroStoryReward;
        pub const gotFavorReward = bond.gotFavorReward;
    },
    @import("messaging/jp_pet_progression.zig"),
    @import("messaging/jp_pet_skill_fail.zig"),
    struct {
        pub const petHandbookRewardGet = @import("messaging/jp_pet_catalog.zig").petHandbookRewardGet;
    },
    @import("messaging/jp_world_queries.zig"),
    @import("messaging/jp_unowned.zig"),
    @import("messaging/jp_story.zig"),
    @import("messaging/jp_playable.zig"),
    @import("messaging/achievement.zig"),
    @import("messaging/enter_game.zig"),
    @import("messaging/group-jp.zig"),
    @import("messaging/heart.zig"),
    @import("messaging/pet.zig"),
    @import("messaging/soul_essence.zig"),
    @import("messaging/gear.zig"),
    @import("messaging/kibo_arena.zig"),
    @import("messaging/hero_skin.zig"),
    @import("messaging/jp_wardrobe.zig"),
    @import("messaging/jp_player_query.zig"),
    @import("messaging/jp_gacha.zig"),
    @import("messaging/world.zig"),
};

const Io = std.Io;
const Allocator = std.mem.Allocator;

const debug = std.debug;

const channel = @import("channel.zig");
const Assets = @import("Assets.zig");
const logic = @import("logic.zig");
const proto = @import("proto");

const std = @import("std");
