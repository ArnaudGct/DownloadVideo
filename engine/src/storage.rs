use crate::engine;
use serde_json::{json, Value};
use std::{
    fs,
    path::{Path, PathBuf},
    process::Command,
};
pub async fn engines() -> Vec<Value> {
    let mut list = Vec::new();
    for (name, path, flag) in [
        ("yt-dlp", engine::YT, "--version"),
        ("FFmpeg", engine::FF, "-version"),
        ("ffprobe", engine::FP, "-version"),
        ("Deno", engine::DENO, "--version"),
    ] {
        let version = tokio::process::Command::new(path)
            .arg(flag)
            .output()
            .await
            .ok()
            .filter(|o| o.status.success())
            .and_then(|o| {
                String::from_utf8_lossy(&o.stdout)
                    .lines()
                    .next()
                    .map(str::to_string)
            });
        list.push(
            json!({"name":name,"path":path,"version":version,"target":fs::canonicalize(path).ok()}),
        );
    }
    list
}
pub async fn upgrade_packages(packages: &[String]) -> Result<bool, engine::Failure> {
    upgrade_with(BREW, packages).await
}

async fn upgrade_with(brew: &str, packages: &[String]) -> Result<bool, engine::Failure> {
    const ALLOWED: [&str; 3] = ["yt-dlp", "ffmpeg", "deno"];
    if packages.is_empty()
        || packages.len() > ALLOWED.len()
        || !packages.iter().all(|p| ALLOWED.contains(&p.as_str()))
    {
        return Err(engine::fail(
            "Mise à jour",
            "Sélection de moteurs invalide.",
        ));
    }
    let mut command = tokio::process::Command::new(brew);
    command.env("PATH", BREW_PATH);
    let mut output = run_upgrade(command, packages).await?;
    if !output.status.success() && brew == BREW && xcode_license(&output.stderr) {
        if let Some(command) = command_line_brew() {
            output = run_upgrade(command, packages).await?;
        }
    }
    if !output.status.success() {
        return Err(engine::fail("Mise à jour", brew_error(&output.stderr)));
    }
    Ok(true)
}

const BREW: &str = "/opt/homebrew/bin/brew";
const BREW_PATH: &str = "/opt/homebrew/bin:/opt/homebrew/sbin:/usr/bin:/bin:/usr/sbin:/sbin";

async fn run_upgrade(
    mut command: tokio::process::Command,
    packages: &[String],
) -> Result<std::process::Output, engine::Failure> {
    command
        .args(["upgrade", "--formula"])
        .args(packages)
        .env("HOMEBREW_NO_INSTALL_CLEANUP", "1")
        .env("HOMEBREW_NO_INSTALLED_DEPENDENTS_CHECK", "1")
        .stdin(std::process::Stdio::null())
        .output()
        .await
        .map_err(|_| engine::fail("Mise à jour", "Homebrew est introuvable ou inaccessible."))
}

fn xcode_license(stderr: &[u8]) -> bool {
    let detail = String::from_utf8_lossy(stderr).to_lowercase();
    detail.contains("not agreed to the xcode license") || detail.contains("xcodebuild -license")
}

// bin/brew filters out DEVELOPER_DIR. Only on the Xcode license error, start
// Homebrew's own shell entry point with the standalone CLT in a clean child.
// Never change xcode-select, accept a license, or override a brew.env policy.
fn command_line_brew() -> Option<tokio::process::Command> {
    const SCRIPT: &str = "/opt/homebrew/Library/Homebrew/brew.sh";
    const CLT: &str = "/Library/Developer/CommandLineTools";
    let home = PathBuf::from(std::env::var_os("HOME")?);
    let config = std::env::var_os("XDG_CONFIG_HOME")
        .or_else(|| std::env::var_os("HOMEBREW_XDG_CONFIG_HOME"))
        .map(|dir| PathBuf::from(dir).join("homebrew"))
        .unwrap_or_else(|| home.join(".homebrew"));
    if !Path::new(SCRIPT).is_file()
        || !Path::new(CLT).join("usr/bin/clang").is_file()
        || [
            PathBuf::from("/etc/homebrew/brew.env"),
            PathBuf::from("/opt/homebrew/etc/homebrew/brew.env"),
            config.join("brew.env"),
        ]
        .iter()
        .any(|file| file.try_exists().unwrap_or(true))
    {
        return None;
    }
    let mut command = tokio::process::Command::new("/bin/bash");
    command.args(["-p", SCRIPT]).env_clear();
    for key in [
        "USER",
        "LOGNAME",
        "SHELL",
        "http_proxy",
        "https_proxy",
        "no_proxy",
        "HTTPS_PROXY",
        "ALL_PROXY",
        "all_proxy",
    ] {
        if let Some(value) = std::env::var_os(key) {
            command.env(key, value);
        }
    }
    command
        .env("HOME", home)
        .env("PATH", "/usr/bin:/bin:/usr/sbin:/sbin")
        .env("DEVELOPER_DIR", CLT)
        .env("HOMEBREW_PATH", BREW_PATH)
        .env("HOMEBREW_PREFIX", "/opt/homebrew")
        .env("HOMEBREW_REPOSITORY", "/opt/homebrew")
        .env("HOMEBREW_LIBRARY", "/opt/homebrew/Library")
        .env("HOMEBREW_BREW_FILE", BREW)
        .env("HOMEBREW_USER_CONFIG_HOME", config)
        // Avoid recursive bin/brew calls while keeping signed package data current.
        .env("HOMEBREW_NO_AUTO_UPDATE", "1")
        .env("HOMEBREW_FORCE_API_AUTO_UPDATE", "1")
        .env("HOMEBREW_API_AUTO_UPDATE_SECS", "1");
    Some(command)
}

