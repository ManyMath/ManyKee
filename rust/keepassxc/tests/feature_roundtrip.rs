//! Round trips for the Recycle Bin, custom field, history, attachment and
//! expiry APIs: what ManyKee writes reopens the same, and, when
//! keepassxc-cli is available, KeePassXC reads it the same way.

mod common;

use std::ffi::OsString;
use std::path::PathBuf;

use common::keepassxc_export::{self, Element};
use common::official_tools::{
    discover_keepassxc, mode_from_env, run_keepassxc_with_stdin_lines, OfficialTool,
    REQUIRED_KEEPASSXC_VERSION,
};
use keepassxc::semantic_snapshot::snapshot_database;
use keepassxc::serialization::EntryFields;
use keepassxc::{
    apply_entry_changes, create_group, delete_entry, delete_group, empty_recycle_bin,
    entry_attachments, entry_expiry, entry_history, fields, format_time, kdbx_version,
    needs_kdbx4_upgrade, new_database, open_bytes, read_attachment, read_entry_fields,
    recycle_bin_info, remove_attachment, restore_entry, restore_entry_version, restore_group,
    save_bytes, set_attachment, upgrade_to_kdbx4, Database, DatabaseConfig, DatabaseKey, Entry,
    EntryChange, EntryExt, EntryFieldExt, Group, GroupExt,
};
use sha2::{Digest, Sha256};
use tempfile::TempDir;
use uuid::Uuid;

const PASSWORD: &str = "feature-roundtrip-password";

fn key() -> DatabaseKey {
    DatabaseKey::new().with_password(PASSWORD)
}

fn keepassxc_tool_or_skip() -> Option<OfficialTool> {
    match discover_keepassxc(mode_from_env()) {
        Ok(Some(tool)) => {
            debug_assert_eq!(tool.version, REQUIRED_KEEPASSXC_VERSION);
            Some(tool)
        }
        Ok(None) => {
            eprintln!(
                "SKIP: keepassxc-cli 2.7.12 not available; set MANYKEE_REQUIRE_OFFICIAL_TOOLS=1 to fail instead"
            );
            None
        }
        Err(err) => panic!("{err}"),
    }
}

/// A database with one entry in a "Mail" group. Returns it with the
/// entry's and the group's UUIDs.
fn make_db() -> (Database, Uuid, Uuid) {
    let mut db = new_database(DatabaseConfig::default());
    let root_uuid = db.root.uuid;
    let mail_uuid = create_group(&mut db.root, root_uuid, "Mail").unwrap();
    let mut entry = Entry::new();
    entry.set_field(fields::TITLE, "Mailbox", false);
    entry.set_field(fields::USERNAME, "sam", false);
    entry.set_field(fields::PASSWORD, "first-password", true);
    let entry_uuid = entry.uuid;
    db.root
        .find_group_by_uuid_mut(mail_uuid)
        .unwrap()
        .add_entry(entry);
    (db, entry_uuid, mail_uuid)
}

/// Saves `db` and opens the bytes again.
fn reopen(db: &Database) -> (Database, Vec<u8>) {
    let bytes = save_bytes(db, key()).expect("save failed");
    let reopened = open_bytes(&bytes, key()).expect("reopen failed");
    (reopened, bytes)
}

fn entry(db: &Database, uuid: Uuid) -> &Entry {
    db.root.find_entry_by_uuid(uuid).expect("entry exists")
}

/// keepassxc-cli run against one saved database.
struct Cli {
    tool: OfficialTool,
    _dir: TempDir,
    path: PathBuf,
}

impl Cli {
    fn new(bytes: &[u8]) -> Option<Self> {
        let tool = keepassxc_tool_or_skip()?;
        let dir = tempfile::tempdir().expect("tempdir failed");
        let path = dir.path().join("manykee.kdbx");
        std::fs::write(&path, bytes).expect("write failed");
        Some(Self {
            tool,
            _dir: dir,
            path,
        })
    }

    fn run(&self, args: &[&str]) -> String {
        let mut full: Vec<OsString> = Vec::new();
        full.push(OsString::from(args[0]));
        full.push(self.path.as_os_str().to_os_string());
        full.extend(args[1..].iter().map(OsString::from));
        let output = run_keepassxc_with_stdin_lines(&self.tool, &full, &[PASSWORD], &[PASSWORD])
            .unwrap_or_else(|err| panic!("{err}"));
        assert!(
            output.status.success(),
            "keepassxc-cli {args:?} failed:\n{}",
            output.stderr
        );
        output.stdout
    }

