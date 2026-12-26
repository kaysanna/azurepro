const std = @import("std");
const pb = @import("proto").pb;

pub const Point = struct {
    id: u32,
    group_id: u32,
};

pub const Entry = struct {
    dungeon_id: u32,
    map_id: u32,
    task_id: u32,
    node_id: u32,
    points: []const Point,
};

const entries = [_]Entry{.{
    .dungeon_id = 10093,
    .map_id = 6246,
    .task_id = 102031,
    .node_id = 3,
    .points = &.{.{ .id = 1500002, .group_id = 560 }},
}};

pub fn find(dungeon_id: u32, map_id: u32, task_id: u32) ?*const Entry {
    for (&entries) |*entry| {
        if (entry.dungeon_id == dungeon_id and entry.map_id == map_id and entry.task_id == task_id)
            return entry;
    }
    return null;
}

pub fn ownsPoint(entry: *const Entry, point_id: u32, group_id: u32) bool {
    for (entry.points) |point| {
        if (point.id == point_id and point.group_id == group_id) return true;
    }
    return false;
}

pub fn activeSync(arena: std.mem.Allocator, entry: *const Entry) std.mem.Allocator.Error!pb.SCTaskSync {
    var task: pb.Task = .{
        .task_id = entry.task_id,
        .nodes = try .initCapacity(arena, 1),
        .objs = try .initCapacity(arena, entry.points.len),
    };
    task.nodes.appendAssumeCapacity(.{ .node_id = entry.node_id });
    for (entry.points) |point| {
        task.objs.appendAssumeCapacity(.{ .obj_id = point.id, .active = true });
    }
    var sync: pb.SCTaskSync = .{ .tasks = try .initCapacity(arena, 1) };
    sync.tasks.appendAssumeCapacity(task);
    return sync;
}

pub fn removedSync(arena: std.mem.Allocator, entry: *const Entry) std.mem.Allocator.Error!pb.SCTaskSync {
    var sync: pb.SCTaskSync = .{ .del_tasks = try .initCapacity(arena, 1) };
    sync.del_tasks.appendAssumeCapacity(entry.task_id);
    return sync;
}

pub fn finishedSync(arena: std.mem.Allocator, entry: *const Entry) std.mem.Allocator.Error!pb.SCTaskSync {
    var sync = try removedSync(arena, entry);
    try sync.task_records.append(arena, .{ .task_id = entry.task_id, .count = 1 });
    return sync;
}
