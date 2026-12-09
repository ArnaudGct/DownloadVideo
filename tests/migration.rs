use super::*;
#[test]
fn migration_copie_et_historique_desactive() {
    let dir = tempfile::tempdir().unwrap();
    let folder = dir.path().join("origine/LocalStorage");
    fs::create_dir_all(&folder).unwrap();
    let db = folder.join("localstorage.sqlite3");
    let run = |sql: &str| {
        assert!(Command::new("/usr/bin/sqlite3")
            .arg(&db)
            .arg(sql)
            .status()
            .unwrap()
            .success())
    };
    run("create table ItemTable(key text unique,value blob)");
    let utf16 = |text: &str| -> String {
        text.encode_utf16()
            .flat_map(u16::to_le_bytes)
            .map(|v| format!("{v:02x}"))
            .collect()
    };
    let old = r#"[{"type":"download","id":"v","url":"https://example.test/a","state":"processing"},{"type":"convert","id":"c"},{"type":"remux","id":"r"}]"#;
    run(&format!(
        "insert into ItemTable values ('remuxfast_history',X'{}'), ('outputDir',X'{}')",
        utf16(old),
        utf16("/Volumes/Mon montage")
    ));
    let v = legacy(dir.path()).unwrap();
    assert_eq!(v["tasks"].as_array().unwrap().len(), 1);
    assert_eq!(v["directory"], "/Volumes/Mon montage");
    run(&format!(
        "insert into ItemTable values('remuxfast_keep_history',X'{}')",
        utf16("false")
    ));
    let v = legacy(dir.path()).unwrap();
    assert_eq!(v["keep"], false);
    assert!(v["tasks"].as_array().unwrap().is_empty());
}
#[test]
#[ignore = "requiert une copie locale des seules préférences de téléchargement"]
fn migration_copie_reelle() {
    let root = std::env::var("DOWNLOADVIDEO_LEGACY_COPY").unwrap();
    let v = legacy(Path::new(&root)).unwrap();
    assert!(v["directory"].is_string());
    assert!(v["tasks"].is_array());
    println!(
        "{} téléchargements récupérés sur copie, conservation {}",
        v["tasks"].as_array().unwrap().len(),
        v["keep"]
    );
}

#[tokio::test]
async fn maintenance_transmet_uniquement_les_formules_demandees() {
    use std::os::unix::fs::PermissionsExt;
    let tmp = tempfile::tempdir().unwrap();
    let brew = tmp.path().join("brew");
    fs::write(&brew, "#!/bin/sh\ntest \"$#\" = 4 && test \"$1 $2 $3 $4\" = \"upgrade --formula yt-dlp ffmpeg\"\n").unwrap();
    fs::set_permissions(&brew, fs::Permissions::from_mode(0o700)).unwrap();
    let exe = brew.to_str().unwrap();
    assert!(upgrade_with(exe, &["yt-dlp".into(), "ffmpeg".into()])
        .await
        .is_ok());
    assert!(upgrade_with(exe, &[]).await.is_err());
    assert!(upgrade_with(exe, &["--force".into()]).await.is_err());
    assert!(upgrade_with(exe, &["deno".into()]).await.is_err());
}

#[test]
fn erreurs_homebrew_identifiees_sans_journal_prive() {
    let license =
        b"Error: You have not agreed to the Xcode license. Run sudo xcodebuild -license accept";
    assert!(xcode_license(license));
    assert!(brew_error(license).contains("licence de Xcode"));
    assert!(!xcode_license(
        b"Failed to download /private/path/license.txt"
    ));
    assert!(brew_error(b"Failed to download /private/path").contains("connexion"));
    assert!(brew_error(b"another active Homebrew process has already locked").contains("occupé"));
    assert!(brew_error(b"No space left on device").contains("disque"));
    assert!(!brew_error(b"unknown /private/path").contains("/private/path"));
}
