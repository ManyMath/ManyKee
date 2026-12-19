//! FFI for the Recycle Bin, batched entry changes, history and attachments.
//!
//! Structured results come back as JSON strings, freed with
//! `kpxc_string_free`; attachment contents come back as a byte buffer,
//! freed with `kpxc_bytes_free`.

use std::ffi::{c_char, c_int, CString};

use keepassxc::{
    apply_entry_changes, empty_recycle_bin, entry_history, parse_entry_changes, read_attachment,
    recycle_bin_info, remove_attachment, restore_entry, restore_entry_version, restore_group,
    set_attachment, EntryExt, KeePassXcError,
};
use serde::Serialize;
use uuid::Uuid;
use zeroize::Zeroize;

use crate::database::KpxcDatabase;
use crate::error::{
    check_live_db, check_null, clear_last_error, cstr_to_str, set_error_from_kpxc, set_last_error,
    KPXC_ERR_INVALID_UTF8, KPXC_ERR_NULL_PTR, KPXC_ERR_PANIC, KPXC_OK,
};

fn parse_uuid(text: &str) -> Result<Uuid, c_int> {
    Uuid::parse_str(text).map_err(|error| {
        set_last_error(&format!("Invalid UUID '{}': {}", text, error));
        KPXC_ERR_INVALID_UTF8
    })
}

fn json_string<T: Serialize>(value: &T) -> *mut c_char {
    match serde_json::to_string(value) {
        Ok(json) => match CString::new(json) {
            Ok(json) => json.into_raw(),
            Err(_) => {
                set_last_error("JSON contains a null byte");
                std::ptr::null_mut()
            }
        },
        Err(error) => {
            set_last_error(&format!("Failed to serialize: {}", error));
            std::ptr::null_mut()
        }
    }
}

fn status(result: Result<(), KeePassXcError>) -> c_int {
    match result {
        Ok(()) => KPXC_OK,
        Err(error) => set_error_from_kpxc(&error),
    }
}

/// The Recycle Bin settings as JSON: `{"enabled": bool, "uuid": string|null}`.
///
/// # Safety
///
/// `db` must be null or a live handle returned by this library, not in use by
/// another call.
#[no_mangle]
pub unsafe extern "C" fn kpxc_database_recycle_bin(db: *mut KpxcDatabase) -> *mut c_char {
    crate::error::catch_unwind(std::ptr::null_mut(), move || {
        clear_last_error();
        check_live_db!(db, std::ptr::null_mut());
        let db = unsafe { &*db };
        json_string(&recycle_bin_info(&db.0))
    })
}

/// Permanently deletes everything in the Recycle Bin.
///
/// # Safety
///
/// `db` must be null or a live handle returned by this library, not in use by
/// another call.
#[no_mangle]
pub unsafe extern "C" fn kpxc_database_empty_recycle_bin(db: *mut KpxcDatabase) -> c_int {
    crate::error::catch_unwind(KPXC_ERR_PANIC, move || {
        clear_last_error();
        check_live_db!(db, KPXC_ERR_NULL_PTR);
        let db = unsafe { &mut *db };
        status(empty_recycle_bin(&mut db.0).map(|_| ()))
    })
}

/// Moves an entry out of the Recycle Bin to the group it was deleted from.
///
/// # Safety
///
/// `db` must be null or a live handle returned by this library, not in use by
/// another call. `entry_uuid` must be null or a NUL-terminated string.
#[no_mangle]
pub unsafe extern "C" fn kpxc_entry_restore(
    db: *mut KpxcDatabase,
    entry_uuid: *const c_char,
) -> c_int {
    crate::error::catch_unwind(KPXC_ERR_PANIC, move || {
        clear_last_error();
        check_live_db!(db, KPXC_ERR_NULL_PTR);
        let uuid = match parse_uuid(cstr_to_str!(entry_uuid, KPXC_ERR_NULL_PTR)) {
            Ok(uuid) => uuid,
            Err(code) => return code,
        };
        let db = unsafe { &mut *db };
        status(restore_entry(&mut db.0, uuid).map(|_| ()))
    })
}

