//! Build history that survives a restart.
//!
//! kbox has no `build history` query, so the app records builds it starts.
//! Previously those records lived only in `RuntimeUi::builds` (session-local)
//! and the page fell back to demo data. This store is the single source of
//! truth; the labelled demo set is now opt-in and never written here.

use std::path::{Path, PathBuf};

use anyhow::{Context, Result};

use crate::config;
use crate::ops::kbox::BuildRecord;

pub const FILE_NAME: &str = "build-history.json";
pub const MAX_RECORDS: usize = 200;

#[derive(Clone, Debug, Default)]
pub struct BuildHistory {
    path: PathBuf,
    records: Vec<BuildRecord>,
}

impl BuildHistory {
    /// The user's config folder (`$KSTUDIO_HOME` or the platform default).
    pub fn load() -> Self {
        Self::load_from(config::dir_from_env().join(FILE_NAME))
    }

    pub fn load_from(path: PathBuf) -> Self {
        let records = match std::fs::read(&path) {
            Ok(bytes) => serde_json::from_slice::<Vec<BuildRecord>>(&bytes).unwrap_or_default(),
            Err(_) => Vec::new(),
        };
        Self { path, records }
    }

    pub fn path(&self) -> &Path {
        &self.path
    }

    pub fn records(&self) -> &[BuildRecord] {
        &self.records
    }

    /// Screenshot-only state preset: replace the in-memory list without
    /// touching the user's build-history file. Used by `--view runtime-state`.
    pub(crate) fn replace_records(&mut self, records: Vec<BuildRecord>) {
        self.records = records;
    }

    pub fn is_empty(&self) -> bool {
        self.records.is_empty()
    }

    /// Append one record, keep the newest `MAX_RECORDS`, persist atomically
    /// with the same 0600 rules as the rest of the app's state files.
    pub fn append(&mut self, record: BuildRecord) -> Result<()> {
        self.records.push(record);
        if self.records.len() > MAX_RECORDS {
            let drop = self.records.len() - MAX_RECORDS;
            self.records.drain(..drop);
        }
        self.save()
    }

    /// Reserved for a future "clear build history" action in the GUI.
    #[allow(dead_code)]
    pub fn clear(&mut self) -> Result<()> {
        self.records.clear();
        self.save()
    }

    pub fn save(&self) -> Result<()> {
        let bytes = serde_json::to_vec_pretty(&self.records).context("encoding build history")?;
        config::write_atomic(&self.path, &bytes)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn record(id: &str) -> BuildRecord {
        BuildRecord {
            id: id.to_string(),
            name: id.to_string(),
            status: "completed".into(),
            ..Default::default()
        }
    }

    fn temp_path(name: &str) -> PathBuf {
        std::env::temp_dir().join(format!(
            "kstudio-{}-{}-{}",
            name,
            std::process::id(),
            chrono::Utc::now().timestamp_nanos_opt().unwrap_or(0)
        ))
    }

    #[test]
    fn appends_and_reloads_across_instances() {
        let path = temp_path("history");
        let mut history = BuildHistory::load_from(path.clone());
        assert!(history.is_empty());
        history.append(record("build-1")).unwrap();
        history.append(record("build-2")).unwrap();

        let reloaded = BuildHistory::load_from(path.clone());
        assert_eq!(reloaded.records().len(), 2);
        assert_eq!(reloaded.records()[0].id, "build-1");
        assert_eq!(reloaded.records()[1].status, "completed");
        let _ = std::fs::remove_file(&path);
    }

    #[test]
    fn keeps_only_the_newest_records() {
        let path = temp_path("prune");
        let mut history = BuildHistory::load_from(path.clone());
        for i in 0..MAX_RECORDS + 5 {
            history.append(record(&format!("b{i}"))).unwrap();
        }
        assert_eq!(history.records().len(), MAX_RECORDS);
        assert_eq!(history.records()[0].id, "b5");
        let _ = std::fs::remove_file(&path);
    }

    #[test]
    fn corrupt_or_missing_file_starts_empty() {
        let path = temp_path("corrupt");
        std::fs::write(&path, b"not json").unwrap();
        assert!(BuildHistory::load_from(path.clone()).is_empty());
        let _ = std::fs::remove_file(&path);
    }

    #[test]
    fn clear_persists() {
        let path = temp_path("clear");
        let mut history = BuildHistory::load_from(path.clone());
        history.append(record("b1")).unwrap();
        history.clear().unwrap();
        assert!(BuildHistory::load_from(path.clone()).is_empty());
        let _ = std::fs::remove_file(&path);
    }
}