    /// The database as KeePassXC exports it.
    fn export(&self) -> Element {
        keepassxc_export::parse(&self.run(&["export", "-q", "-f", "xml"]))
    }
}

fn find_entry<'a>(group: &'a Element, title: &str) -> Option<&'a Element> {
    group
        .children_named("Entry")
        .find(|entry| entry.entry_string("Title") == Some(title))
        .or_else(|| {
            group
                .children_named("Group")
                .find_map(|child| find_entry(child, title))
        })
}

fn find_group<'a>(group: &'a Element, name: &str) -> Option<&'a Element> {
    if group.child_text("Name") == Some(name) {
        return Some(group);
    }
    group
        .children_named("Group")
        .find_map(|child| find_group(child, name))
}

fn root_group(document: &Element) -> &Element {
    document
        .child("Root")
        .and_then(|root| root.child("Group"))
        .expect("export has a root group")
}

fn uuid_base64(uuid: Uuid) -> String {
    const ALPHABET: &[u8] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    let bytes = uuid.as_bytes();
    let mut out = String::new();
    for chunk in bytes.chunks(3) {
        let b = [
            chunk[0],
            *chunk.get(1).unwrap_or(&0),
            *chunk.get(2).unwrap_or(&0),
        ];
        let n = (u32::from(b[0]) << 16) | (u32::from(b[1]) << 8) | u32::from(b[2]);
        for i in 0..4 {
            if i <= chunk.len() {
                out.push(ALPHABET[((n >> (18 - 6 * i)) & 63) as usize] as char);
            } else {
                out.push('=');
            }
        }
    }
    out
}

#[test]
fn restored_and_emptied_recycle_bin_round_trips() {
    let (mut db, entry_uuid, mail_uuid) = make_db();
    let mut doomed = Entry::new();
    doomed.set_field(fields::TITLE, "Old login", false);
    let doomed_uuid = doomed.uuid;
    db.root
        .find_group_by_uuid_mut(mail_uuid)
        .unwrap()
        .add_entry(doomed);
    let root_uuid = db.root.uuid;
    let archive_uuid = create_group(&mut db.root, mail_uuid, "Archive").unwrap();
    let junk_uuid = create_group(&mut db.root, root_uuid, "Junk").unwrap();

    delete_entry(&mut db, entry_uuid, true).unwrap();
    delete_entry(&mut db, doomed_uuid, true).unwrap();
    delete_group(&mut db, archive_uuid, true).unwrap();
    delete_group(&mut db, junk_uuid, true).unwrap();
    // The bin and what is in it survive a save.
    let (mut db, _) = reopen(&db);
    let bin_uuid = Uuid::parse_str(&recycle_bin_info(&db).uuid.unwrap()).unwrap();
    assert_eq!(
        db.root.find_group_by_uuid(bin_uuid).unwrap().entries.len(),
        2
    );

    assert_eq!(restore_entry(&mut db, entry_uuid).unwrap(), mail_uuid);
    assert_eq!(restore_group(&mut db, archive_uuid).unwrap(), mail_uuid);
    assert_eq!(empty_recycle_bin(&mut db).unwrap(), 2);

    let (saved, bytes) = reopen(&db);
    let mail = saved.root.find_group_by_uuid(mail_uuid).unwrap();
    assert!(mail.entries.iter().any(|e| e.uuid == entry_uuid));
    assert!(mail.groups.iter().any(|g| g.uuid == archive_uuid));
    let bin = saved.root.find_group_by_uuid(bin_uuid).unwrap();
    assert!(bin.entries.is_empty() && bin.groups.is_empty());
    for uuid in [doomed_uuid, junk_uuid] {
        assert!(saved.deleted_objects.contains_key(&uuid));
    }
    for uuid in [entry_uuid, archive_uuid] {
        assert!(!saved.deleted_objects.contains_key(&uuid));
    }

    let Some(cli) = Cli::new(&bytes) else {
        return;
    };
    let document = cli.export();
    let root = root_group(&document);
    let mail = find_group(root, "Mail").expect("KeePassXC sees Mail");
    assert!(find_entry(mail, "Mailbox").is_some());
    assert!(find_group(mail, "Archive").is_some());
    assert!(find_entry(root, "Old login").is_none());
    assert!(find_group(root, "Junk").is_none());
    let bin = find_group(root, "Recycle Bin").expect("KeePassXC sees the bin");
    assert_eq!(bin.children_named("Entry").count(), 0);
    assert_eq!(
        document
            .child("Meta")
            .and_then(|meta| meta.child_text("RecycleBinUUID")),
        Some(uuid_base64(bin_uuid).as_str())
    );
    let deleted: Vec<&str> = document
        .child("Root")
        .and_then(|root| root.child("DeletedObjects"))
        .map(|objects| {
            objects
                .children_named("DeletedObject")
                .filter_map(|object| object.child_text("UUID"))
                .collect()
        })
        .unwrap_or_default();
    assert!(deleted.contains(&uuid_base64(doomed_uuid).as_str()));
    assert!(deleted.contains(&uuid_base64(junk_uuid).as_str()));
}