/// Moves a group out of the Recycle Bin to the group it was deleted from.
///
/// # Safety
///
/// `db` must be null or a live handle returned by this library, not in use by
/// another call. `group_uuid` must be null or a NUL-terminated string.
#[no_mangle]
pub unsafe extern "C" fn kpxc_group_restore(
    db: *mut KpxcDatabase,
    group_uuid: *const c_char,
) -> c_int {
    crate::error::catch_unwind(KPXC_ERR_PANIC, move || {
        clear_last_error();
        check_live_db!(db, KPXC_ERR_NULL_PTR);
        let uuid = match parse_uuid(cstr_to_str!(group_uuid, KPXC_ERR_NULL_PTR)) {
            Ok(uuid) => uuid,
            Err(code) => return code,
        };
        let db = unsafe { &mut *db };
        status(restore_group(&mut db.0, uuid).map(|_| ()))
    })
}

/// Applies a JSON array of entry changes as one edit (one history item).
/// See `keepassxc::EntryChange` for the shape.
///
/// # Safety
///
/// `db` must be null or a live handle returned by this library, not in use by
/// another call. `entry_uuid` and `changes_json` must each be null or a
/// NUL-terminated string.
#[no_mangle]
pub unsafe extern "C" fn kpxc_entry_apply_changes(
    db: *mut KpxcDatabase,
    entry_uuid: *const c_char,
    changes_json: *const c_char,
) -> c_int {
    crate::error::catch_unwind(KPXC_ERR_PANIC, move || {
        clear_last_error();
        check_live_db!(db, KPXC_ERR_NULL_PTR);
        let uuid = match parse_uuid(cstr_to_str!(entry_uuid, KPXC_ERR_NULL_PTR)) {
            Ok(uuid) => uuid,
            Err(code) => return code,
        };
        let changes = match parse_entry_changes(cstr_to_str!(changes_json, KPXC_ERR_NULL_PTR)) {
            Ok(changes) => changes,
            Err(error) => return set_error_from_kpxc(&error),
        };
        let db = unsafe { &mut *db };
        let meta = db.0.meta.clone();
        status(apply_entry_changes(&mut db.0.root, uuid, &meta, &changes))
    })
}

/// An entry's previous versions as JSON, newest first.
///
/// # Safety
///
/// `db` must be null or a live handle returned by this library, not in use by
/// another call. `entry_uuid` must be null or a NUL-terminated string.
#[no_mangle]
pub unsafe extern "C" fn kpxc_entry_history(
    db: *mut KpxcDatabase,
    entry_uuid: *const c_char,
) -> *mut c_char {
    crate::error::catch_unwind(std::ptr::null_mut(), move || {
        clear_last_error();
        check_live_db!(db, std::ptr::null_mut());
        let uuid = match parse_uuid(cstr_to_str!(entry_uuid, std::ptr::null_mut())) {
            Ok(uuid) => uuid,
            Err(_) => return std::ptr::null_mut(),
        };
        let db = unsafe { &*db };
        match db.0.root.find_entry_by_uuid(uuid) {
            Some(entry) => json_string(&entry_history(entry)),
            None => {
                set_last_error(&format!("Entry not found: {}", uuid));
                std::ptr::null_mut()
            }
        }
    })
}

/// Makes an entry match its history item `index` (newest first) again.
///
/// # Safety
///
/// `db` must be null or a live handle returned by this library, not in use by
/// another call. `entry_uuid` must be null or a NUL-terminated string.
#[no_mangle]
pub unsafe extern "C" fn kpxc_entry_restore_version(
    db: *mut KpxcDatabase,
    entry_uuid: *const c_char,
    index: usize,
) -> c_int {
    crate::error::catch_unwind(KPXC_ERR_PANIC, move || {
        clear_last_error();
        check_live_db!(db, KPXC_ERR_NULL_PTR);
        let uuid = match parse_uuid(cstr_to_str!(entry_uuid, KPXC_ERR_NULL_PTR)) {
            Ok(uuid) => uuid,
            Err(code) => return code,
        };
        let db = unsafe { &mut *db };
        let meta = db.0.meta.clone();
        status(restore_entry_version(&mut db.0.root, uuid, &meta, index))
    })
}

