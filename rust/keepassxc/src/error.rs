use keepass::db::merge::MergeError;
#[cfg(feature = "yubikey")]
use keepass::error::ChallengeResponseKeyError;
use thiserror::Error;
use uuid::Uuid;

/// Unified error type for the keepassxc crate.
/// Wraps upstream keepass-rs errors and adds ManyKee-specific variants.
#[derive(Debug, Error)]
pub enum KeePassXcError {
    #[error("Failed to open database: {0}")]
    Open(#[from] keepass::db::DatabaseOpenError),

    #[error("Failed to save database: {0}")]
    Save(#[from] keepass::db::DatabaseSaveError),

    #[error("Entry not found: {0}")]
    EntryNotFound(Uuid),

    #[error("Group not found: {0}")]
    GroupNotFound(Uuid),

    #[error("Recycle bin is not enabled")]
    RecycleBinDisabled,

    #[error("Invalid change: {0}")]
    InvalidEdit(String),

    #[error("I/O error: {0}")]
    Io(#[from] std::io::Error),

    #[error("Parse error: {0}")]
    Parse(String),

    #[error("Merge error: {0}")]
    Merge(#[from] MergeError),

    #[cfg(feature = "yubikey")]
    #[error("Challenge-response error: {0}")]
    ChallengeResponse(#[from] ChallengeResponseKeyError),
}
