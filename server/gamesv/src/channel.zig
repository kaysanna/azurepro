const log = std.log.scoped(.@"gamesv::channel");

const config: @import("Config.zig") = @import("config");

const jp_compressed_flag = 1;
const max_jp_compressed_body = 8 * 1024 * 1024;

pub fn run(io: Io, assets: *Assets, stream: net.Stream, gpa: Allocator, sessions: *PlayerSessions) Io.Cancelable!void {
    defer stream.close(io);

    log.info("new connection from {f}", .{stream.socket.address});
    defer log.info("client from {f} disconnected", .{stream.socket.address});

    var player_store: logic.PlayerStore = .init;
    defer player_store.deinit(gpa);

    var services: logic.Services = .init(sessions);
    defer services.deinit(gpa, io);

    var read_buffer: [config.recv_buffer_size]u8 = undefined;
    var reader = stream.reader(io, &read_buffer);

    var write_buffer: [Translator.unencrypted_head_len]u8 = undefined;
    var writer = stream.writer(io, &write_buffer);

    defer sessions.unregister(io, &player_store);

    while (true) {
        var translator_buffer: [128]u8 = undefined;
        var msg: NetMsg = undefined;

        readMsg(&reader.interface, &msg, &translator_buffer) catch |err| switch (err) {
            error.ReadFailed => switch (reader.err.?) {
                error.Canceled => |e| return e,
                else => |e| {
                    log.err("readMsg failed: {t}", .{e});
                    return;
                },
            },
            error.EndOfStream => return,
        };

        var decoded_body: std.ArrayList(u8) = .empty;
        defer decoded_body.deinit(gpa);
        var decoded_reader: Io.Reader = undefined;
        const body_reader = if (comptime proto.is_jp) body: {
            if (msg.data.flag & jp_compressed_flag == 0) break :body &msg.reader.interface;

            const compressed_len = msg.reader.remaining();
            if (compressed_len > max_jp_compressed_body) {
                log.warn("compressed message {d} exceeds the body limit", .{msg.data.msg_id});
                return;
            }
            const compressed = msg.reader.interface.readAlloc(gpa, compressed_len) catch |err| {
                if (err == error.ReadFailed) switch (reader.err.?) {
                    error.Canceled => return error.Canceled,
                    else => {},
                };
                log.warn("unable to read compressed message {d}: {t}", .{ msg.data.msg_id, err });
                return;
            };
            defer gpa.free(compressed);

            decoded_body = Lz4Block.decode(gpa, compressed, max_jp_compressed_body) catch |err| {
                log.warn("unable to decompress message {d}: {t}", .{ msg.data.msg_id, err });
                return;
            };
            decoded_reader = .fixed(decoded_body.items);
            break :body &decoded_reader;
        } else &msg.reader.interface;

        {
            try sessions.operation_mutex.lock(io);
            defer sessions.operation_mutex.unlock(io);
            messaging.dispatch(
                io,
                gpa,
                assets,
                &player_store,
                &services,
                &msg,
                body_reader,
                &writer.interface,
            ) catch |err| switch (err) {
                error.Canceled => |e| return e,
                error.WriteFailed => switch (writer.err.?) {
                    error.Canceled => |e| return e,
                    else => |e| {
                        log.warn(
                            "network write failed for '{f}', disconnecting. ({t})",
                            .{ stream.socket.address, e },
                        );
                        return;
                    },
                },
                error.OutOfMemory => {
                    log.warn("Out of Memory! Disconnecting client from '{f}'.", .{stream.socket.address});
                    return;
                },
                error.MalformedMessage => {
                    log.warn(
                        "received malformed message with id {d} from '{f}', disconnecting.",
                        .{ msg.data.msg_id, stream.socket.address },
                    );
                    return;
                },
                error.UnexpectedMessage => {
                    log.warn(
                        "received unexpected message with id {d} from '{f}', disconnecting.",
                        .{ msg.data.msg_id, stream.socket.address },
                    );
                    return;
                },
            };

            if (player_store.id != .none and services.session.player_id == player_store.id) {
                sessions.live.put(gpa, player_store.id, .{ .player = &player_store, .services = &services, .sink = &writer.interface }) catch {
                    log.warn("unable to register live administration session", .{});
                    return;
                };
            }
        }

        msg.reader.interface.discardAll(msg.reader.remaining()) catch |err| {
            log.warn("unable to finish message {d}: {t}", .{ msg.data.msg_id, err });
            return;
        };
    }
}