fn brew_error(stderr: &[u8]) -> &'static str {
    let detail = String::from_utf8_lossy(stderr).to_lowercase();
    if xcode_license(stderr) {
        "La licence de Xcode bloque Homebrew. Ouvre Xcode pour consulter la licence, puis réessaie."
    } else if detail.contains("command line tools") {
        "Vérifie les outils en ligne de commande Apple dans Réglages Système → Mise à jour de logiciels."
    } else if detail.contains("already locked") || detail.contains("another active homebrew") {
        "Homebrew est déjà occupé. Réessaie à la fin de l’autre opération."
    } else if detail.contains("permission") || detail.contains("not writable") {
        "Homebrew ne peut pas écrire dans son dossier."
    } else if detail.contains("pinned") {
        "Une formule Homebrew est épinglée."
    } else if detail.contains("no space left") {
        "L’espace disque disponible est insuffisant pour la mise à jour."
    } else if detail.contains("failed to download") || detail.contains("could not resolve") {
        "Homebrew n’a pas pu télécharger les fichiers. Vérifie la connexion puis réessaie."
    } else {
        "Homebrew n’a pas terminé la mise à jour. Vérifie les formules installées avec brew doctor."
    }
}

fn legacy_dbs(root: &Path, depth: u8, found: &mut Vec<PathBuf>) {
    if depth == 0 {
        return;
    }
    let Ok(items) = fs::read_dir(root) else {
        return;
    };
    for item in items.flatten() {
        let p = item.path();
        let Ok(kind) = item.file_type() else { continue };
        if kind.is_dir() {
            legacy_dbs(&p, depth - 1, found)
        } else if kind.is_file() && p.ends_with("LocalStorage/localstorage.sqlite3") {
            found.push(p)
        }
    }
}
fn from_webkit(s: &str) -> Option<String> {
    let bytes = (0..s.len())
        .step_by(2)
        .map(|i| u8::from_str_radix(s.get(i..i + 2)?, 16).ok())
        .collect::<Option<Vec<_>>>()?;
    if bytes.get(1) == Some(&0) {
        let words = bytes
            .chunks_exact(2)
            .map(|b| u16::from_le_bytes([b[0], b[1]]))
            .collect::<Vec<_>>();
        String::from_utf16(&words).ok()
    } else {
        String::from_utf8(bytes).ok()
    }
}
fn read_keys(p: &Path, query: &str) -> Result<serde_json::Map<String, Value>, String> {
    let out = Command::new("/usr/bin/sqlite3")
        .arg("-readonly")
        .arg(p)
        .arg(query)
        .output()
        .map_err(|e| e.to_string())?;
    if !out.status.success() {
        return Err("Ancien stockage illisible. Ferme RemuxFast puis réessaie.".into());
    }
    let mut settings = serde_json::Map::new();
    for line in String::from_utf8_lossy(&out.stdout).lines() {
        if let Some((key, value)) = line.split_once('|') {
            if let Some(s) = from_webkit(value) {
                settings.insert(key.into(), Value::String(s));
            }
        }
    }
    Ok(settings)
}
pub fn previous(root: &Path) -> Result<Value, String> {
    let mut files = vec![];
    legacy_dbs(root, 8, &mut files);
    for p in files {
        let map=read_keys(&p,"select key,hex(value) from ItemTable where key in ('dv.preferences','dv.draft','dv.history')")?;
        if map.is_empty() {
            continue;
        }
        let mut state = serde_json::Map::new();
        for (k, v) in map {
            let raw = v.as_str().ok_or("Ancien profil illisible.")?;
            let decoded: Value =
                serde_json::from_str(raw).map_err(|_| "Ancien profil illisible.")?;
            state.insert(k.trim_start_matches("dv.").into(), decoded);
        }
        return Ok(state.into());
    }
    Ok(json!({}))
}
pub fn legacy(root: &Path) -> Result<Value, String> {
    let mut files = vec![];
    legacy_dbs(root, 8, &mut files);
    for p in files {
        let settings=read_keys(&p,"select key,hex(value) from ItemTable where key in ('remuxfast_history','outputDir','remuxfast_keep_history')")?;
        if settings.is_empty() {
            continue;
        }
        let keep = settings
            .get("remuxfast_keep_history")
            .and_then(Value::as_str)
            != Some("false");
        let mut tasks = Vec::new();
        if keep {
            if let Some(raw) = settings.get("remuxfast_history").and_then(Value::as_str) {
                let rows: Vec<Value> =
                    serde_json::from_str(raw).map_err(|_| "Historique ancien illisible.")?;
                for row in rows {
                    if row["type"] != "download" || row["url"].as_str().is_none() {
                        continue;
                    }
                    let mut item = serde_json::Map::new();
                    for key in [
                        "id",
                        "url",
                        "title",
                        "state",
                        "outputPath",
                        "outputDir",
                        "mode",
                        "format",
                        "quality",
                        "videoContainer",
                    ] {
                        item.insert(key.into(), row[key].clone());
                    }
                    tasks.push(item)
                }
            }
        }
        return Ok(json!({"keep":keep,"directory":settings.get("outputDir"),"tasks":tasks}));
    }
    Err("Aucun téléchargement ou réglage RemuxFast trouvé sur ce Mac.".into())
}

#[cfg(test)]
#[path = "../../tests/migration.rs"]
mod tests;
