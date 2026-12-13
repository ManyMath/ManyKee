//! Entry edits beyond single fields: batched field changes, expiry, history
//! and attachments.
//!
//! Every change goes through [`update_entry`], so each call records one
//! history item, the way KeePassXC records one item per saved edit.

use chrono::{NaiveDateTime, SecondsFormat};
use keepass::db::{fields, Attachment, Entry, Group, Meta, Value};
use serde::{Deserialize, Serialize};
use uuid::Uuid;

use crate::entry::{update_entry, EntryExt};
use crate::error::KeePassXcError;

/// The fields every KeePass entry has. They can be changed but not removed
/// or renamed.
pub const STANDARD_FIELDS: [&str; 5] = [
    fields::TITLE,
    fields::USERNAME,
    fields::PASSWORD,
    fields::URL,
    fields::NOTES,
];

/// One change to an entry. A batch of changes is applied together and
/// records one history item.
#[derive(Debug, Clone, PartialEq, Eq, Deserialize)]
#[serde(tag = "op", rename_all = "snake_case")]
pub enum EntryChange {
    /// Add or replace a string field.
    SetField {
        name: String,
        value: String,
        #[serde(default)]
        protected: bool,
    },
    /// Mark an existing field protected or not, keeping its value.
    SetProtected { name: String, protected: bool },
    /// Remove a custom field.
    RemoveField { name: String },
    /// Rename a custom field, keeping its value and protection.
    RenameField { from: String, to: String },
    /// Set the expiry time (UTC, `YYYY-MM-DDTHH:MM:SS` with an optional `Z`),
    /// or clear it with `null`.
    SetExpiry { expires: Option<String> },
}

/// Parse a JSON array of [`EntryChange`]s, as sent over FFI and WASM.
pub fn parse_entry_changes(json: &str) -> Result<Vec<EntryChange>, KeePassXcError> {
    serde_json::from_str(json).map_err(|error| KeePassXcError::Parse(error.to_string()))
}

/// Apply `changes` to the entry `uuid` as one edit. Nothing changes if any
/// change is invalid.
pub fn apply_entry_changes(
    root: &mut Group,
    uuid: Uuid,
    meta: &Meta,
    changes: &[EntryChange],
) -> Result<(), KeePassXcError> {
    let entry = root
        .find_entry_by_uuid(uuid)
        .ok_or(KeePassXcError::EntryNotFound(uuid))?;
    // Validate against a scratch copy first, so a bad change leaves the
    // entry and its history alone.
    let mut scratch = entry.clone();
    scratch.history = None;
    for change in changes {
        apply_change(&mut scratch, change)?;
    }

    update_entry(root, uuid, meta, |entry| {
        for change in changes {
            apply_change(entry, change).expect("validated above");
        }
    })
}

fn apply_change(entry: &mut Entry, change: &EntryChange) -> Result<(), KeePassXcError> {
    match change {
        EntryChange::SetField {
            name,
            value,
            protected,
        } => {
            check_name(name)?;
            let value = if *protected {
                Value::protected(value.clone())
            } else {
                Value::unprotected(value.clone())
            };
            entry.fields.insert(name.clone(), value);
        }
        EntryChange::SetProtected { name, protected } => {
            let current = entry
                .fields
                .get(name)
                .ok_or_else(|| invalid(format!("the entry has no field named {name}")))?;
            if current.is_protected() != *protected {
                let value = current.get().clone();
                let value = if *protected {
                    Value::protected(value)
                } else {
                    Value::unprotected(value)
                };
                entry.fields.insert(name.clone(), value);
            }
        }
        EntryChange::RemoveField { name } => {
            check_custom(name)?;
            entry
                .fields
                .remove(name)
                .ok_or_else(|| invalid(format!("the entry has no field named {name}")))?;
        }
        EntryChange::RenameField { from, to } => {
            check_custom(from)?;
            check_custom(to)?;
            check_name(to)?;
            if from == to {
                return Ok(());
            }
            if entry.fields.contains_key(to) {
                return Err(invalid(format!("the entry already has a field named {to}")));
            }
            let value = entry
                .fields
                .remove(from)
                .ok_or_else(|| invalid(format!("the entry has no field named {from}")))?;
            entry.fields.insert(to.clone(), value);
        }
        EntryChange::SetExpiry { expires } => match expires {
            Some(text) => {
                entry.times.expiry = Some(parse_time(text)?);
                entry.times.expires = Some(true);
            }
            None => entry.times.expires = Some(false),
        },
    }
    Ok(())
}

