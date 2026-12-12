use std::process::Command;

use super::*;

fn scratch(name: &str) -> PathBuf {
    let dir = std::env::temp_dir().join(format!("kstudio-update-{name}-{}", std::process::id()));
    let _ = std::fs::remove_dir_all(&dir);
    std::fs::create_dir_all(&dir).unwrap();
    dir
}

/// An ad-hoc signed bundle around a copy of /usr/bin/true. The tests with codesign, ditto or chflags run on macOS only:
/// the Linux install is the M23 Linux row of update/install.rs.
#[cfg(target_os = "macos")]
fn bundle(dir: &Path, id: &str) -> PathBuf {
    let app = dir.join("KStudio.app");
    std::fs::create_dir_all(app.join("Contents/MacOS")).unwrap();
    std::fs::copy("/usr/bin/true", app.join("Contents/MacOS/kstudio")).unwrap();
    let plist = format!(
        r#"<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>CFBundleIdentifier</key><string>{id}</string><key>CFBundleExecutable</key><string>kstudio</string></dict></plist>"#
    );
    std::fs::write(app.join("Contents/Info.plist"), plist).unwrap();
    assert!(Command::new("codesign").args(["--force", "-s", "-"]).arg(&app).status().unwrap().success());
    app
}

#[cfg(target_os = "macos")]
fn zip(source: &Path, zip: &Path) {
    assert!(Command::new("ditto").args(["-c", "-k", "--keepParent"]).arg(source).arg(zip).status().unwrap().success());
}

#[cfg(target_os = "macos")]
#[test]
fn a_zip_with_another_hash_is_refused_before_it_is_extracted() {
    let dir = scratch("hash");
    let app = bundle(&dir.join("new"), "com.kense.kstudio");
    zip(&app, &dir.join("update.zip"));
    let error = verify_download(&dir.join("update.zip"), &"0".repeat(64), &dir, &app).unwrap_err();
    assert!(error.to_string().contains("is not the feed's"), "{error:#}");
    assert!(!dir.join("extracted").exists());
}

#[cfg(target_os = "macos")]
#[test]
fn a_zip_without_exactly_one_app_is_refused() {
    let dir = scratch("contents");
    std::fs::create_dir_all(dir.join("payload/a.app")).unwrap();
    std::fs::create_dir_all(dir.join("payload/b.app")).unwrap();
    zip(&dir.join("payload/a.app"), &dir.join("one.zip"));
    let hash = sha256_file(&dir.join("one.zip")).unwrap();
    assert!(Command::new("ditto").args(["-c", "-k"]).arg(dir.join("payload")).arg(dir.join("two.zip")).status().unwrap().success());
    let error = verify_download(&dir.join("two.zip"), &sha256_file(&dir.join("two.zip")).unwrap(), &dir, &dir).unwrap_err();
    assert!(error.to_string().contains("exactly one app bundle"), "{error:#}");
    // One app passes the layout check and reaches the signature check, which an unsigned folder fails.
    let error = verify_download(&dir.join("one.zip"), &hash, &dir, &dir.join("payload/a.app")).unwrap_err();
    assert!(error.to_string().contains("is not signed"), "{error:#}");
}

#[cfg(target_os = "macos")]
#[test]
fn an_ad_hoc_signed_app_verifies_no_update() {
    let dir = scratch("adhoc");
    let installed = bundle(&dir.join("installed"), "com.kense.kstudio");
    let candidate = bundle(&dir.join("candidate"), "com.kense.kstudio");
    let error = verify_signature(&candidate, &installed).unwrap_err();
    assert!(error.to_string().contains("not signed with a Developer ID"), "{error:#}");
}

#[cfg(target_os = "macos")]
#[test]
fn the_relaunched_executable_is_the_updated_bundles() {
    let app = bundle(&scratch("executable"), "com.kense.kstudio");
    assert_eq!(bundle_executable(&app).unwrap(), app.join("Contents/MacOS/kstudio"));
}

