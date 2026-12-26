pub fn build(b: *Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const jp = b.option(bool, "jp", "Build the official JP server (required, defaults to true)") orelse true;
    if (!jp) std.process.fatal("Azurepro supports only the official JP client. Remove -Djp=false.", .{});

    const zetsa_proto_gen = b.addExecutable(.{
        .name = "zetsa_proto_gen",
        .root_module = b.createModule(.{
            .root_source_file = b.path("proto/gen/src/main.zig"),
            .optimize = optimize,
            .target = b.graph.host,
        }),
    });

    const compile_proto = b.addRunArtifact(zetsa_proto_gen);
    compile_proto.expectExitCode(0);
    compile_proto.addFileArg(b.path("proto/jp/JP.proto"));
    const pb_generated = if (b.graph.host.result.os.tag == .windows)
        GenerateProtocol.create(b)
    else
        compile_proto.captureStdOut(.{ .basename = "azur_generated.zig" });

    const proto = b.createModule(.{ .root_source_file = b.path("proto/src/root.zig"), .target = target, .optimize = optimize });
    proto.addAnonymousImport("azur_generated", .{ .root_source_file = pb_generated });
    proto.addAnonymousImport("proto_constants", .{ .root_source_file = b.path("proto/jp/constants.zig") });
    const protocol_options = b.addOptions();
    protocol_options.addOption(bool, "jp", true);
    proto.addOptions("build_options", protocol_options);

    const common = b.createModule(.{ .root_source_file = b.path("common/src/root.zig") });

    const cdnsv = b.addExecutable(.{
        .name = "zetsa-cdnsv",
        .root_module = b.createModule(.{
            .root_source_file = b.path("cdnsv/src/main.zig"),
            .imports = &.{.{ .name = "common", .module = common }},
            .target = target,
            .optimize = optimize,
        }),
    });

    cdnsv.root_module.addAnonymousImport("config", .{ .root_source_file = b.path("cdnsv/config-jp.zon") });
    cdnsv.root_module.addAnonymousImport("hashes", .{ .root_source_file = b.path("assets/jp/cdn/hashes.zon") });

    const gamesv = b.addExecutable(.{
        .name = "zetsa-gamesv-jp",
        .root_module = b.createModule(.{
            .root_source_file = b.path("gamesv/src/main.zig"),
            .imports = &.{
                .{ .name = "common", .module = common },
                .{ .name = "proto", .module = proto },
            },
            .target = target,
            .optimize = optimize,
        }),
    });

    addGameAssets(b, gamesv.root_module);

    b.step(
        "run-cdnsv",
        "Run the cdn server",
    ).dependOn(&b.addRunArtifact(cdnsv).step);

    b.step(
        "run-gamesv",
        "Run the game server",
    ).dependOn(&b.addRunArtifact(gamesv).step);

    b.installArtifact(cdnsv);
    b.installArtifact(gamesv);
}

const GenerateProtocol = struct {
    step: Build.Step,
    file: Build.GeneratedFile,

    fn create(b: *Build) Build.LazyPath {
        const self = b.allocator.create(GenerateProtocol) catch @panic("OOM");
        self.* = .{
            .step = Build.Step.init(.{ .id = .custom, .name = "generate JP protocol", .owner = b, .makeFn = make }),
            .file = .{ .step = &self.step },
        };
        return .{ .generated = .{ .file = &self.file } };
    }

    fn make(step: *Build.Step, _: Build.Step.MakeOptions) !void {
        const self: *GenerateProtocol = @fieldParentPtr("step", step);
        const gen = @import("proto/gen/src/main.zig");
        const b = step.owner;
        const io = b.graph.io;
        const path = "proto/jp/JP.proto";
        step.clearWatchInputs();
        try step.addWatchInput(b.path(path));
        var arena: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
        defer arena.deinit();
        const alloc = arena.allocator();
        const input = try b.build_root.handle.readFileAlloc(io, path, alloc, .unlimited);
        if (input.len == 0 or input[input.len - 1] != '\n')
            return step.fail("{s} must end with a newline", .{path});
        var output: std.Io.Writer.Allocating = .init(alloc);
        try gen.writeOutputFileHeader(&output.writer);
        try gen.writeGeneratedCodeForProto(alloc, &output.writer, input, b.pathFromRoot(path));

        var hash = b.graph.cache.hash;
        hash.addBytes(output.written());
        const sub = b.pathJoin(&.{ "o", &hash.final(), "azur_generated.zig" });
        self.file.path = try b.cache_root.join(b.allocator, &.{sub});
        const dir = b.cache_root.handle;
        if (dir.access(io, sub, .{})) |_| {
            step.result_cached = true;
            return;
        } else |err| if (err != error.FileNotFound) return err;
        var tmp = try dir.createFileAtomic(io, sub, .{ .replace = false, .make_path = true });
        defer tmp.deinit(io);
        try tmp.file.writeStreamingAll(io, output.written());
        tmp.link(io) catch |err| if (err != error.PathAlreadyExists) return err;
    }
};

fn addGameAssets(b: *Build, module: *Build.Module) void {
    module.addAnonymousImport("config", .{ .root_source_file = b.path("gamesv/config-jp.zon") });
    module.addAnonymousImport("starter_save", .{ .root_source_file = b.path("assets/jp/starter.bin") });
    module.addAnonymousImport("msg_gen_code", .{ .root_source_file = b.path("assets/jp/protocol/msg_gen_code.zon") });
    for ([_][]const u8{
        "tables/enemy",
        "tables/enemy_hp_phases",
        "tables/enemy_weakness",
        "tables/enemy_pack",
        "tables/explore_level",
        "tables/game",
        "tables/hero",
        "tables/hero_level",
        "tables/home_dorm_scene",
        "tables/mount",
        "tables/mount_saddle",
        "tables/pet",
        "tables/pet_grade",
        "tables/pet_learningenum",
        "tables/pet_learningtalent",
        "tables/pet_level",
        "tables/pet_rank",
        "tables/player_level",
        "tables/skill_level",
        "tables/soulessence",
        "tables/soulessence_rank",
        "tables/soulessence_value",
        "tables/template_hero",
        "tables/template_value",
        "tables/unit_property",
        "tables/world_area",
        "tables/world_area_buffs",
        "tables/world_borthpos",
        "tables/world_city",
        "tables/world_difficulty_obj_level",
        "tables/world_enemy_group",
        "tables/world_loot",
        "tables/pet_grade_partitions",
        "tables/hero_rank",
        "tables/hero_clothing",
        "tables/clothing_item",
        "tables/gacha",
        "tables/hero_grade",
        "tables/world_difficulty_city",
        "tables/enemy_level_context",
        "tables/offline_campaigns",
    }) |name| {
        module.addAnonymousImport(name, .{ .root_source_file = b.path(b.fmt("assets/jp/{s}.zon", .{name})) });
    }
}

const Build = std.Build;
const std = @import("std");