fn check_name(name: &str) -> Result<(), KeePassXcError> {
    if name.trim().is_empty() {
        return Err(invalid("a field needs a name".to_string()));
    }
    if name != name.trim() {
        return Err(invalid(
            "a field name cannot start or end with a space".to_string(),
        ));
    }
    // KDBX keeps field names in XML, which cannot hold control characters.
    // The Dart bindings rely on this to keep their own keys apart.
    if name.chars().any(char::is_control) {
        return Err(invalid(
            "a field name cannot contain control characters".to_string(),
        ));
    }
    Ok(())
}

fn check_custom(name: &str) -> Result<(), KeePassXcError> {
    if STANDARD_FIELDS.contains(&name) {
        return Err(invalid(format!(
            "{name} is a standard field and cannot be removed or renamed"
        )));
    }
    Ok(())
}

fn invalid(message: String) -> KeePassXcError {
    KeePassXcError::InvalidEdit(message)
}

/// Parse a UTC time written as `YYYY-MM-DDTHH:MM:SS`, with optional
/// fractional seconds and a trailing `Z`.
pub fn parse_time(text: &str) -> Result<NaiveDateTime, KeePassXcError> {
    let trimmed = text.trim_end_matches('Z');
    NaiveDateTime::parse_from_str(trimmed, "%Y-%m-%dT%H:%M:%S%.f")
        .map_err(|_| invalid(format!("{text} is not a time")))
}

/// Write a UTC time as `YYYY-MM-DDTHH:MM:SSZ`.
pub fn format_time(time: NaiveDateTime) -> String {
    time.and_utc().to_rfc3339_opts(SecondsFormat::Secs, true)
}

/// When the entry expires, if it is set to.
pub fn entry_expiry(entry: &Entry) -> Option<NaiveDateTime> {
    if entry.times.expires == Some(true) {
        entry.times.expiry
    } else {
        None
    }
}

/// One previous version of an entry, as listed to the user.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct HistoryVersion {
    /// Position in the history, newest first. Pass it to
    /// [`restore_entry_version`].
    pub index: usize,
    /// When this version was saved, as `YYYY-MM-DDTHH:MM:SSZ`.
    pub modified: Option<String>,
    /// The version's title and username, blank when protected.
    pub title: String,
    pub username: String,
    /// Names of the fields and attachments that the next newer version (or
    /// the entry itself, for the newest item) changed.
    pub changed: Vec<String>,
}

/// List an entry's previous versions, newest first.
pub fn entry_history(entry: &Entry) -> Vec<HistoryVersion> {
    let Some(history) = entry.history.as_ref() else {
        return Vec::new();
    };
    let versions = history.get_entries();
    versions
        .iter()
        .enumerate()
        .map(|(index, version)| {
            let newer = if index == 0 {
                entry
            } else {
                &versions[index - 1]
            };
            HistoryVersion {
                index,
                modified: version.times.last_modification.map(format_time),
                title: plain_field(version, fields::TITLE),
                username: plain_field(version, fields::USERNAME),
                changed: changed_names(version, newer),
            }
        })
        .collect()
}

fn plain_field(entry: &Entry, name: &str) -> String {
    match entry.fields.get(name) {
        Some(value) if !value.is_protected() => value.get().clone(),
        _ => String::new(),
    }
}

fn changed_names(older: &Entry, newer: &Entry) -> Vec<String> {
    let mut names: Vec<String> = Vec::new();
    let mut note = |name: &str| {
        if !names.iter().any(|known| known == name) {
            names.push(name.to_string());
        }
    };
    // A standard field that is missing reads the same as an empty one.
    let blank_standard = |name: &str, value: &Value<String>| {
        STANDARD_FIELDS.contains(&name) && value.get().is_empty()
    };
    for (name, value) in &older.fields {
        match newer.fields.get(name) {
            Some(newer_value) if newer_value == value => {}
            None if blank_standard(name, value) => {}
            _ => note(name),
        }
    }
    for (name, value) in &newer.fields {
        if !older.fields.contains_key(name) && !blank_standard(name, value) {
            note(name);
        }
    }
    for (name, data) in &older.attachments {
        if newer.attachments.get(name) != Some(data) {
            note(name);
        }
    }
    for name in newer.attachments.keys() {
        if !older.attachments.contains_key(name) {
            note(name);
        }
    }
    if entry_expiry(older) != entry_expiry(newer) {
        note("Expiry");
    }
    if older.tags != newer.tags {
        note("Tags");
    }
    names.sort_by_key(|name| {
        STANDARD_FIELDS
            .iter()
            .position(|standard| standard == name)
            .unwrap_or(STANDARD_FIELDS.len())
    });
    names
}