pub const NetMsg = struct {
    data: Data,
    reader: Translator.Reader,

    pub const Data = struct {
        const size = if (proto.is_jp) 21 else 17;

        flag: u8,
        msg_id: u16,
        error_id: u16,
        seq_no: Sequence,
        push_seq: Sequence,
        unk_1: i32,
        unk_2: i32,
    };
};

pub const Sequence = if (proto.is_jp) u32 else u16;

pub fn readMsg(source: *Io.Reader, out: *NetMsg, translator_buffer: []u8) Io.Reader.Error!void {
    const size = try source.takeInt(u32, .big);
    if (size < NetMsg.Data.size + 4) {
        log.warn("packet shorter than the selected profile's header: {d}", .{size});
        return error.EndOfStream;
    }
    out.data.flag = try source.takeByte();
    out.data.msg_id = try source.takeInt(u16, .big);

    if (comptime proto.is_jp) {
        if (out.data.flag & jp_compressed_flag != 0 and size - (NetMsg.Data.size + 4) > max_jp_compressed_body) {
            log.warn("compressed message {d} exceeds the body limit", .{out.data.msg_id});
            return error.EndOfStream;
        }
    }

    const translator: Translator = .init(.limited(
        size - Translator.unencrypted_head_len,
    ));

    var tr = translator.reader(source, translator_buffer);
    const reader = &tr.interface;

    out.data.error_id = try reader.takeInt(u16, .big);
    out.data.seq_no = try reader.takeInt(Sequence, .big);
    out.data.push_seq = try reader.takeInt(Sequence, .big);
    out.data.unk_1 = try reader.takeInt(i32, .big);
    out.data.unk_2 = try reader.takeInt(i32, .big);

    out.reader = tr;
}

pub fn writeMsg(sink: *Io.Writer, metadata: *const NetMsg.Data, message: anytype) Io.Writer.Error!void {
    const encoding_length = proto.encodingLength(message) + NetMsg.Data.size + 4;

    try sink.writeInt(u32, @truncate(encoding_length), .big);
    try sink.writeByte(metadata.flag);
    try sink.writeInt(u16, metadata.msg_id, .big);

    const translator: Translator = .init(.limited(
        encoding_length - Translator.unencrypted_head_len,
    ));

    var tw_buf: [config.send_buffer_size]u8 = undefined;
    var tw = translator.writer(sink, &tw_buf);
    const writer = &tw.interface;

    try writer.writeInt(u16, metadata.error_id, .big);
    try writer.writeInt(Sequence, metadata.seq_no, .big);
    try writer.writeInt(Sequence, metadata.push_seq, .big);
    try writer.writeInt(i32, metadata.unk_1, .big);
    try writer.writeInt(i32, metadata.unk_2, .big);

    try proto.encode(writer, message);

    try writer.flush();
    try sink.flush();
}

const Io = std.Io;
const Allocator = std.mem.Allocator;

const net = std.Io.net;

const logic = @import("logic.zig");
const Assets = @import("Assets.zig");
const PlayerSessions = @import("PlayerSessions.zig");
const messaging = @import("messaging.zig");
const Translator = @import("channel/Translator.zig");
const Lz4Block = @import("channel/Lz4Block.zig");
const proto = @import("proto");
const std = @import("std");