#[test]
fn custom_fields_round_trip() {
    let (mut db, entry_uuid, _) = make_db();
    let meta = db.meta.clone();
    let set = |name: &str, value: &str, protected: bool| EntryChange::SetField {
        name: name.into(),
        value: value.into(),
        protected,
    };
    apply_entry_changes(
        &mut db.root,
        entry_uuid,
        &meta,
        &[
            set("PIN", "1234", true),
            set("Recovery code", "1111-2222", false),
            set("Old name", "kept value", false),
        ],
    )
    .unwrap();
    apply_entry_changes(
        &mut db.root,
        entry_uuid,
        &meta,
        &[
            EntryChange::RenameField {
                from: "Old name".into(),
                to: "New name".into(),
            },
            EntryChange::RemoveField {
                name: "Recovery code".into(),
            },
            EntryChange::SetProtected {
                name: "PIN".into(),
                protected: false,
            },
        ],
    )
    .unwrap();

    let (saved, bytes) = reopen(&db);
    let e = entry(&saved, entry_uuid);
    assert_eq!(e.get("PIN"), Some("1234"));
    assert!(!e.fields["PIN"].is_protected());
    assert_eq!(e.get("New name"), Some("kept value"));
    assert!(!e.fields.contains_key("Old name"));
    assert!(!e.fields.contains_key("Recovery code"));
    assert!(e.fields[fields::PASSWORD].is_protected());

    let Some(cli) = Cli::new(&bytes) else {
        return;
    };
    let document = cli.export();
    let exported = find_entry(root_group(&document), "Mailbox").expect("entry exported");
    assert_eq!(exported.entry_string("PIN"), Some("1234"));
    assert_eq!(exported.entry_string("New name"), Some("kept value"));
    assert_eq!(exported.entry_string("Old name"), None);
    assert_eq!(exported.entry_string("Recovery code"), None);
}

#[test]
fn restored_history_version_round_trips() {
    let (mut db, entry_uuid, _) = make_db();
    let meta = db.meta.clone();
    let password = |value: &str| EntryChange::SetField {
        name: fields::PASSWORD.into(),
        value: value.into(),
        protected: true,
    };
    apply_entry_changes(&mut db.root, entry_uuid, &meta, &[password("second")]).unwrap();
    apply_entry_changes(&mut db.root, entry_uuid, &meta, &[password("third")]).unwrap();
    // Newest first: [second, first].
    let versions = entry_history(entry(&db, entry_uuid));
    assert_eq!(versions.len(), 2);
    restore_entry_version(&mut db.root, entry_uuid, &meta, 1).unwrap();

    let (saved, bytes) = reopen(&db);
    let e = entry(&saved, entry_uuid);
    assert_eq!(e.get(fields::PASSWORD), Some("first-password"));
    let history: Vec<&str> = e
        .history
        .as_ref()
        .unwrap()
        .get_entries()
        .iter()
        .map(|version| version.get(fields::PASSWORD).unwrap())
        .collect();
    assert_eq!(history, vec!["third", "second", "first-password"]);
    let listed = entry_history(e);
    assert_eq!(listed.len(), 3);
    assert!(listed
        .windows(2)
        .all(|pair| pair[0].modified >= pair[1].modified));

    let Some(cli) = Cli::new(&bytes) else {
        return;
    };
    let document = cli.export();
    let exported = find_entry(root_group(&document), "Mailbox").expect("entry exported");
    assert_eq!(exported.entry_string("Password"), Some("first-password"));
    // KeePassXC stores history oldest first.
    let stored: Vec<&str> = exported
        .child("History")
        .expect("history exported")
        .children_named("Entry")
        .map(|version| version.entry_string("Password").unwrap())
        .collect();
    assert_eq!(stored, vec!["first-password", "second", "third"]);
}

