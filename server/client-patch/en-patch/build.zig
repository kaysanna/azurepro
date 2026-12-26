//! Builds the English patch two ways from the same sources:
//!
//!   zig build        azur-en-patch.dll, for a DLL loader (see src/proxy-jp.zig)
//!   zig build dll    the same, and nothing else
//!
//! and exposes the module `en_patch` (src/root.zig) to a launcher that depends on this
//! package and hosts the patch itself.
pub fn build(b: *Build) void {
    const optimize = b.standardOptimizeOption(.{});
    const target = b.standardTargetOptions(.{ .default_target = .{ .os_tag = .windows, .cpu_arch = .x86_64 } });

    // English display font; any file in assets/fonts.
    const font = b.option([]const u8, "font", "Font file in assets/fonts embedded for English text (default CrimsonPro.ttf)") orelse "CrimsonPro.ttf";
    const font_file = b.path(b.fmt("assets/fonts/{s}", .{font}));

    const library = b.addModule("en_patch", .{
        .root_source_file = b.path("src/root-1.1.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    });
    addFontAndHooks(b, library, font_file);
    addPersonalEdits(b, library);

    const proxy = b.addLibrary(.{
        .name = "azur-en-patch",
        .linkage = .dynamic,
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/proxy-1.1.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
        }),
    });
    addFontAndHooks(b, proxy.root_module, font_file);
    addPersonalEdits(b, proxy.root_module);
    // The DLL's options. A launcher passes its own to `install` instead.
    proxy.root_module.addAnonymousImport("config.zon", .{ .root_source_file = b.path("config.zon") });
    b.installArtifact(proxy);
    b.step("dll", "Build only azur-en-patch.dll").dependOn(&b.addInstallArtifact(proxy, .{}).step);

}

/// What the text hooks need beside their own sources: the embedded font and MinHook.
fn addFontAndHooks(b: *Build, module: *Build.Module, font_file: Build.LazyPath) void {
    module.addAnonymousImport("english-font", .{ .root_source_file = font_file });
    inline for (.{ "CrimsonPro", "Alegreya", "Lora", "Fraunces", "AlegreyaSans", "YsabeauOffice", "ProzaLibre", "SourceSans3", "Cabin" }) |name| {
        module.addAnonymousImport("english-font-" ++ name, .{ .root_source_file = b.path("assets/fonts/" ++ name ++ ".ttf") });
    }
    module.addCSourceFiles(.{
        .root = b.path("vendor/minhook/src"),
        .files = &.{ "buffer.c", "hook.c", "trampoline.c", "hde/hde64.c" },
        .flags = &.{"-fno-sanitize=undefined"},
    });
}

// Only personal edits are optional. The base CHS map lives beside the JP catalogs.
fn addPersonalEdits(b: *Build, module: *Build.Module) void {
    const path = ".local/chs/edits.bin";
    const blob = if (b.build_root.handle.access(b.graph.io, path, .{})) b.path(path) else |err| switch (err) {
        error.FileNotFound => b.addWriteFiles().add("edits.bin", "AZEN0001\x00\x00\x00\x00"),
        else => std.process.fatal("Cannot read {s}: {t}", .{ path, err }),
    };
    module.addAnonymousImport("edits.bin", .{ .root_source_file = blob });
}

const Build = std.Build;
const std = @import("std");
