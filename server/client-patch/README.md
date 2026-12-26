# Azurepro 1.1 client patch

Run `build.cmd` and `play.cmd` from the repository root with the 1.1 beta client. Fresh builds include both the Simplified Chinese and Japanese translation catalogs. No separate editor, Python or manual catalog download is required to play. Press F9 to switch languages.

The [weewoo branch](https://gitlab.com/kowa-lski/azur-en-patch/-/tree/weewoo) maintains the patch. Run `server\update-en-patch.cmd` to import a published revision. The updater checks the packaged map against the game revision, translation sources and Japanese catalogs before replacing the package. Commit the resulting package changes in Azurepro.

Only personal overrides are optional. To load edits from an editor checkout, use `-CatalogDirectory <checkout>\.local\chs`. The updater also looks for a sibling `azur-en-patch-weewoo` checkout. Personal edits stay outside Git. Use `-ChsTables <export.zip>` only to refresh a configured editor from matching tables. Shared translation updates must first be bundled in weewoo.

The compiled translations are part of that copy, so players need no translation service or Python. Source changes require Zig 0.16.0. The launcher is installed as `Azurepro.exe` beside the official executable, which is not changed.

The launcher keeps the controlled character opaque when the camera gets close. Set `.disable_close_camera_fade = false` in `config.zon` and rebuild to restore the game's original close-camera fade.
