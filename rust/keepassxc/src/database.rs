//! Database save helpers.

use std::fs::{remove_file, rename, File, OpenOptions};
use std::io::{BufWriter, Write};
use std::path::Path;

use uuid::Uuid;

use keepass::config::DatabaseVersion;

use crate::{Database, DatabaseConfig, DatabaseKey, KeePassXcError, Times};

/// The KDBX version a database was read as, and will be saved as: "3.1",
/// "4.0" or "4.1".
pub fn kdbx_version(db: &Database) -> String {
    match db.config.version {
        DatabaseVersion::KDB(minor) => format!("1.{minor}"),
        DatabaseVersion::KDB2(minor) => format!("2.{minor}"),
        DatabaseVersion::KDB3(minor) => format!("3.{minor}"),
        DatabaseVersion::KDB4(minor) => format!("4.{minor}"),
    }
}

/// Whether the database can only be saved after [`upgrade_to_kdbx4`]. ManyKee
/// writes KDBX 4 only, so a vault read from a KDBX 3.1 file needs the
/// upgrade first.
pub fn needs_kdbx4_upgrade(db: &Database) -> bool {
    matches!(db.config.version, DatabaseVersion::KDB3(_))
}

/// Switch a database read from a KDBX 3.1 file to KDBX 4.0, so the next save
/// writes KDBX 4. The cipher, key derivation settings, entries and
/// attachments are kept. A KDBX 4 database is left as it is.
///
/// Saving never does this by itself: a KDBX 3.1 database still fails to
/// save until the caller has upgraded it, so no surface can change a file's
/// format without asking first.
pub fn upgrade_to_kdbx4(db: &mut Database) {
    if needs_kdbx4_upgrade(db) {
        db.config.version = DatabaseVersion::KDB4(0);
    }
}

/// Create a new, empty database the way KeePassXC does: with the recycle
/// bin enabled.
///
/// keepass-rs's `Database::new` leaves `meta.recyclebin_enabled` unset,
/// which the recycle-bin helpers treat as disabled, so a vault built from
/// it could never soft-delete anything until something else flipped the
/// flag. Every surface that creates a fresh database (FFI, WASM) must go
/// through this constructor.
pub fn new_database(config: DatabaseConfig) -> Database {
    let mut db = Database::new(config);
    db.meta.recyclebin_enabled = Some(true);
    db.meta.recyclebin_changed = Some(Times::now());
    db
}

/// Parse a database from a byte slice.
pub fn open_bytes(bytes: &[u8], key: DatabaseKey) -> Result<Database, KeePassXcError> {
    Database::parse(bytes, key).map_err(KeePassXcError::Open)
}

/// Save a database to a byte vector.
pub fn save_bytes(db: &Database, key: DatabaseKey) -> Result<Vec<u8>, KeePassXcError> {
    let mut buffer = Vec::new();
    db.save(&mut buffer, key).map_err(KeePassXcError::Save)?;
    Ok(buffer)
}

/// Save a database atomically by writing to a temporary file and renaming it.
///
/// The temporary file is created in the same directory as `path` so the final
/// rename stays on the same filesystem.
///
/// On Windows this uses `ReplaceFileW` when the destination already exists so
/// replace-existing saves remain atomic and the original file is preserved on
/// failure.
///
/// On Unix the replacement keeps the existing file's permission bits, and a
/// database saved to a new path is created owner-only (`0600`).
pub fn save_atomic(db: &Database, path: &Path, key: DatabaseKey) -> Result<(), KeePassXcError> {
    let directory = path
        .parent()
        .filter(|parent| !parent.as_os_str().is_empty())
        .unwrap_or_else(|| Path::new("."));

    let file_name = path
        .file_name()
        .and_then(|name| name.to_str())
        .unwrap_or("database.kdbx");
    let temp_path = directory.join(format!(".{file_name}.{}.tmp", Uuid::new_v4()));

    let mut options = OpenOptions::new();
    options.write(true).create_new(true);
    restrict_new_file_mode(&mut options);
    let file = options.open(&temp_path)?;
    // The rename below swaps in the temp file's inode, so any permissions the
    // destination had are lost unless they are copied over first.
    if let Err(error) = copy_destination_permissions(path, &file) {
        drop(file);
        let _ = remove_file(&temp_path);
        return Err(KeePassXcError::Io(error));
    }
    let mut writer = BufWriter::new(file);

    let save_result = db.save(&mut writer, key);
    if let Err(error) = save_result {
        let _ = writer.flush();
        drop(writer);
        let _ = remove_file(&temp_path);
        return Err(KeePassXcError::Save(error));
    }

    writer.flush()?;
    writer.get_ref().sync_all()?;
    drop(writer);

    if let Err(error) = replace_destination(&temp_path, path) {
        let _ = remove_file(&temp_path);
        return Err(KeePassXcError::Io(error));
    }

    Ok(())
}

/// Create the temp file owner-only. Without this it gets the process umask
/// default (typically `0644`), and a first save of a vault would leave it
/// world-readable.
#[cfg(unix)]
fn restrict_new_file_mode(options: &mut OpenOptions) {
    use std::os::unix::fs::OpenOptionsExt;
    options.mode(0o600);
}