/// Reads an attachment. Returns its bytes and writes their count to
/// `out_len`, or returns null if the entry or attachment does not exist. An
/// empty attachment returns a non-null pointer with a length of zero. Free
/// the buffer with `kpxc_bytes_free`.
///
/// # Safety
///
/// `db` must be null or a live handle returned by this library, not in use by
/// another call. `entry_uuid` and `name` must each be null or a
/// NUL-terminated string. `out_len` must be null or point to writable memory.
#[no_mangle]
pub unsafe extern "C" fn kpxc_entry_attachment_get(
    db: *mut KpxcDatabase,
    entry_uuid: *const c_char,
    name: *const c_char,
    out_len: *mut usize,
) -> *mut u8 {
    crate::error::catch_unwind(std::ptr::null_mut(), move || {
        clear_last_error();
        check_live_db!(db, std::ptr::null_mut());
        check_null!(out_len, std::ptr::null_mut());
        let uuid = match parse_uuid(cstr_to_str!(entry_uuid, std::ptr::null_mut())) {
            Ok(uuid) => uuid,
            Err(_) => return std::ptr::null_mut(),
        };
        let name = cstr_to_str!(name, std::ptr::null_mut());
        let db = unsafe { &*db };
        let Some(entry) = db.0.root.find_entry_by_uuid(uuid) else {
            set_last_error(&format!("Entry not found: {}", uuid));
            return std::ptr::null_mut();
        };
        let Some(data) = read_attachment(entry, name) else {
            set_last_error("Attachment not found");
            return std::ptr::null_mut();
        };
        let boxed = data.into_boxed_slice();
        unsafe { *out_len = boxed.len() };
        Box::into_raw(boxed) as *mut u8
    })
}

/// Frees a buffer returned by `kpxc_entry_attachment_get`, overwriting it
/// with zeros first.
///
/// # Safety
///
/// `ptr` must be null or a buffer returned by this library with the `len` it
/// reported, not already freed.
#[no_mangle]
pub unsafe extern "C" fn kpxc_bytes_free(ptr: *mut u8, len: usize) {
    crate::error::catch_unwind((), move || {
        if ptr.is_null() {
            return;
        }
        let mut boxed = unsafe { Box::from_raw(std::ptr::slice_from_raw_parts_mut(ptr, len)) };
        boxed.zeroize();
    })
}

/// Adds an attachment, or replaces one with the same name.
///
/// # Safety
///
/// `db` must be null or a live handle returned by this library, not in use by
/// another call. `entry_uuid` and `name` must each be null or a
/// NUL-terminated string. `data` must point to `len` readable bytes, or be
/// null when `len` is zero.
#[no_mangle]
pub unsafe extern "C" fn kpxc_entry_attachment_set(
    db: *mut KpxcDatabase,
    entry_uuid: *const c_char,
    name: *const c_char,
    data: *const u8,
    len: usize,
) -> c_int {
    crate::error::catch_unwind(KPXC_ERR_PANIC, move || {
        clear_last_error();
        check_live_db!(db, KPXC_ERR_NULL_PTR);
        let uuid = match parse_uuid(cstr_to_str!(entry_uuid, KPXC_ERR_NULL_PTR)) {
            Ok(uuid) => uuid,
            Err(code) => return code,
        };
        let name = cstr_to_str!(name, KPXC_ERR_NULL_PTR);
        let bytes = if len == 0 {
            Vec::new()
        } else {
            check_null!(data, KPXC_ERR_NULL_PTR);
            unsafe { std::slice::from_raw_parts(data, len) }.to_vec()
        };
        let db = unsafe { &mut *db };
        let meta = db.0.meta.clone();
        status(set_attachment(&mut db.0.root, uuid, &meta, name, bytes))
    })
}