#[test]
fn the_sha256_matches_shasum() {
    let dir = scratch("sha");
    std::fs::write(dir.join("file"), b"abc").unwrap();
    assert_eq!(sha256_file(&dir.join("file")).unwrap(), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad");
}

#[cfg(unix)]
#[test]
fn a_read_only_or_translocated_bundle_cannot_update() {
    let dir = scratch("writable");
    std::fs::create_dir_all(dir.join("KStudio.app")).unwrap();
    check_writable(&dir.join("KStudio.app")).unwrap();
    let error = check_writable(Path::new("/System/Applications/Calculator.app")).unwrap_err();
    assert!(error.to_string().starts_with("Cannot update while running on a read-only volume."));
    let translocated = dir.join("AppTranslocation/ABCD/d/KStudio.app");
    std::fs::create_dir_all(&translocated).unwrap();
    assert!(check_writable(&translocated).is_err());
}

fn app_with(dir: &Path, name: &str, marker: &str) -> PathBuf {
    let app = dir.join(name);
    std::fs::create_dir_all(app.join("Contents")).unwrap();
    std::fs::write(app.join("Contents/marker"), marker).unwrap();
    app
}

fn marker(app: &Path) -> String {
    std::fs::read_to_string(app.join("Contents/marker")).unwrap()
}

#[test]
fn replace_moves_the_update_in_and_the_old_app_aside() {
    let dir = scratch("replace");
    let installed = app_with(&dir, "KStudio.app", "N");
    let new = app_with(&dir.join("staging"), "KStudio.app", "N+1");
    replace(&new, &installed, &dir.join(".KStudio.app.old")).unwrap();
    assert_eq!(marker(&installed), "N+1");
    assert_eq!(marker(&dir.join(".KStudio.app.old")), "N");
    assert!(!new.exists());
}

#[cfg(target_os = "macos")]
#[test]
fn a_failed_move_in_puts_the_installed_app_back() {
    let dir = scratch("rollback");
    let installed = app_with(&dir, "KStudio.app", "N");
    let aside = dir.join(".KStudio.app.old");
    let error = replace(&dir.join("missing.app"), &installed, &aside).unwrap_err();
    assert!(format!("{error:#}").contains("the installed app was put back"), "{error:#}");
    assert_eq!(marker(&installed), "N");
    assert!(!aside.exists());
    // An immutable update cannot be renamed, the failure port/tools/update-check uses for the end-to-end rollback.
    let new = app_with(&dir.join("staging"), "KStudio.app", "N+1");
    assert!(Command::new("chflags").arg("uchg").arg(&new).status().unwrap().success());
    let result = replace(&new, &installed, &aside);
    assert!(Command::new("chflags").arg("nouchg").arg(&new).status().unwrap().success());
    assert!(result.is_err());
    assert_eq!(marker(&installed), "N");
}

/// The failure cases of port/tools/update-check on its signed packages, without a window:
/// `UPDATE_CHECK_PACKAGES=/tmp/update-check/packages cargo gc test -p app update::install -- --ignored`.
#[test]
#[ignore = "needs the packages of port/tools/update-check"]
fn the_packaged_builds_verify_as_the_update_check_expects() {
    let packages = PathBuf::from(std::env::var("UPDATE_CHECK_PACKAGES").expect("UPDATE_CHECK_PACKAGES"));
    let installed_n = packages.join("N/KStudio.app");
    let dir = scratch("packages");
    // package-app names the zip by version and platform: the one zip in the package's folder.
    let zip = |name: &str| std::fs::read_dir(packages.join(name)).unwrap().map(|entry| entry.unwrap().path()).find(|path| path.extension().is_some_and(|ext| ext == "zip")).unwrap();
    let refused = |zip: &Path, hash: &str, staging: &str| format!("{:#}", verify_download(zip, hash, &dir.join(staging), &installed_n).unwrap_err());

    let staged = verify_download(&zip("N1"), &sha256_file(&zip("N1")).unwrap(), &dir.join("n1"), &installed_n).unwrap();
    assert!(refused(&zip("N1"), &"0".repeat(64), "sha").contains("is not the feed's"));
    let adhoc = refused(&zip("adhoc"), &sha256_file(&zip("adhoc")).unwrap(), "adhoc");
    assert!(adhoc.contains("does not satisfy"), "{adhoc}");
    let foreign = refused(&zip("foreign"), &sha256_file(&zip("foreign")).unwrap(), "foreign");
    assert!(foreign.contains("does not satisfy"), "{foreign}");
    // A download cut midway: the first half of the zip.
    let bytes = std::fs::read(zip("N1")).unwrap();
    std::fs::write(dir.join("cut.zip"), &bytes[..bytes.len() / 2]).unwrap();
    assert!(refused(&dir.join("cut.zip"), &sha256_file(&zip("N1")).unwrap(), "cut").contains("is not the feed's"));

    // The helper on an installed N whose update cannot move in: N is put back, still valid.
    std::fs::create_dir_all(dir.join("Applications")).unwrap();
    let installed = dir.join("Applications/KStudio.app");
    assert!(Command::new("ditto").arg(&installed_n).arg(&installed).status().unwrap().success());
    let mut exited = Command::new("true").spawn().unwrap();
    exited.wait().unwrap();
    assert!(Command::new("chflags").arg("uchg").arg(&staged).status().unwrap().success());
    let args = [exited.id().to_string(), staged.display().to_string(), installed.display().to_string()];
    let swapped = apply_update(&args);
    assert!(Command::new("chflags").arg("nouchg").arg(&staged).status().unwrap().success());
    assert!(format!("{:#}", swapped.unwrap_err()).contains("the installed app was put back"));
    verify_signature(&installed, &installed_n).unwrap();
    let version = Command::new("plutil").args(["-extract", "CFBundleShortVersionString", "raw"]).arg(installed.join("Contents/Info.plist")).output().unwrap();
    assert_eq!(String::from_utf8_lossy(&version.stdout).trim(), "1.147.0");
    // And with the update movable, the helper installs it.
    apply_update(&args).unwrap();
    verify_signature(&installed, &installed_n).unwrap();
    let version = Command::new("plutil").args(["-extract", "CFBundleShortVersionString", "raw"]).arg(installed.join("Contents/Info.plist")).output().unwrap();
    assert_eq!(String::from_utf8_lossy(&version.stdout).trim(), "1.148.0");
    assert!(!dir.join("Applications/.KStudio.app.old").exists());
}

#[test]
fn replace_preserves_a_previous_recovery_copy_even_if_install_is_missing() {
    let dir = scratch("interrupted");
    let installed = dir.join("KStudio.app");
    let aside = app_with(&dir, ".KStudio.app.old", "N-1");
    let new = app_with(&dir.join("staging"), "KStudio.app", "N+1");
    assert!(replace(&new, &installed, &aside).is_err());
    assert_eq!(marker(&aside), "N-1");
    assert_eq!(marker(&new), "N+1");
}

#[test]
fn replace_leaves_all_three_versions_intact_when_the_backup_name_is_taken() {
    let dir = scratch("collision");
    let installed = app_with(&dir, "KStudio.app", "N");
    let aside = app_with(&dir, ".KStudio.app.old", "N-1");
    let new = app_with(&dir.join("staging"), "KStudio.app", "N+1");
    assert!(replace(&new, &installed, &aside).is_err());
    assert_eq!(marker(&aside), "N-1");
    assert_eq!(marker(&installed), "N");
    assert_eq!(marker(&new), "N+1");
}

#[cfg(target_os = "macos")]
#[test]
fn a_cross_volume_copy_is_verified_before_moving_the_installed_app() {
    let dir = scratch("copy");
    let installed = bundle(&dir.join("installed"), "com.kense.kstudio");
    let other = std::env::var_os("KSTUDIO_TEST_SECOND_VOLUME").map(PathBuf::from);
    let staging = other.as_deref().unwrap_or(&dir).join("staged");
    std::fs::create_dir(&staging).unwrap();
    let new = bundle(&staging, "com.kense.kstudio");
    let aside = installed.with_file_name(".KStudio.app.old");
    let incoming = aside.with_extension("incoming.app");
    let original = std::fs::read(installed.join("Contents/Info.plist")).unwrap();
    let error = if other.is_some() {
        use std::os::unix::fs::MetadataExt;
        assert_ne!(new.metadata().unwrap().dev(), installed.metadata().unwrap().dev());
        replace(&new, &installed, &aside)
    } else {
        replace_from_copy(&new, &installed, &aside)
    }.unwrap_err();
    assert!(format!("{error:#}").contains("not signed with a Developer ID"), "{error:#}");
    assert_eq!(std::fs::read(installed.join("Contents/Info.plist")).unwrap(), original);
    assert!(new.exists() && !aside.exists() && !incoming.exists());
    std::fs::create_dir(&incoming).unwrap();
    std::fs::write(incoming.join("owner"), "another update").unwrap();
    assert!(replace_from_copy(&new, &installed, &aside).is_err());
    assert_eq!(std::fs::read_to_string(incoming.join("owner")).unwrap(), "another update");
    assert!(!aside.exists());
}

#[test]
fn a_failed_restart_restores_and_starts_the_original_before_cleanup() {
    let dir = scratch("restart");
    let installed = app_with(&dir, "KStudio.app", "N+1");
    let aside = app_with(&dir, ".KStudio.app.old", "N");
    let attempts = std::cell::RefCell::new(Vec::new());
    let result = restart_after_swap(&installed, &aside, |path| {
        let version = marker(path);
        attempts.borrow_mut().push(version.clone());
        if version == "N+1" {
            assert_eq!(marker(&aside), "N");
            bail!("spawn failed")
        }
        assert_eq!(marker(&aside.with_extension("failed.app")), "N+1");
        Ok(())
    });
    assert!(format!("{:#}", result.unwrap_err()).contains("spawn failed"));
    assert_eq!(attempts.into_inner(), ["N+1", "N"]);
    assert_eq!(marker(&installed), "N");
    assert!(!aside.exists() && !aside.with_extension("failed.app").exists());
}

#[test]
fn restart_cleans_the_previous_version_only_after_spawn() {
    let dir = scratch("restart-ok");
    let installed = app_with(&dir, "KStudio.app", "N+1");
    let aside = app_with(&dir, ".KStudio.app.old", "N");
    restart_after_swap(&installed, &aside, |path| {
        assert_eq!(marker(path), "N+1");
        assert_eq!(marker(&aside), "N");
        Ok(())
    }).unwrap();
    assert!(!aside.exists());
    assert_eq!(marker(&installed), "N+1");
}