#[test]
fn attachments_round_trip() {
    let (mut db, entry_uuid, _) = make_db();
    let meta = db.meta.clone();
    let photo: Vec<u8> = (0..=255u8).cycle().take(4096).collect();
    set_attachment(
        &mut db.root,
        entry_uuid,
        &meta,
        "notes.txt",
        b"hello".to_vec(),
    )
    .unwrap();
    set_attachment(&mut db.root, entry_uuid, &meta, "photo.bin", photo.clone()).unwrap();
    set_attachment(&mut db.root, entry_uuid, &meta, "gone.txt", b"bye".to_vec()).unwrap();
    remove_attachment(&mut db.root, entry_uuid, &meta, "gone.txt").unwrap();

    let (saved, bytes) = reopen(&db);
    let e = entry(&saved, entry_uuid);
    let names: Vec<String> = entry_attachments(e).into_iter().map(|a| a.name).collect();
    assert_eq!(names, vec!["notes.txt", "photo.bin"]);
    assert_eq!(read_attachment(e, "notes.txt").unwrap(), b"hello");
    assert_eq!(read_attachment(e, "photo.bin").unwrap(), photo);
    // The removed attachment is still in the history, as KeePassXC keeps it.
    let history = e.history.as_ref().unwrap().get_entries();
    assert!(history[0].attachments.contains_key("gone.txt"));

    let Some(cli) = Cli::new(&bytes) else {
        return;
    };
    let exported_text = cli.run(&["attachment-export", "Mail/Mailbox", "notes.txt", "--stdout"]);
    assert_eq!(exported_text, "hello");
    let document = cli.export();
    let exported = find_entry(root_group(&document), "Mailbox").expect("entry exported");
    let mut keys: Vec<&str> = exported
        .children_named("Binary")
        .filter_map(|binary| binary.child_text("Key"))
        .collect();
    keys.sort_unstable();
    assert_eq!(keys, vec!["notes.txt", "photo.bin"]);
}

#[test]
fn expiry_round_trips() {
    let (mut db, entry_uuid, mail_uuid) = make_db();
    let mut other = Entry::new();
    other.set_field(fields::TITLE, "Card", false);
    let other_uuid = other.uuid;
    db.root
        .find_group_by_uuid_mut(mail_uuid)
        .unwrap()
        .add_entry(other);
    let meta = db.meta.clone();
    let expiry = |value: Option<&str>| EntryChange::SetExpiry {
        expires: value.map(str::to_string),
    };
    apply_entry_changes(
        &mut db.root,
        entry_uuid,
        &meta,
        &[expiry(Some("2027-06-30T18:45:00Z"))],
    )
    .unwrap();
    apply_entry_changes(
        &mut db.root,
        other_uuid,
        &meta,
        &[expiry(Some("2020-01-01T00:00:00Z"))],
    )
    .unwrap();
    apply_entry_changes(&mut db.root, other_uuid, &meta, &[expiry(None)]).unwrap();

    let (saved, bytes) = reopen(&db);
    assert_eq!(
        entry_expiry(entry(&saved, entry_uuid)).map(format_time),
        Some("2027-06-30T18:45:00Z".to_string())
    );
    assert_eq!(entry_expiry(entry(&saved, other_uuid)), None);

    let Some(cli) = Cli::new(&bytes) else {
        return;
    };
    let document = cli.export();
    let root = root_group(&document);
    let mailbox = find_entry(root, "Mailbox").unwrap();
    assert_eq!(
        mailbox.child("Times").and_then(|t| t.child_text("Expires")),
        Some("True")
    );
    assert_eq!(
        mailbox.time("ExpiryTime").as_deref(),
        Some("2027-06-30T18:45:00Z")
    );
    let card = find_entry(root, "Card").unwrap();
    assert_eq!(
        card.child("Times").and_then(|t| t.child_text("Expires")),
        Some("False")
    );
}

#[test]
fn custom_fields_named_like_payload_keys_round_trip() {
    let (mut db, entry_uuid, _) = make_db();
    let meta = db.meta.clone();
    let names = ["expires", "attachments", "protected", "Tags", "custom_data"];
    let mut changes: Vec<EntryChange> = names
        .iter()
        .map(|name| EntryChange::SetField {
            name: (*name).into(),
            value: format!("{name} value"),
            protected: false,
        })
        .collect();
    changes.push(EntryChange::SetExpiry {
        expires: Some("2027-05-01T08:00:00Z".into()),
    });
    apply_entry_changes(&mut db.root, entry_uuid, &meta, &changes).unwrap();
    set_attachment(
        &mut db.root,
        entry_uuid,
        &meta,
        "scan.pdf",
        b"%PDF".to_vec(),
    )
    .unwrap();

    let (saved, bytes) = reopen(&db);
    let e = entry(&saved, entry_uuid);
    for name in names {
        assert_eq!(e.get(name), Some(format!("{name} value").as_str()));
    }
    assert_eq!(
        entry_expiry(e).map(format_time).as_deref(),
        Some("2027-05-01T08:00:00Z")
    );
    assert_eq!(
        read_attachment(e, "scan.pdf").as_deref(),
        Some(&b"%PDF"[..])
    );

    // The JSON the bindings read keeps the fields apart from the metadata.
    let payload =
        serde_json::to_value(EntryFields::from(read_entry_fields(e))).expect("serializes");
    assert_eq!(payload["fields"]["expires"], "expires value");
    assert_eq!(payload["fields"]["attachments"], "attachments value");
    assert_eq!(payload["expires"], "2027-05-01T08:00:00Z");
    assert_eq!(payload["attachments"][0]["name"], "scan.pdf");

    let Some(cli) = Cli::new(&bytes) else {
        return;
    };
    let document = cli.export();
    let exported = find_entry(root_group(&document), "Mailbox").expect("entry exported");
    for name in names {
        assert_eq!(
            exported.entry_string(name),
            Some(format!("{name} value").as_str())
        );
    }
}

