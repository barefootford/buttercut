# Changing Where Export Copies Go

Ask whether the user means just this library or every library.

- **This library:** `ruby lib/buttercut/library.rb [library-name] update_metadata export_copy_dir "/full/path"`. Pass `""` to put it back on the global folder.
- **Every library:** in `libraries/settings.yaml`, set `export_copy_dir` and `save_to_desktop_after_export: true`. Write the path in single quotes (`export_copy_dir: '~/Movies/Exports'`); on Windows use the `C:/Users/...` form.

Paths must be absolute or start with `~/`.

A library's own folder beats the global one, even when global copies are off. So when the user wants copies to stop, or all to land in one place, run `export_copy` for their libraries and clear the per-library folders they mean.