/// Removes an attachment.
///
/// # Safety
///
/// `db` must be null or a live handle returned by this library, not in use by
/// another call. `entry_uuid` and `name` must each be null or a
/// NUL-terminated string.
#[no_mangle]
pub unsafe extern "C" fn kpxc_entry_attachment_remove(
    db: *mut KpxcDatabase,
    entry_uuid: *const c_char,
    name: *const c_char,
) -> c_int {
    crate::error::catch_unwind(KPXC_ERR_PANIC, move || {
        clear_last_error();
        check_live_db!(db, KPXC_ERR_NULL_PTR);
        let uuid = match parse_uuid(cstr_to_str!(entry_uuid, KPXC_ERR_NULL_PTR)) {
            Ok(uuid) => uuid,
            Err(code) => return code,
        };
        let name = cstr_to_str!(name, KPXC_ERR_NULL_PTR);
        let db = unsafe { &mut *db };
        let meta = db.0.meta.clone();
        status(remove_attachment(&mut db.0.root, uuid, &meta, name))
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::ffi::CStr;

    use keepassxc::{delete_entry, fields, new_database, DatabaseConfig, Entry, EntryFieldExt};

    use crate::error::{KPXC_ERR_INVALID_EDIT, KPXC_ERR_NOT_FOUND};

    /// A registered handle holding one entry. Freed by the caller.
    fn make_db() -> (*mut KpxcDatabase, CString) {
        let mut db = new_database(DatabaseConfig::default());
        let mut entry = Entry::new();
        entry.set_field(fields::TITLE, "Mail", false);
        let uuid = CString::new(entry.uuid.to_string()).unwrap();
        db.root.entries.push(entry);
        (crate::database::into_raw_registered(KpxcDatabase(db)), uuid)
    }

    fn take_string(ptr: *mut c_char) -> String {
        assert!(!ptr.is_null(), "{:?}", unsafe {
            CStr::from_ptr(crate::kpxc_last_error())
        });
        let text = unsafe { CStr::from_ptr(ptr) }.to_str().unwrap().to_string();
        unsafe { crate::kpxc_string_free(ptr) };
        text
    }

    #[test]
    fn changes_history_and_restore_cross_the_boundary() {
        let (db, uuid) = make_db();
        let changes = CString::new(
            r#"[{"op":"set_field","name":"PIN","value":"1234","protected":true},
                {"op":"set_expiry","expires":"2027-01-01T00:00:00Z"}]"#,
        )
        .unwrap();
        assert_eq!(
            unsafe { kpxc_entry_apply_changes(db, uuid.as_ptr(), changes.as_ptr()) },
            KPXC_OK
        );
        let bad = CString::new(r#"[{"op":"remove_field","name":"Title"}]"#).unwrap();
        assert_eq!(
            unsafe { kpxc_entry_apply_changes(db, uuid.as_ptr(), bad.as_ptr()) },
            KPXC_ERR_INVALID_EDIT
        );

        let history = take_string(unsafe { kpxc_entry_history(db, uuid.as_ptr()) });
        let history: serde_json::Value = serde_json::from_str(&history).unwrap();
        assert_eq!(history.as_array().unwrap().len(), 1);
        assert_eq!(history[0]["changed"], serde_json::json!(["PIN", "Expiry"]));

        assert_eq!(
            unsafe { kpxc_entry_restore_version(db, uuid.as_ptr(), 0) },
            KPXC_OK
        );
        let db_ref = unsafe { &*db };
        let entry = db_ref
            .0
            .root
            .find_entry_by_uuid(Uuid::parse_str(uuid.to_str().unwrap()).unwrap())
            .unwrap();
        assert!(!entry.fields.contains_key("PIN"));
        unsafe { crate::database::kpxc_database_free(db) };
    }

    #[test]
    fn fields_named_like_payload_keys_stay_apart_from_the_metadata() {
        let (db, uuid) = make_db();
        let changes = CString::new(
            r#"[{"op":"set_field","name":"expires","value":"field value"},
                {"op":"set_field","name":"attachments","value":"other value"},
                {"op":"set_expiry","expires":"2027-01-01T00:00:00Z"}]"#,
        )
        .unwrap();
        assert_eq!(
            unsafe { kpxc_entry_apply_changes(db, uuid.as_ptr(), changes.as_ptr()) },
            KPXC_OK
        );
        let payload =
            take_string(unsafe { crate::entry::kpxc_entry_read_fields(db, uuid.as_ptr()) });
        let payload: serde_json::Value = serde_json::from_str(&payload).unwrap();
        assert_eq!(payload["fields"]["expires"], "field value");
        assert_eq!(payload["fields"]["attachments"], "other value");
        assert_eq!(payload["expires"], "2027-01-01T00:00:00Z");
        assert_eq!(payload["attachments"], serde_json::json!([]));
        unsafe { crate::database::kpxc_database_free(db) };
    }

    #[test]
    fn attachments_cross_the_boundary() {
        let (db, uuid) = make_db();
        let name = CString::new("notes.txt").unwrap();
        let data = b"hello";
        assert_eq!(
            unsafe {
                kpxc_entry_attachment_set(db, uuid.as_ptr(), name.as_ptr(), data.as_ptr(), 5)
            },
            KPXC_OK
        );
        let mut len = 0usize;
        let ptr = unsafe { kpxc_entry_attachment_get(db, uuid.as_ptr(), name.as_ptr(), &mut len) };
        assert!(!ptr.is_null());
        assert_eq!(unsafe { std::slice::from_raw_parts(ptr, len) }, data);
        unsafe { kpxc_bytes_free(ptr, len) };

        let empty = CString::new("empty").unwrap();
        assert_eq!(
            unsafe {
                kpxc_entry_attachment_set(db, uuid.as_ptr(), empty.as_ptr(), std::ptr::null(), 0)
            },
            KPXC_OK
        );
        let ptr = unsafe { kpxc_entry_attachment_get(db, uuid.as_ptr(), empty.as_ptr(), &mut len) };
        assert!(!ptr.is_null());
        assert_eq!(len, 0);
        unsafe { kpxc_bytes_free(ptr, len) };

        assert_eq!(
            unsafe { kpxc_entry_attachment_remove(db, uuid.as_ptr(), name.as_ptr()) },
            KPXC_OK
        );
        assert!(
            unsafe { kpxc_entry_attachment_get(db, uuid.as_ptr(), name.as_ptr(), &mut len) }
                .is_null()
        );
        unsafe { kpxc_bytes_free(std::ptr::null_mut(), 0) };
        unsafe { crate::database::kpxc_database_free(db) };
    }

    #[test]
    fn recycle_bin_restore_and_empty_cross_the_boundary() {
        let (db, uuid) = make_db();
        let info = take_string(unsafe { kpxc_database_recycle_bin(db) });
        assert_eq!(info, r#"{"enabled":true,"uuid":null}"#);

        let entry_uuid = Uuid::parse_str(uuid.to_str().unwrap()).unwrap();
        assert_eq!(
            unsafe { kpxc_entry_restore(db, uuid.as_ptr()) },
            KPXC_ERR_INVALID_EDIT
        );
        delete_entry(&mut unsafe { &mut *db }.0, entry_uuid, true).unwrap();
        let info: serde_json::Value =
            serde_json::from_str(&take_string(unsafe { kpxc_database_recycle_bin(db) })).unwrap();
        assert!(info["uuid"].is_string());

        assert_eq!(unsafe { kpxc_entry_restore(db, uuid.as_ptr()) }, KPXC_OK);
        delete_entry(&mut unsafe { &mut *db }.0, entry_uuid, true).unwrap();
        assert_eq!(unsafe { kpxc_database_empty_recycle_bin(db) }, KPXC_OK);
        assert_eq!(
            unsafe { kpxc_entry_restore(db, uuid.as_ptr()) },
            KPXC_ERR_NOT_FOUND
        );
        let missing = CString::new(Uuid::new_v4().to_string()).unwrap();
        assert_eq!(
            unsafe { kpxc_group_restore(db, missing.as_ptr()) },
            KPXC_ERR_NOT_FOUND
        );
        unsafe { crate::database::kpxc_database_free(db) };
    }
}