/// Make the entry's content match its history item `index` again. The
/// current content goes into the history first, so the restore can itself
/// be undone. The entry keeps its UUID, place and usage counters.
pub fn restore_entry_version(
    root: &mut Group,
    uuid: Uuid,
    meta: &Meta,
    index: usize,
) -> Result<(), KeePassXcError> {
    let entry = root
        .find_entry_by_uuid(uuid)
        .ok_or(KeePassXcError::EntryNotFound(uuid))?;
    let version = entry
        .history
        .as_ref()
        .and_then(|history| history.get_entries().get(index))
        .cloned()
        .ok_or_else(|| invalid(format!("the entry has no version {index}")))?;

    update_entry(root, uuid, meta, move |entry| {
        let mut restored = version;
        restored.uuid = entry.uuid;
        restored.history = None;
        restored.previous_parent_group = entry.previous_parent_group;
        restored.times.creation = entry.times.creation;
        restored.times.last_access = entry.times.last_access;
        restored.times.location_changed = entry.times.location_changed;
        restored.times.usage_count = entry.times.usage_count;
        restored.times.last_modification = entry.times.last_modification;
        restored.history = entry.history.take();
        *entry = restored;
    })
}

/// An attachment's name and size, as listed to the user.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct AttachmentInfo {
    pub name: String,
    pub size: usize,
}

/// List an entry's attachments, sorted by name.
pub fn entry_attachments(entry: &Entry) -> Vec<AttachmentInfo> {
    let mut list: Vec<AttachmentInfo> = entry
        .attachments
        .iter()
        .map(|(name, attachment)| AttachmentInfo {
            name: name.clone(),
            size: attachment.get().len(),
        })
        .collect();
    list.sort_by(|a, b| a.name.cmp(&b.name));
    list
}

/// Read an attachment's contents.
pub fn read_attachment(entry: &Entry, name: &str) -> Option<Vec<u8>> {
    entry
        .attachments
        .get(name)
        .map(|attachment| attachment.get().clone())
}

/// Add an attachment, or replace one with the same name.
pub fn set_attachment(
    root: &mut Group,
    uuid: Uuid,
    meta: &Meta,
    name: &str,
    data: Vec<u8>,
) -> Result<(), KeePassXcError> {
    check_name(name)?;
    update_entry(root, uuid, meta, |entry| {
        entry.attachments.insert(
            name.to_string(),
            Attachment {
                data: Value::unprotected(data),
            },
        );
    })
}

