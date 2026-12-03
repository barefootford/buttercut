# Changing Where Export Copies Go

Ask whether the user means just this library or every library.

- **This library:** `ruby lib/buttercut/library.rb [library-name] update_metadata export_location "/full/path"`. Pass `""` to put it back on the global location.
- **Every library:** in `libraries/settings.yaml`, set `export_location` and `save_to_location: true`. Write the path in single quotes (`export_location: '~/Movies/Exports'`, or `'~/Desktop'` when the Desktop is fine); on Windows use the `C:/Users/...` form.
- **Stop copies:** set `save_to_location: false` in `libraries/settings.yaml`.

Paths must be absolute or start with `~/`.

A library's own location beats the global one, even when `save_to_location` is false. So when the user wants copies to stop, or all to land in one place, run `export_copy` for their libraries and clear the per-library locations they mean.
