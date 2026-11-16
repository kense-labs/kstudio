//! Only low-risk runtime view preferences; resource actions remain session-local.

use std::{collections::BTreeMap, path::PathBuf};

use anyhow::{Context, Result, bail};
use serde::{Deserialize, Serialize};

pub const FILE_NAME: &str = "runtime-ui.json";

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Sort {
    pub column: String,
    pub descending: bool,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct Preferences {
    pub version: u32,
    pub last_view: String,
    pub container_view: String,
    pub box_filter: String,
    pub table_sort: BTreeMap<String, Sort>,
    pub detail_width: f32,
}

impl Default for Preferences {
    fn default() -> Self {
        Self {
            version: 1,
            last_view: "overview".into(),
            container_view: "boxes".into(),
            box_filter: "all".into(),
            table_sort: BTreeMap::new(),
            detail_width: 300.,
        }
    }
}

#[derive(Debug)]
pub struct PreferenceStore {
    path: PathBuf,
    pub value: Preferences,
    pub load_error: Option<String>,
}

impl PreferenceStore {
    pub fn load(path: PathBuf) -> Self {
        let result = (|| -> Result<Preferences> {
            let bytes = match std::fs::read(&path) {
                Ok(bytes) => bytes,
                Err(error)
                    if error.kind() == std::io::ErrorKind::NotFound
                        && matches!(std::fs::symlink_metadata(&path), Err(error) if error.kind() == std::io::ErrorKind::NotFound) =>
                {
                    return Ok(Preferences::default());
                }
                Err(error) => return Err(error.into()),
            };
            let mut value: Preferences = serde_json::from_slice(&bytes)?;
            if value.version > 1 {
                bail!("偏好版本 {} 尚不受支持", value.version);
            }
            value.version = 1;
            value.detail_width = value.detail_width.clamp(220., 560.);
            Ok(value)
        })();
        let (value, load_error) = match result {
            Ok(value) => (value, None),
            Err(error) => (
                Preferences::default(),
                Some(format!(
                    "无法读取运行时偏好 {}：{error}。已保留原文件，自动保存已暂停",
                    path.display()
                )),
            ),
        };
        Self {
            path,
            value,
            load_error,
        }
    }

    pub fn reload(&mut self) -> Result<Preferences> {
        let next = Self::load(self.path.clone());
        if let Some(error) = next.load_error {
            self.load_error = Some(error.clone());
            bail!(error);
        }
        let value = next.value.clone();
        *self = next;
        Ok(value)
    }

    pub fn save(&mut self, value: Preferences) -> Result<()> {
        if let Some(error) = &self.load_error {
            bail!("{error}");
        }
        if self.value == value {
            return Ok(());
        }
        let bytes = serde_json::to_vec_pretty(&value).context("编码运行时偏好")?;
        crate::config::write_atomic(&self.path, &bytes).context("保存运行时偏好失败")?;
        self.value = value;
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn path(label: &str) -> PathBuf {
        std::env::temp_dir().join(format!(
            "runtime-ui-{label}-{}-{}",
            std::process::id(),
            chrono::Utc::now().timestamp_nanos_opt().unwrap()
        ))
    }

    #[test]
    fn repaired_file_can_be_reloaded_and_saved_without_restarting() {
        let file = path("repair");
        std::fs::write(&file, "broken json").unwrap();
        let mut store = PreferenceStore::load(file.clone());
        assert!(store.load_error.is_some());
        assert!(store.reload().is_err());
        assert_eq!(std::fs::read_to_string(&file).unwrap(), "broken json");
        let restored = Preferences { last_view: "images".into(), detail_width: 410., ..Default::default() };
        let bytes = serde_json::to_vec(&restored).unwrap();
        std::fs::write(&file, &bytes).unwrap();
        assert_eq!(store.reload().unwrap(), restored);
        assert!(store.load_error.is_none());
        assert_eq!(std::fs::read(&file).unwrap(), bytes, "reloading must not rewrite the repaired file");
        let changed = Preferences { detail_width: 420., ..restored };
        store.save(changed.clone()).unwrap();
        assert_eq!(PreferenceStore::load(file.clone()).value, changed);
        std::fs::remove_file(file).unwrap();
    }

    #[test]
    fn failed_reload_keeps_last_value_and_protects_future_versions() {
        let file = path("reload-future");
        let original = Preferences { last_view: "volume".into(), detail_width: 380., ..Default::default() };
        std::fs::write(&file, serde_json::to_vec(&original).unwrap()).unwrap();
        let mut store = PreferenceStore::load(file.clone());
        let bytes = br#"{"version":999,"last_view":"images","future_setting":true}"#;
        std::fs::write(&file, bytes).unwrap();
        assert!(store.reload().is_err());
        assert_eq!(store.value, original);
        assert!(store.save(Preferences::default()).is_err());
        assert_eq!(std::fs::read(&file).unwrap(), bytes);
        std::fs::remove_file(file).unwrap();
    }

    #[cfg(unix)]
    #[test]
    fn missing_symlink_target_is_a_read_failure_not_a_new_preference_file() {
        let dir = path("symlink");
        std::fs::create_dir(&dir).unwrap();
        let file = dir.join(FILE_NAME);
        let target = dir.join("missing-target");
        std::os::unix::fs::symlink(&target, &file).unwrap();
        let mut store = PreferenceStore::load(file.clone());
        assert!(store.load_error.is_some());
        assert!(
            store
                .save(Preferences {
                    detail_width: 400.,
                    ..Default::default()
                })
                .is_err()
        );
        assert!(
            std::fs::symlink_metadata(file)
                .unwrap()
                .file_type()
                .is_symlink()
        );
        assert!(!target.exists());
        std::fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn restores_preferences_without_session_data_and_isolates_profiles() {
        let a = path("a");
        let b = path("b");
        let mut store = PreferenceStore::load(a.clone());
        let value = Preferences {
            last_view: "compose".into(),
            box_filter: "stopped".into(),
            detail_width: 410.,
            table_sort: BTreeMap::from([(
                "images".into(),
                Sort {
                    column: "size".into(),
                    descending: true,
                },
            )]),
            ..Default::default()
        };
        store.save(value.clone()).unwrap();
        assert_eq!(PreferenceStore::load(a.clone()).value, value);
        assert_eq!(PreferenceStore::load(b).value, Preferences::default());
        let json: serde_json::Value = serde_json::from_slice(&std::fs::read(&a).unwrap()).unwrap();
        assert_eq!(json.as_object().unwrap().len(), 6);
        std::fs::remove_file(a).unwrap();
    }

    #[test]
    fn reads_old_partial_and_unknown_fields_and_clamps_width() {
        let file = path("old");
        std::fs::write(
            &file,
            br#"{"version":0,"last_view":"volume","detail_width":900,"future":true}"#,
        )
        .unwrap();
        let store = PreferenceStore::load(file.clone());
        assert!(store.load_error.is_none());
        assert_eq!(store.value.version, 1);
        assert_eq!(store.value.detail_width, 560.);
        assert_eq!(store.value.container_view, "boxes");
        std::fs::remove_file(file).unwrap();
    }

    #[test]
    fn preserves_corrupt_unreadable_and_future_files() {
        for contents in ["{broken", "{\"version\":42}"] {
            let file = path("bad");
            std::fs::write(&file, contents).unwrap();
            let mut store = PreferenceStore::load(file.clone());
            assert!(store.load_error.is_some());
            assert!(store.save(Preferences::default()).is_err());
            assert_eq!(std::fs::read_to_string(&file).unwrap(), contents);
            std::fs::remove_file(file).unwrap();
        }
        let dir = path("directory");
        std::fs::create_dir(&dir).unwrap();
        assert!(PreferenceStore::load(dir.clone()).load_error.is_some());
        std::fs::remove_dir(dir).unwrap();
    }

    #[test]
    fn failed_write_keeps_last_saved_value_and_can_retry() {
        let parent = path("blocked");
        std::fs::write(&parent, "sentinel").unwrap();
        let mut store = PreferenceStore::load(parent.join(FILE_NAME));
        // Not-a-directory is a read failure and must also prevent overwriting.
        assert!(
            store
                .save(Preferences {
                    detail_width: 400.,
                    ..Default::default()
                })
                .is_err()
        );
        std::fs::remove_file(&parent).unwrap();
        let mut store = PreferenceStore::load(parent.join(FILE_NAME));
        std::fs::write(&parent, "sentinel").unwrap();
        let value = Preferences {
            detail_width: 400.,
            ..Default::default()
        };
        assert!(store.save(value.clone()).is_err());
        assert_eq!(store.value.detail_width, 300.);
        std::fs::remove_file(&parent).unwrap();
        store.save(value).unwrap();
        std::fs::remove_dir_all(parent).unwrap();
    }
}
