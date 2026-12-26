world_maps: WorldMaps,

pub fn load(io: Io, gpa: Allocator) !Assets {
    const world_maps: WorldMaps = try .loadAll(io, gpa);
    errdefer world_maps.deinit();

    return .{ .world_maps = world_maps };
}

pub fn deinit(assets: *Assets) void {
    assets.world_maps.deinit();
}

pub const WorldMaps = struct {
    const Map = HashMap(u32, Entry);

    map: Map,
    arena: ArenaAllocator,

    const Loaded = struct {
        id: u32,
        entry: Entry,
    };

    pub fn loadAll(io: Io, gpa: Allocator) LoadOneError!WorldMaps {
        var arena_impl: ArenaAllocator = .init(gpa);
        errdefer arena_impl.deinit();
        const arena = arena_impl.allocator();

        var map: Map = .empty;
        try map.ensureTotalCapacity(arena, tables.world_city.list.len);

        const Result = union(enum) {
            one: LoadOneError!Loaded,
        };

        var select_buf: [tables.world_city.list.len]Result = undefined;
        var select: Io.Select(Result) = .init(io, &select_buf);
        defer select.cancelDiscard();

        for (tables.world_city.list) |item| select.async(
            .one,
            loadOne,
            .{ io, arena, item.id },
        );

        var outstanding = tables.world_city.list.len;

        while (outstanding != 0) : (outstanding -= 1) {
            const result = try select.await();
            const loaded = result.one catch |err| switch (err) {
                error.FileNotFound => continue,
                else => |e| return e,
            };

            map.putAssumeCapacity(loaded.id, loaded.entry);
        }

        if (proto.is_jp and !map.contains(100)) return error.FileNotFound;
        return .{ .map = map, .arena = arena_impl };
    }

    pub fn deinit(wm: *WorldMaps) void {
        wm.arena.deinit();
    }

    fn loadOne(io: Io, arena: Allocator, id: u32) LoadOneError!Loaded {
        var path_buf: [Io.Dir.max_path_bytes]u8 = undefined;
        const directory = "assets/jp/maps";
        const path = std.fmt.bufPrint(&path_buf, "{s}/worldmap_{d}.bin", .{ directory, id }) catch unreachable;

        const content = Io.Dir.readFileAllocOptions(.cwd(), io, path, arena, .unlimited, .of(Entry.Point), null) catch |err| return switch (err) {
            error.Canceled, error.FileNotFound, error.OutOfMemory => |e| e,
            else => error.InputOutput,
        };

        if (content.len < 4) return error.InvalidMapAsset;
        const length = std.mem.readInt(u32, content[0..4], .little);
        if (length > (content.len - 4) / @sizeOf(Entry.Point)) return error.InvalidMapAsset;
        const points = @as([*]Entry.Point, @ptrCast(content[4..].ptr))[0..length];

        var index: Entry.Index = .empty;
        try index.ensureTotalCapacity(arena, points.len);

        const records_end = 4 + @as(usize, length) * @sizeOf(Entry.Point);
        for (points) |*pt| {
            if (proto.is_jp) {
                if (index.contains(pt.id) or pt.jp_metadata[0].ordinary_collectible > 1)
                    return error.InvalidMapAsset;
                if (pt.world_area_ids_offset != std.math.maxInt(u32)) {
                    const offset: usize = pt.world_area_ids_offset;
                    if (offset < records_end or offset > content.len - 4 or offset % 4 != 0)
                        return error.InvalidMapAsset;
                    const count = std.mem.readInt(u32, content[offset..][0..4], .little);
                    if (count > (content.len - offset - 4) / 4) return error.InvalidMapAsset;
                }
            }
            index.putAssumeCapacity(pt.id, pt);
        }

        return .{
            .id = id,
            .entry = .{ .bytes = content, .points = points, .index = index },
        };
    }

    pub const LoadOneError = error{
        InputOutput,
        FileNotFound,
        InvalidMapAsset,
    } || Io.Cancelable || Allocator.Error;

    pub const Entry = struct {
        const Raw = []align(@alignOf(Point)) const u8;

        pub const Index = HashMap(u32, *const Point);

        bytes: Raw,
        points: []const Point,
        index: Index,

        pub fn getPoint(entry: *const Entry, id: u32) ?Point.View {
            const point = entry.index.get(id) orelse return null;
            return .{ .bytes = entry.bytes, .config = point };
        }

        pub const Point = extern struct {
            const JpMetadata = extern struct {
                object_type: u32,
                ordinary_collectible: u32,
            };

            pub const View = struct {
                bytes: Raw,
                config: *const Point,

                pub fn worldAreaIds(view: *const View) []const u32 {
                    const offset = view.config.world_area_ids_offset;
                    if (offset == std.math.maxInt(u32)) return &.{};

                    const ptr = @as([*]const u32, @ptrCast(@alignCast(view.bytes.ptr[offset..])));
                    return ptr[1..][0..ptr[0]];
                }
            };

            id: u32,
            city_id: u32,
            position: [3]f32,
            rotation: [3]f32,
            scale: f32,
            spawner_id: u32,
            expand_id: u32,
            ai_tree: u32,
            blueprint: u32,
            fsm: u32,
            status_reward_offset: u32,
            common_tag_offset: u32,
            all_block_show: u32,
            keep_on_complete: u32,
            filter_mark: u32,
            random_evt_id: u32,
            init_status: u32,
            initial_complete_state: u32,
            world_area_ids_offset: u32,
            jp_metadata: [@intFromBool(proto.is_jp)]JpMetadata,

            pub fn isAnnounced(point: *const Point) bool {
                return proto.is_jp and point.id >= 10_000_000 and point.id < 100_000_000;
            }

            const playable_ids = 1_000_000_000;
            const playable_objects = 1000;

            pub fn playableId(play_id: u32, object_id: u32) ?u32 {
                if (object_id >= playable_objects) return null;
                const first = std.math.mul(u32, play_id, playable_objects) catch return null;
                return std.math.add(u32, playable_ids + object_id, first) catch null;
            }

            pub fn playableObject(point_id: u32) ?u32 {
                return if (point_id >= playable_ids) point_id % playable_objects else null;
            }

            pub fn isMonsterSpawner(point: *const Point) bool {
                if (proto.is_jp) return switch (point.jp_metadata[0].object_type) {
                    50, 51, 53 => true,
                    else => false,
                };
                return point.spawner_id >= 99010 and point.spawner_id <= 99015;
            }

            pub fn permitsSimpleCollectible(point: *const Point) bool {
                return if (proto.is_jp) point.jp_metadata[0].ordinary_collectible == 1 else true;
            }

            pub fn isAreaTrigger(point: *const Point) bool {
                return proto.is_jp and point.jp_metadata[0].object_type == 80;
            }
        };
    };
};

const Io = std.Io;
const Allocator = std.mem.Allocator;
const HashMap = std.array_hash_map.Auto;
const ArenaAllocator = std.heap.ArenaAllocator;

const tables = @import("tables.zig");
const proto = @import("proto");
const std = @import("std");
const Assets = @This();