/// Remove an attachment.
pub fn remove_attachment(
    root: &mut Group,
    uuid: Uuid,
    meta: &Meta,
    name: &str,
) -> Result<(), KeePassXcError> {
    let entry = root
        .find_entry_by_uuid(uuid)
        .ok_or(KeePassXcError::EntryNotFound(uuid))?;
    if !entry.attachments.contains_key(name) {
        return Err(invalid(format!("the entry has no attachment named {name}")));
    }
    update_entry(root, uuid, meta, |entry| {
        entry.attachments.remove(name);
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::EntryFieldExt;
    use keepass::db::Meta;

    fn setup() -> (Group, Uuid, Meta) {
        let mut root = Group::new("Root");
        let mut entry = Entry::new();
        entry.set_field(fields::TITLE, "Mail", false);
        entry.set_field(fields::USERNAME, "sam", false);
        entry.set_field(fields::PASSWORD, "pw-1", true);
        entry.set_field("PIN", "1234", true);
        let uuid = entry.uuid;
        root.entries.push(entry);
        (root, uuid, Meta::default())
    }

    fn entry(root: &Group, uuid: Uuid) -> &Entry {
        root.find_entry_by_uuid(uuid).unwrap()
    }

    fn history_len(root: &Group, uuid: Uuid) -> usize {
        entry(root, uuid)
            .history
            .as_ref()
            .map_or(0, |history| history.get_entries().len())
    }

    #[test]
    fn a_field_name_cannot_hold_control_characters() {
        let (mut root, uuid, meta) = setup();
        for change in [
            r#"[{"op": "set_field", "name": "\u0001expires", "value": "x"}]"#,
            r#"[{"op": "rename_field", "from": "PIN", "to": "Card\tPIN"}]"#,
        ] {
            let changes = parse_entry_changes(change).unwrap();
            let error = apply_entry_changes(&mut root, uuid, &meta, &changes).unwrap_err();
            assert!(error.to_string().contains("control characters"), "{error}");
        }
        assert_eq!(history_len(&root, uuid), 0);
    }

    #[test]
    fn a_standard_field_going_from_missing_to_empty_is_not_a_change() {
        let (mut root, uuid, meta) = setup();
        assert!(!entry(&root, uuid).fields.contains_key(fields::NOTES));
        let changes = parse_entry_changes(
            r#"[
              {"op": "set_field", "name": "Title", "value": "Mailbox"},
              {"op": "set_field", "name": "Notes", "value": ""},
              {"op": "set_field", "name": "Empty custom", "value": ""}
            ]"#,
        )
        .unwrap();
        apply_entry_changes(&mut root, uuid, &meta, &changes).unwrap();

        let history = entry_history(entry(&root, uuid));
        assert_eq!(history[0].changed, vec!["Title", "Empty custom"]);
    }

    #[test]
    fn a_batch_of_changes_records_one_history_item() {
        let (mut root, uuid, meta) = setup();
        let changes = parse_entry_changes(
            r#"[
              {"op": "set_field", "name": "Title", "value": "Mailbox"},
              {"op": "set_field", "name": "Recovery", "value": "r-1", "protected": true},
              {"op": "rename_field", "from": "PIN", "to": "Card PIN"},
              {"op": "set_expiry", "expires": "2027-01-31T12:00:00Z"}
            ]"#,
        )
        .unwrap();
        apply_entry_changes(&mut root, uuid, &meta, &changes).unwrap();

        let e = entry(&root, uuid);
        assert_eq!(e.get(fields::TITLE), Some("Mailbox"));
        assert!(e.fields["Recovery"].is_protected());
        assert!(!e.fields.contains_key("PIN"));
        assert_eq!(e.get("Card PIN"), Some("1234"));
        assert!(e.fields["Card PIN"].is_protected());
        assert_eq!(
            entry_expiry(e).map(format_time).as_deref(),
            Some("2027-01-31T12:00:00Z")
        );
        assert_eq!(history_len(&root, uuid), 1);
    }

    #[test]
    fn protection_can_change_without_the_value() {
        let (mut root, uuid, meta) = setup();
        let changes = [EntryChange::SetProtected {
            name: "PIN".into(),
            protected: false,
        }];
        apply_entry_changes(&mut root, uuid, &meta, &changes).unwrap();
        let pin = &entry(&root, uuid).fields["PIN"];
        assert!(!pin.is_protected());
        assert_eq!(pin.get(), "1234");
    }

    #[test]
    fn invalid_changes_leave_the_entry_alone() {
        let (mut root, uuid, meta) = setup();
        for change in [
            EntryChange::RemoveField {
                name: fields::PASSWORD.into(),
            },
            EntryChange::RenameField {
                from: fields::TITLE.into(),
                to: "Name".into(),
            },
            EntryChange::RenameField {
                from: "PIN".into(),
                to: fields::NOTES.into(),
            },
            EntryChange::RemoveField {
                name: "Missing".into(),
            },
            EntryChange::SetField {
                name: " ".into(),
                value: "x".into(),
                protected: false,
            },
            EntryChange::SetExpiry {
                expires: Some("tomorrow".into()),
            },
        ] {
            // A valid change first, to check that nothing is half applied.
            let batch = [
                EntryChange::SetField {
                    name: fields::TITLE.into(),
                    value: "Changed".into(),
                    protected: false,
                },
                change.clone(),
            ];
            let result = apply_entry_changes(&mut root, uuid, &meta, &batch);
            assert!(
                matches!(result, Err(KeePassXcError::InvalidEdit(_))),
                "{change:?}"
            );
            assert_eq!(entry(&root, uuid).get(fields::TITLE), Some("Mail"));
            assert_eq!(history_len(&root, uuid), 0);
        }
    }

    #[test]
    fn renaming_onto_another_field_is_refused() {
        let (mut root, uuid, meta) = setup();
        apply_entry_changes(
            &mut root,
            uuid,
            &meta,
            &[EntryChange::SetField {
                name: "Other".into(),
                value: "o".into(),
                protected: false,
            }],
        )
        .unwrap();
        let result = apply_entry_changes(
            &mut root,
            uuid,
            &meta,
            &[EntryChange::RenameField {
                from: "PIN".into(),
                to: "Other".into(),
            }],
        );
        assert!(matches!(result, Err(KeePassXcError::InvalidEdit(_))));
        assert_eq!(entry(&root, uuid).get("Other"), Some("o"));
    }

    #[test]
    fn expiry_can_be_cleared() {
        let (mut root, uuid, meta) = setup();
        let set = [EntryChange::SetExpiry {
            expires: Some("2020-01-01T00:00:00".into()),
        }];
        apply_entry_changes(&mut root, uuid, &meta, &set).unwrap();
        assert!(entry_expiry(entry(&root, uuid)).is_some());
        let clear = [EntryChange::SetExpiry { expires: None }];
        apply_entry_changes(&mut root, uuid, &meta, &clear).unwrap();
        assert_eq!(entry_expiry(entry(&root, uuid)), None);
        assert_eq!(entry(&root, uuid).times.expires, Some(false));
    }

    #[test]
    fn history_lists_versions_with_what_changed_and_restores_one() {
        let (mut root, uuid, meta) = setup();
        let set = |name: &str, value: &str| EntryChange::SetField {
            name: name.into(),
            value: value.into(),
            protected: name == fields::PASSWORD,
        };
        apply_entry_changes(&mut root, uuid, &meta, &[set(fields::PASSWORD, "pw-2")]).unwrap();
        apply_entry_changes(
            &mut root,
            uuid,
            &meta,
            &[set(fields::URL, "https://a.example")],
        )
        .unwrap();

        let versions = entry_history(entry(&root, uuid));
        assert_eq!(versions.len(), 2);
        // Newest first: the version before the URL was added.
        assert_eq!(versions[0].index, 0);
        assert_eq!(versions[0].changed, vec![fields::URL.to_string()]);
        assert_eq!(versions[1].changed, vec![fields::PASSWORD.to_string()]);
        assert_eq!(versions[1].title, "Mail");
        assert!(versions[0].modified.is_some());

        // Restore the oldest version: the password goes back to pw-1.
        let before = entry(&root, uuid).times.last_modification;
        restore_entry_version(&mut root, uuid, &meta, 1).unwrap();
        let e = entry(&root, uuid);
        assert_eq!(e.get(fields::PASSWORD), Some("pw-1"));
        assert!(e.fields[fields::PASSWORD].is_protected());
        assert_eq!(e.get(fields::URL), None);
        assert_eq!(e.uuid, uuid);
        assert!(e.times.last_modification > before);
        // The content it replaced is kept as the newest version.
        assert_eq!(history_len(&root, uuid), 3);
        let newest = &e.history.as_ref().unwrap().get_entries()[0];
        assert_eq!(newest.get(fields::URL), Some("https://a.example"));

        assert!(matches!(
            restore_entry_version(&mut root, uuid, &meta, 9),
            Err(KeePassXcError::InvalidEdit(_))
        ));
    }

    #[test]
    fn attachments_are_added_read_replaced_and_removed() {
        let (mut root, uuid, meta) = setup();
        set_attachment(&mut root, uuid, &meta, "notes.txt", b"hello".to_vec()).unwrap();
        set_attachment(&mut root, uuid, &meta, "a.bin", vec![0, 1, 2]).unwrap();
        assert_eq!(
            entry_attachments(entry(&root, uuid)),
            vec![
                AttachmentInfo {
                    name: "a.bin".into(),
                    size: 3
                },
                AttachmentInfo {
                    name: "notes.txt".into(),
                    size: 5
                },
            ]
        );
        assert_eq!(
            read_attachment(entry(&root, uuid), "notes.txt"),
            Some(b"hello".to_vec())
        );

        set_attachment(&mut root, uuid, &meta, "notes.txt", b"bye".to_vec()).unwrap();
        assert_eq!(
            read_attachment(entry(&root, uuid), "notes.txt"),
            Some(b"bye".to_vec())
        );
        remove_attachment(&mut root, uuid, &meta, "a.bin").unwrap();
        assert_eq!(read_attachment(entry(&root, uuid), "a.bin"), None);
        assert!(matches!(
            remove_attachment(&mut root, uuid, &meta, "a.bin"),
            Err(KeePassXcError::InvalidEdit(_))
        ));
        // Each change is one history item.
        assert_eq!(history_len(&root, uuid), 4);
        assert!(entry_history(entry(&root, uuid))[0]
            .changed
            .contains(&"a.bin".to_string()));
    }
}
