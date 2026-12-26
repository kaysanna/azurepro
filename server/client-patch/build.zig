pub fn build(b: *Build) void {
    const optimize = b.standardOptimizeOption(.{});
    const target = b.standardTargetOptions(.{ .default_target = .{ .os_tag = .windows, .cpu_arch = .x86_64 } });
    const skill_slots = b.addOptions();
    const outfit_skills = b.path("../gamesv/src/logic/hero_outfit_skills.zig");
    skill_slots.addOption([]const i32, "ultimates", jpUltimates(b) catch |err|
        std.process.fatal("unable to project JP Ultimate slots: {t}", .{err}));
    const config_file = b.option([]const u8, "config", "Launcher configuration file (defaults to config.zon)") orelse "config.zon";

    const font = b.option([]const u8, "font", "Font file in en-patch/assets/fonts embedded for English text (default CrimsonPro.ttf)") orelse "CrimsonPro.ttf";
    const en_patch = b.dependency("azur_en_patch", .{ .target = target, .optimize = optimize, .font = font });

    const exe = b.addExecutable(.{
        .name = "Azurepro",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main-jp.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });

    exe.root_module.addAnonymousImport(
        "config.zon",
        .{ .root_source_file = b.path(config_file) },
    );

    exe.root_module.addOptions("jp_skill_slots", skill_slots);
    exe.root_module.addAnonymousImport("jp_outfit_skills", .{ .root_source_file = outfit_skills });

    exe.root_module.addImport("en_patch", en_patch.module("en_patch"));

    exe.root_module.link_libc = true;

    exe.root_module.addObjectFile(.{
        .src_path = .{
            .owner = b,
            .sub_path = "./assets/IconGroup103.res",
        },
    });

    const wf = b.addWriteFiles();
    exe.root_module.addObjectFile(wf.add("launcher.manifest.res", manifestResource(b)));
    _ = wf.addCopyFile(b.path("assets/doro/colorful"), "doro-colorful");
    _ = wf.addCopyFile(b.path("assets/doro/colorless"), "doro-colorless");
    const doro_zig = wf.add("doro.zig",
        \\pub const colorful = @embedFile("doro-colorful");
        \\pub const colorless = @embedFile("doro-colorless");
    );
    const doro_mod = b.createModule(.{
        .root_source_file = doro_zig,
        .target = target,
        .optimize = optimize,
    });
    exe.root_module.addImport("doro", doro_mod);

    b.installArtifact(exe);

    const dll = en_patch.artifact("azur-en-patch");
    b.installArtifact(dll);
    b.step("dll", "Build only azur-en-patch.dll").dependOn(&b.addInstallArtifact(dll, .{}).step);

}

fn manifestResource(b: *Build) []const u8 {
    const xml = @embedFile("assets/launcher.manifest");
    const bytes = b.allocator.alloc(u8, 64 + std.mem.alignForward(usize, xml.len, 4)) catch @panic("OOM");
    @memset(bytes, 0);
    for ([_]usize{ 0, 32 }) |offset| {
        const header = bytes[offset..];
        std.mem.writeInt(u32, header[4..8], 32, .little);
        std.mem.writeInt(u16, header[8..10], 0xffff, .little);
        std.mem.writeInt(u16, header[12..14], 0xffff, .little);
    }
    const h = bytes[32..64];
    std.mem.writeInt(u32, h[0..4], xml.len, .little);
    std.mem.writeInt(u16, h[10..12], 24, .little);
    std.mem.writeInt(u16, h[14..16], 1, .little);
    std.mem.writeInt(u16, h[20..22], 0x30, .little);
    std.mem.writeInt(u16, h[22..24], 0x0409, .little);
    @memcpy(bytes[64..][0..xml.len], xml);
    return bytes;
}

fn jpUltimates(b: *Build) ![]const i32 {
    const Hero = struct {
        is_usable: u32,
        skill_list: []const struct { key: u32, value: i32 },
    };
    const tables = [_][]const u8{
        "../assets/jp/tables/hero.zon",
    };
    var ultimates: std.ArrayList(i32) = .empty;
    for (tables) |path| {
        const source = try b.build_root.handle.readFileAlloc(b.graph.io, path, b.allocator, .limited(1024 * 1024));
        const heroes = try std.zon.parse.fromSliceAlloc([]const Hero, b.allocator, try b.allocator.dupeZ(u8, source), null, .{
            .ignore_unknown_fields = true,
        });
        for (heroes) |hero| {
            if (hero.is_usable == 0) continue;
            for (hero.skill_list) |slot| {
                if (slot.key == 4 and slot.value > 0) try ultimates.append(b.allocator, slot.value);
            }
        }
    }
    if (ultimates.items.len == 0) return error.NoUltimateSlots;
    return ultimates.items;
}

const Build = std.Build;
const std = @import("std");