#[cfg(not(unix))]
fn restrict_new_file_mode(_options: &mut OpenOptions) {}

/// Give the temp file the permission bits of the file it is about to
/// replace, so saving over a `0600` vault does not turn it into `0644` (or
/// tighten a deliberately shared `0640` one).
#[cfg(unix)]
fn copy_destination_permissions(destination: &Path, temp: &File) -> std::io::Result<()> {
    use std::fs::Permissions;
    use std::os::unix::fs::PermissionsExt;

    let Ok(metadata) = std::fs::metadata(destination) else {
        return Ok(());
    };
    if !metadata.is_file() {
        return Ok(());
    }
    let mode = metadata.permissions().mode() & 0o777;
    temp.set_permissions(Permissions::from_mode(mode))
}

/// `ReplaceFileW` already keeps the replaced file's attributes and ACLs.
#[cfg(not(unix))]
fn copy_destination_permissions(_destination: &Path, _temp: &File) -> std::io::Result<()> {
    Ok(())
}

#[cfg(not(windows))]
fn replace_destination(temp_path: &Path, path: &Path) -> std::io::Result<()> {
    rename(temp_path, path)
}

#[cfg(windows)]
fn replace_destination(temp_path: &Path, path: &Path) -> std::io::Result<()> {
    use std::iter::once;
    use std::os::windows::ffi::OsStrExt;
    use windows_sys::Win32::Storage::FileSystem::ReplaceFileW;

    if !path.exists() {
        return rename(temp_path, path);
    }

    let path_wide: Vec<u16> = path.as_os_str().encode_wide().chain(once(0)).collect();
    let temp_wide: Vec<u16> = temp_path.as_os_str().encode_wide().chain(once(0)).collect();

    let result = unsafe {
        ReplaceFileW(
            path_wide.as_ptr(),
            temp_wide.as_ptr(),
            std::ptr::null(),
            0,
            std::ptr::null_mut(),
            std::ptr::null_mut(),
        )
    };
    if result == 0 {
        return Err(std::io::Error::last_os_error());
    }

    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{delete_entry, fields, Entry, EntryExt, GroupExt};

    #[cfg(unix)]
    fn file_mode(path: &Path) -> u32 {
        use std::os::unix::fs::PermissionsExt;
        std::fs::metadata(path).unwrap().permissions().mode() & 0o777
    }

    #[cfg(unix)]
    #[test]
    fn save_atomic_preserves_existing_permissions() {
        use std::fs::Permissions;
        use std::os::unix::fs::PermissionsExt;

        let dir = tempfile::tempdir().unwrap();
        let db = new_database(DatabaseConfig::default());

        // 0600 is the reported case (a private vault turned 0644); 0640 is
        // neither the umask default nor the new-file mode, so it can only
        // survive if it is actually copied.
        for mode in [0o600, 0o640] {
            let path = dir.path().join(format!("vault-{mode:o}.kdbx"));
            save_atomic(&db, &path, DatabaseKey::new().with_password("test")).unwrap();
            std::fs::set_permissions(&path, Permissions::from_mode(mode)).unwrap();

            save_atomic(&db, &path, DatabaseKey::new().with_password("test")).unwrap();

            assert_eq!(
                file_mode(&path),
                mode,
                "saving over a {mode:o} vault must keep its permissions"
            );
            open_bytes(
                &std::fs::read(&path).unwrap(),
                DatabaseKey::new().with_password("test"),
            )
            .expect("replaced file must still be a valid database");
        }
    }

    #[cfg(unix)]
    #[test]
    fn save_atomic_creates_new_files_owner_only() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("new.kdbx");
        let db = new_database(DatabaseConfig::default());

        save_atomic(&db, &path, DatabaseKey::new().with_password("test")).unwrap();

        let mode = file_mode(&path);
        assert_eq!(
            mode & 0o077,
            0,
            "new vault must not be group/world accessible, got {mode:o}"
        );
        assert_ne!(mode & 0o600, 0, "owner must keep access, got {mode:o}");
    }

    #[test]
    fn new_database_enables_recycle_bin() {
        let db = new_database(DatabaseConfig::default());
        assert_eq!(db.meta.recyclebin_enabled, Some(true));
        assert!(db.meta.recyclebin_changed.is_some());
        assert!(
            db.root.groups.is_empty(),
            "the bin itself is created lazily"
        );
    }

    #[test]
    fn new_database_can_soft_delete() {
        let mut db = new_database(DatabaseConfig::default());
        let mut entry = Entry::new();
        entry.set_unprotected(fields::TITLE, "Recyclable");
        let uuid = entry.uuid;
        db.root.add_entry(entry);

        delete_entry(&mut db, uuid, true).expect("soft delete on a fresh database");

        let bin_uuid = db.meta.recyclebin_uuid.expect("bin created on demand");
        let bin = db.root.find_group_by_uuid(bin_uuid).unwrap();
        assert!(bin.entries.iter().any(|e| e.uuid == uuid));
    }
}