/// Every entry under `group` with its KeePassXC path ("Group/Title").
fn entries_with_paths<'a>(group: &'a Group, prefix: &str, out: &mut Vec<(String, &'a Entry)>) {
    for entry in &group.entries {
        let title = entry.get_title().unwrap_or_default();
        out.push((format!("{prefix}{title}"), entry));
    }
    for child in &group.groups {
        entries_with_paths(child, &format!("{prefix}{}/", child.name), out);
    }
}

#[test]
fn kdbx3_vault_saves_as_kdbx4_only_after_upgrade() {
    let resources = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../keepass-rs/tests/resources");
    // A plain KDBX 3.1 vault, and one whose entry holds a 1 MB attachment,
    // which KDBX 3.1 keeps in the XML and KDBX 4 in the inner header.
    for (name, password) in [
        ("test_db_with_password.kdbx", "demopass"),
        ("test_db_kdb3_with_file_larger_1mb.kdbx", "samplepassword"),
    ] {
        let original = std::fs::read(resources.join(name)).expect("fixture");
        let mut db = open_bytes(&original, DatabaseKey::new().with_password(password))
            .expect("KDBX 3.1 opens");
        assert_eq!(kdbx_version(&db), "3.1", "{name}");
        assert!(needs_kdbx4_upgrade(&db));

        // Saving never changes the format on its own.
        let refused = save_bytes(&db, key()).expect_err("KDBX 3.1 save must be refused");
        assert!(refused.to_string().contains("Unsupported"), "{refused}");

        let before = snapshot_database(&db);
        upgrade_to_kdbx4(&mut db);
        assert!(!needs_kdbx4_upgrade(&db));
        assert_eq!(kdbx_version(&db), "4.0");

        let (reopened, saved) = reopen(&db);
        // Version header: minor 0, major 4.
        assert_eq!(&saved[8..12], &[0, 0, 4, 0], "{name}");
        assert_eq!(kdbx_version(&reopened), "4.0");
        assert_eq!(
            snapshot_database(&reopened),
            before,
            "{name} content changed"
        );

        // Saving again keeps it KDBX 4 and changes nothing.
        let (again, _) = reopen(&reopened);
        assert_eq!(snapshot_database(&again), before);

        let Some(cli) = Cli::new(&saved) else {
            continue;
        };
        let document = cli.export();
        let mut entries = Vec::new();
        entries_with_paths(&reopened.root, "", &mut entries);
        assert!(!entries.is_empty());
        for (path, entry) in &entries {
            let title = entry.get_title().unwrap_or_default();
            let exported = find_entry(root_group(&document), title)
                .unwrap_or_else(|| panic!("{name}: KeePassXC lost {path}"));
            // KeePassXC exports a missing field as an empty one.
            let text = |value: Option<&str>| value.unwrap_or_default().to_string();
            assert_eq!(
                text(exported.entry_string("UserName")),
                text(entry.get_username())
            );
            assert_eq!(
                text(exported.entry_string("Password")),
                text(entry.get_password())
            );
            for attachment in entry_attachments(entry) {
                let out = cli._dir.path().join("attachment.bin");
                cli.run(&[
                    "attachment-export",
                    path,
                    &attachment.name,
                    out.to_str().unwrap(),
                ]);
                let exported_bytes = std::fs::read(&out).expect("exported attachment");
                let ours = read_attachment(entry, &attachment.name).unwrap();
                assert_eq!(
                    Sha256::digest(&exported_bytes),
                    Sha256::digest(&ours),
                    "{name}: attachment {} differs in KeePassXC",
                    attachment.name
                );
            }
        }
    }
}
