pub const Config = struct {
    cdnsv_url: [:0]const u8,
    resource_url: [:0]const u8,
    backup_resource_url: ?[:0]const u8 = null,
    logsv_url: [:0]const u8,
    log_http_requests: bool,
    english_translation: bool = true,
    english_font: bool = true,
    language_toggle_key: u32 = 0x78,
    disable_close_camera_fade: bool = true,
    experimental_core_path: ?[:0]const u8 = null,
    experimental_core_sha256: ?[:0]const u8 = null,
    experimental_vstrings_path: ?[:0]const u8 = null,
    experimental_vstrings_sha256: ?[:0]const u8 = null,
};

pub const config: Config = @import("config.zon");
