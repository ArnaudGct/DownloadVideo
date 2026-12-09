use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::{
    fs, io,
    os::unix::{fs::MetadataExt, process::CommandExt},
    path::{Path, PathBuf},
    process::Stdio,
    sync::{Arc, Mutex},
};

use tokio::{
    io::{AsyncBufReadExt, BufReader},
    process::Command,
};

pub const YT: &str = "/opt/homebrew/bin/yt-dlp";
pub const FF: &str = "/opt/homebrew/bin/ffmpeg";
pub const FP: &str = "/opt/homebrew/bin/ffprobe";
pub const DENO: &str = "/opt/homebrew/bin/deno";
#[derive(Default)]
pub(crate) struct Control {
    pub(crate) stopped: bool,
    pid: Option<i32>,
    published: bool,
}
pub(crate) type Job = Arc<Mutex<Control>>;

pub(crate) fn stop(job: &Job) {
    let mut c = job.lock().unwrap();
    if c.published {
        return;
    }
    c.stopped = true;
    if let Some(pid) = c.pid {
        unsafe {
            libc::kill(-pid, libc::SIGKILL);
        }
    }
}
#[derive(Serialize, Debug)]
pub struct Failure {
    stage: String,
    message: String,
    diagnostic: String,
    stopped: bool,
    #[serde(skip_serializing_if = "Option::is_none")]
    limit: Option<&'static str>,
    #[serde(rename = "retryAfter", skip_serializing_if = "Option::is_none")]
    retry_after: Option<String>,
    #[serde(skip)]
    needs_account: bool,
}
pub(crate) fn fail(stage: &str, message: &str) -> Failure {
    Failure {
        stage: stage.into(),
        message: message.into(),
        diagnostic: format!("{stage} · {message}"),
        stopped: false,
        needs_account: false,
        limit: None,
        retry_after: None,
    }
}
pub(crate) fn stopped(stage: &str) -> Failure {
    Failure {
        stopped: true,
        ..fail(stage, "Arrêt demandé.")
    }
}
fn non_public(message: &str) -> bool {
    [
        "private video",
        "video is private",
        "members-only",
        "members only",
        "join this channel",
        "requires payment",
        "premium-only",
    ]
    .iter()
    .any(|needle| message.contains(needle))
}
fn site_limit(stderr: &str) -> Option<&'static str> {
    let lower = stderr.to_lowercase();
    if [
        "not a bot",
        "confirm you’re human",
        "confirm you're human",
        "captcha",
        "verify you are human",
    ]
    .iter()
    .any(|key| lower.contains(key))
    {
        Some("verification")
    } else if [
        "http error 429",
        "too many requests",
        "rate limit",
        "rate-limit",
        "this content isn't available, try again later",
        "this content isn’t available, try again later",
    ]
    .iter()
    .any(|key| lower.contains(key))
    {
        Some("rate")
    } else {
        None
    }
}
fn account_required(stderr: &str) -> bool {
    let lower = stderr.to_lowercase();
    !non_public(&lower)
        && site_limit(stderr).is_none()
        && !lower.contains("human")
        && [
            "confirm your age",
            "age-restricted",
            "only available to registered users",
        ]
        .iter()
        .any(|needle| lower.contains(needle))
}
fn classify(s: &str) -> &'static str {
    let s = s.to_lowercase();
    if s.contains("not a bot")
        || s.contains("confirm you’re human")
        || s.contains("confirm you're human")
    {
        "YouTube demande une vérification humaine. Ouvre la vidéo dans ton navigateur et réessaie plus tard."
    } else if non_public(&s) {
        "Cette vidéo est privée ou réservée aux abonnés payants. Choisis une vidéo publique."
    } else if account_required(&s) {
        "YouTube demande un compte autorisé pour cette vidéo publique. Vérifie la session YouTube dans Réglages."
    } else if s.contains("videotoolbox") || s.contains("unknown encoder 'h264_videotoolbox'") {
        "Encodeur matériel H.264 indisponible."
    } else if s.contains("startswith first arg must be bytes")
        || s.contains("string pattern on a bytes-like object")
    {
        "yt-dlp ne peut pas lire la session de ce navigateur sur ce Mac. Dans Réglages → Session YouTube, choisis Firefox ou un fichier de cookies YouTube pour Chrome."
    } else if (s.contains("cookie")
        && ["permission", "decrypt", "copy", "database", "keychain"]
            .iter()
            .any(|k| s.contains(k)))
        || s.contains("safe storage")
    {
        "Session du navigateur inaccessible. Ouvre la session YouTube depuis Réglages, puis ferme sa fenêtre et réessaie."
    } else if s.contains("http error 404") || s.contains("410 gone") {
        "Source introuvable. Vérifie ou corrige le lien."
    } else if s.contains("http error 429")
        || s.contains("rate limit")
        || s.contains("too many requests")
    {
        "Limite temporaire du site. Réessaie plus tard."
    } else if [
        "http error 403",
        "http error 401",
        "sign in",
        "login",
        "private video",
        "members-only",
        "authentication",
        "drm",
    ]
    .iter()
    .any(|k| s.contains(k))
    {
        "Le site demande une autorisation ou protège ce média. Vérifie l’accès à la source."
    } else if s.contains("format is not")
        || s.contains("no video formats")
        || s.contains("requested format")
    {
        "Format indisponible. Modifie la sortie ou choisis une autre source."
    } else if [
        "resolve",
        "timed out",
        "network",
        "connection",
        "nodename",
        "name resolution",
        "unreachable",
        "offline",
        "certificate",
    ]
    .iter()
    .any(|k| s.contains(k))
    {
        "Connexion impossible. Vérifie le réseau puis réessaie."
    } else if s.contains("no space") {
        "Espace disque insuffisant. Change la destination puis réessaie."
    } else if s.contains("unsupported url") {
        "Ce site ou ce lien n’est pas pris en charge par yt-dlp."
    } else if s.contains("unavailable") || s.contains("not available") {
        "La source est indisponible. Vérifie le lien sur le site."
    } else {
        "Le moteur n’a pas pu traiter cette source. Vérifie le lien et le format."
    }
}
fn validate(url: &str) -> Result<(), Failure> {
    let u = url::Url::parse(url).map_err(|_| fail("Analyse", "Adresse invalide."))?;
    if !matches!(u.scheme(), "http" | "https")
        || u.host().is_none()
        || !u.username().is_empty()
        || u.password().is_some()
    {
        return Err(fail(
            "Analyse",
            "Utilise un lien HTTP ou HTTPS sans identifiants intégrés.",
        ));
    }
    Ok(())
}
fn ytdlp() -> Command {
    let mut c = Command::new(YT);
    c.args([
        "--ignore-config",
        "--no-plugin-dirs",
        "--no-playlist",
        "--playlist-items",
        "1",
        "--no-warnings",
        "--output-na-placeholder",
        "null",
        "--color",
        "never",
        "--socket-timeout",
        "20",
        "--retries",
        "1",
        "--extractor-retries",
        "1",
        "--ffmpeg-location",
        FF,
    ]);
    if Path::new(DENO).is_file() {
        c.args(["--js-runtimes", &format!("deno:{DENO}")]);
    }
    c
}
// Restrict an authenticated request to a canonical YouTube video and this app's dedicated profile.
fn youtube_video(url: &str) -> Option<String> {
    let u = url::Url::parse(url).ok()?;
    if u.scheme() != "https"
        || u.port().is_some()
        || !u.username().is_empty()
        || u.password().is_some()
    {
        return None;
    }
    let id = match u.host_str()? {
        "youtu.be" => u.path().strip_prefix('/')?.to_owned(),
        "youtube.com" | "www.youtube.com" | "m.youtube.com" | "music.youtube.com" => match u.path()
        {
            "/watch" => u.query_pairs().find(|(k, _)| k == "v")?.1.into_owned(),
            path => path
                .strip_prefix("/shorts/")
                .or_else(|| path.strip_prefix("/live/"))
                .or_else(|| path.strip_prefix("/embed/"))?
                .to_owned(),
        },
        _ => return None,
    };
    (id.len() == 11
        && id
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'-' | b'_')))
    .then(|| format!("https://www.youtube.com/watch?v={id}"))
}

#[derive(Default, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct YouTubeSession {
    browser: Option<String>,
    youtube_cookies_file: Option<PathBuf>,
}

impl YouTubeSession {
    fn retry_url(&self, url: &str, failure: &Failure) -> Option<String> {
        if failure.needs_account && self.browser.as_deref().is_some_and(|s| !s.is_empty()) {
            youtube_video(url)
        } else {
            None
        }
    }

    fn configure(
        &self,
        cmd: &mut Command,
        canonical: &str,
    ) -> Result<Option<tempfile::NamedTempFile>, Failure> {
        let Some(browser) = self.browser.as_deref().filter(|v| !v.is_empty()) else {
            return Ok(None);
        };
        if youtube_video(canonical).as_deref() != Some(canonical) {
            return Err(fail("Session YouTube", "Lien YouTube non reconnu."));
        }
        if !matches!(
            browser,
            "firefox" | "chrome" | "brave" | "edge" | "chromium" | "vivaldi"
        ) {
            return Err(fail("Session YouTube", "Navigateur non pris en charge."));
        }
        if browser == "chrome" {
            if let Some(path) = &self.youtube_cookies_file {
                let cookies = youtube_cookie_file(path)?;
                cmd.args(["--use-extractors", "youtube", "--cookies"])
                    .arg(cookies.path());
                return Ok(Some(cookies));
            }
        }
        let root = std::env::var_os("DOWNLOADVIDEO_YOUTUBE_SESSIONS")
            .map(PathBuf::from)
            .ok_or_else(|| fail("Session YouTube", "Dossier de session indisponible."))?;
        let mut profile = root.join(browser);
        if browser != "firefox" {
            profile.push("Default");
        }
        if !profile.is_dir() {
            return Err(fail(
                "Session YouTube",
                "Ouvre d’abord la session YouTube du navigateur dans Réglages.",
            ));
        }
        cmd.args(["--use-extractors", "youtube", "--cookies-from-browser"])
            .arg(format!("{browser}:{}", profile.display()));
        Ok(None)
    }
}

// yt-dlp writes its jar on exit. Give each job a private, disposable copy of
// the YouTube entries, leaving the user-selected Netscape file intact.
fn youtube_cookie_file(path: &Path) -> Result<tempfile::NamedTempFile, Failure> {
    use std::io::{Read, Write};
    const LIMIT: u64 = 4 * 1024 * 1024;
    let invalid = || {
        fail(
            "Session YouTube",
            "Choisis un fichier de cookies YouTube valide au format Netscape dans Réglages.",
        )
    };
    use std::os::unix::fs::OpenOptionsExt;
    let input = fs::OpenOptions::new()
        .read(true)
        .custom_flags(libc::O_NONBLOCK)
        .open(path)
        .map_err(|_| invalid())?;
    if !input
        .metadata()
        .is_ok_and(|m| m.is_file() && m.len() <= LIMIT)
    {
        return Err(invalid());
    }
    let mut buffer = String::new();
    input
        .take(LIMIT + 1)
        .read_to_string(&mut buffer)
        .map_err(|_| invalid())?;
    if buffer.len() as u64 > LIMIT {
        return Err(invalid());
    }
    let mut rows = buffer.lines();
    if !matches!(
        rows.next(),
        Some("# Netscape HTTP Cookie File" | "# HTTP Cookie File")
    ) {
        return Err(invalid());
    }
    let mut jar = tempfile::NamedTempFile::new().map_err(file_error)?;
    writeln!(jar, "# Netscape HTTP Cookie File").map_err(file_error)?;
    let mut used = false;
    for original in rows {
        let row = original.strip_prefix("#HttpOnly_").unwrap_or(original);
        if row.starts_with('#') || row.is_empty() {
            continue;
        }
        let fields: Vec<_> = row.split('\t').collect();
        let domain = fields[0].trim_start_matches('.').to_ascii_lowercase();
        if domain != "youtube.com" && !domain.ends_with(".youtube.com") {
            continue;
        }
        if fields.len() != 7
            || !matches!(fields[1], "TRUE" | "FALSE")
            || !matches!(fields[3], "TRUE" | "FALSE")
            || fields[5].is_empty()
            || (!fields[4].is_empty() && fields[4].parse::<u64>().is_err())
        {
            return Err(invalid());
        }
        writeln!(jar, "{original}").map_err(file_error)?;
        used = true;
    }
    if !used {
        return Err(invalid());
    }
    Ok(jar)
}

fn event(id: &str, stage: &str, info: Value) {
    crate::send(json!({"event":{"id":id,"stage":stage,"info":info}}))
}
// One process group per invocation. The lock spans spawn/registration and final publication.
async fn run<F: FnMut(&str)>(
    job: &Job,
    mut cmd: Command,
    tool: &str,
    stage: &str,
    mut line: F,
) -> Result<(), Failure> {
    let mut child = {
        let mut c = job.lock().unwrap();
        if c.stopped {
            return Err(stopped(stage));
        }
        cmd.as_std_mut().process_group(0);
        let child = cmd
            .env("LC_ALL", "C")
            .stdin(Stdio::null())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped())
            .kill_on_drop(true)
            .spawn()
            .map_err(|e| {
                fail(
                    stage,
                    &format!(
                        "Impossible de démarrer {tool} ({:?}). Vérifie les moteurs dans Réglages.",
                        e.kind()
                    ),
                )
            })?;
        c.pid = child.id().map(|n| n as i32);
        child
    };
    let stdout = child.stdout.take().unwrap();
    let stderr = child.stderr.take().unwrap();
    let errors = tokio::spawn(async move {
        let mut buf = Vec::new();
        let mut r = BufReader::new(stderr);
        let mut data = Vec::new();
        loop {
            buf.clear();
            if r.read_until(b'\n', &mut buf).await.unwrap_or(0) == 0 {
                break;
            }
            data.extend_from_slice(&buf);
            if data.len() > 16384 {
                data.drain(..data.len() - 8192);
            }
        }
        data
    });
    let mut lines = BufReader::new(stdout).lines();
    while let Ok(Some(s)) = lines.next_line().await {
        line(&s)
    }
    let status = child.wait().await;
    {
        let mut c = job.lock().unwrap();
        c.pid = None;
        if c.stopped {
            return Err(stopped(stage));
        }
    }
    let code = status.map_err(|_| fail(stage, "Fin du processus illisible."))?;
    let err = errors.await.unwrap_or_default();
    if code.success() {
        return Ok(());
    }
    let message = classify(&String::from_utf8_lossy(&err));
    // Only structured, allow-listed facts leave this layer. Extractors may print signed URLs and credentials.
    let mut e = fail(stage, message);
    let stderr = String::from_utf8_lossy(&err);
    if tool == "yt-dlp" {
        e.needs_account = account_required(&stderr);
        e.limit = site_limit(&stderr);
        if e.limit == Some("rate") {
            e.retry_after = stderr.lines().find_map(|line| {
                let (header, value) = line.trim().split_once(':')?;
                let value = value.trim();
                // Only pass a duration or an HTTP date, never arbitrary extractor output.
                let seconds = value.parse::<u32>().is_ok();
                let date = value.len() == 29
                    && value.ends_with(" GMT")
                    && value
                        .bytes()
                        .all(|c| c.is_ascii_alphanumeric() || b", :".contains(&c));
                (header.eq_ignore_ascii_case("retry-after") && (seconds || date))
                    .then(|| value.to_owned())
            });
        }
    }
    let http = ["404", "410", "429", "401", "403", "500", "503"]
        .iter()
        .find(|code| stderr.contains(&format!("HTTP Error {code}")))
        .map(|s| format!(" · HTTP {s}"))
        .unwrap_or_default();
    e.diagnostic = format!(
        "{tool} · {stage} · code {}{http} · {message}",
        code.code().unwrap_or(-1)
    );
    Err(e)
}
pub async fn analyze_url(url: String, clip_key: Option<String>, j: &Job) -> Result<Value, Failure> {
    validate(&url)?;

    let resolved = crate::clipcafe::resolve(&url, clip_key.as_deref(), "best", &j).await;
    let (url, title) = match resolved {
        Ok(v) => v,
        Err(e) => {
            return Err(e);
        }
    };
    if let Some(title) = title {
        return Ok(json!({"title":title}));
    }
    let mut c = ytdlp();
    c.args([
        "--skip-download",
        "--print",
        r#"{"title":%(title)j,"duration":%(duration)j,"creator":%(uploader)j}"#,
        "--",
        &url,
    ]);
    let mut info = None;
    let result = run(&j, c, "yt-dlp", "Analyse", |s| {
        if let Ok(v) = serde_json::from_str::<Value>(s) {
            info = Some(v)
        }
    })
    .await;

    if let Err(failure) = result {
        if failure.needs_account && youtube_video(&url).is_some() {
            return Ok(json!({"requiresAccount":true}));
        }
        return Err(failure);
    }
    info.ok_or_else(|| fail("Analyse", "Métadonnées indisponibles."))
}
#[derive(Deserialize, Clone)]
pub struct Options {
    mode: String,
    container: String,
    quality: String,
    audio: String,
}
fn allowed(o: &Options) -> bool {
    ["edit", "audio"].contains(&o.mode.as_str())
        && ["mp4", "mov", "mkv"].contains(&o.container.as_str())
        && ["best", "2160", "1440", "1080", "720", "480"].contains(&o.quality.as_str())
        && ["wav", "m4a", "mp3", "flac"].contains(&o.audio.as_str())
}
async fn probe(j: &Job, path: &Path) -> Result<Value, Failure> {
    let mut c = Command::new(FP);
    c.args([
        "-v",
        "error",
        "-show_streams",
        "-show_format",
        "-of",
        "json",
    ])
    .arg(path);
    let mut out = String::new();
    run(j, c, "ffprobe", "Vérification", |s| out.push_str(s)).await?;
    serde_json::from_str(&out).map_err(|_| fail("Vérification", "Média illisible."))
}
fn streams(v: &Value) -> (&str, &str, &str) {
    let mut video = "";
    let mut audio = "";
    let mut pix = "";
    if let Some(list) = v["streams"].as_array() {
        for s in list {
            let codec = s["codec_name"].as_str().unwrap_or("");
            match s["codec_type"].as_str() {
                Some("video") if video.is_empty() && s["disposition"]["attached_pic"] != 1 => {
                    video = codec;
                    pix = s["pix_fmt"].as_str().unwrap_or("")
                }
                Some("audio") if audio.is_empty() => audio = codec,
                _ => {}
            }
        }
    }
    (video, audio, pix)
}
fn duration(v: &Value) -> f64 {
    v["format"]["duration"]
        .as_str()
        .and_then(|s| s.parse::<f64>().ok())
        .filter(|n| n.is_finite() && *n > 0.)
        .unwrap_or(0.)
}
fn image_size(info: &Value) -> Option<(u64, u64)> {
    let stream = info["streams"]
        .as_array()?
        .iter()
        .find(|s| s["codec_type"] == "video" && s["disposition"]["attached_pic"] != 1)?;
    Some((stream["width"].as_u64()?, stream["height"].as_u64()?))
}

fn video_filter(info: &Value, quality: &str) -> Option<String> {
    let cap: u64 = quality.parse().ok()?;
    let (width, height) = image_size(info)?;
    (width.min(height) > cap).then(|| {
        if width >= height {
            format!("scale=-2:{cap}")
        } else {
            format!("scale={cap}:-2")
        }
    })
}

fn media_error() -> Failure {
    fail(
        "Vérification",
        "La sortie vidéo exige une image et un son. Vérifie la source ou choisis Audio.",
    )
}
fn file_error(e: io::Error) -> Failure {
    fail("Destination",&format!("Dossier inaccessible ou écriture impossible ({:?}). Reconnecte le volume ou change le dossier.",e.kind()))
}
// Keep the verified media on the same volume and never choose an occupied name.
fn publish_new(source: &Path, destination: &Path) -> io::Result<()> {
    use std::{ffi::CString, os::unix::ffi::OsStrExt};
    let from = CString::new(source.as_os_str().as_bytes())?;
    let to = CString::new(destination.as_os_str().as_bytes())?;
    if unsafe { libc::renamex_np(from.as_ptr(), to.as_ptr(), libc::RENAME_EXCL) } == 0 {
        return Ok(());
    }
    let error = io::Error::last_os_error();
    if error.raw_os_error() != Some(libc::ENOTSUP) && error.raw_os_error() != Some(libc::EOPNOTSUPP)
    {
        return Err(error);
    }
    reserve_and_rename(source, destination)
}

// exFAT on macOS supports ordinary rename and exclusive creation, but not RENAME_EXCL.
fn reserve_and_rename(source: &Path, destination: &Path) -> io::Result<()> {
    let reservation = fs::OpenOptions::new()
        .write(true)
        .create_new(true)
        .open(destination)?;
    match fs::rename(source, destination) {
        Ok(()) => Ok(()),
        Err(error) => {
            if let (Ok(owned), Ok(current)) =
                (reservation.metadata(), fs::symlink_metadata(destination))
            {
                if owned.dev() == current.dev() && owned.ino() == current.ino() {
                    let _ = fs::remove_file(destination);
                }
            }
            Err(error)
        }
    }
}
// Across volumes, publish the complete file before removing its source.
pub fn move_media(source: &Path, expected: Option<&str>, folder: &Path) -> Result<Value, Failure> {
    let absent = || {
        fail(
            "Déplacement",
            "Le fichier d’origine est introuvable ou a été remplacé.",
        )
    };
    let original = fingerprint(source).ok_or_else(absent)?;
    if !source.is_absolute()
        || !folder.is_absolute()
        || !fs::symlink_metadata(source).is_ok_and(|m| m.is_file())
        || expected.is_some_and(|id| id != original)
    {
        return Err(absent());
    }
    let folder = fs::canonicalize(folder).map_err(file_error)?;
    let target = folder.join(source.file_name().ok_or_else(absent)?);
    let unchanged = || fingerprint(source).as_ref() == Some(&original);
    let move_error = |e: io::Error| {
        if e.kind() == io::ErrorKind::AlreadyExists {
            fail("Déplacement", "Un fichier du même nom existe déjà dans ce dossier. Choisis un autre dossier ou renomme le fichier existant.")
        } else {
            fail("Déplacement", &format!("Déplacement impossible. {e}"))
        }
    };
    let ok = |id: String| json!({"path":target,"fingerprint":id});
    if fs::canonicalize(source).map_err(file_error)? == target {
        return Ok(ok(original));
    }
    match publish_new(source, &target) {
        Ok(()) => return Ok(ok(fingerprint(&target).unwrap_or(original))),
        Err(e) if e.raw_os_error() == Some(libc::EXDEV) => (),
        Err(e) => return Err(move_error(e)),
    }
    let temp = tempfile::Builder::new()
        .prefix(".downloadvideo-move-")
        .tempdir_in(&folder)
        .map_err(move_error)?;
    let staged = temp.path().join("media");
    let bytes = fs::copy(source, &staged).map_err(move_error)?;
    fs::File::open(&staged)
        .and_then(|f| f.sync_all())
        .map_err(move_error)?;
    if fs::metadata(source).map_err(move_error)?.len() != bytes || !unchanged() {
        return Err(absent());
    }
    publish_new(&staged, &target).map_err(move_error)?;
    let target_id = fingerprint(&target).ok_or_else(absent)?;
    let removal = if unchanged() {
        fs::remove_file(source).map_err(move_error)
    } else {
        Err(absent())
    };
    if let Err(failure) = removal {
        if fingerprint(&target).as_ref() == Some(&target_id) {
            fs::remove_file(&target).map_err(|_| {
                fail(
                    "Déplacement",
                    "La suppression n’a pas abouti. Vérifie les deux dossiers avant de réessayer.",
                )
            })?;
        }
        return Err(failure);
    }
    Ok(ok(target_id))
}

pub fn fingerprint(path: &Path) -> Option<String> {
    let m = fs::metadata(path).ok()?;
    if !m.is_file() || m.len() == 0 {
        return None;
    }
    Some(format!(
        "{}-{}-{}-{}",
        m.dev(),
        m.ino(),
        m.len(),
        m.mtime_nsec()
    ))
}
// The output template ends in "[id].ext". yt-dlp's intermediate track and fragment
// names add another suffix; never accept those, or a previous file outside this job.
fn verified_input(root: &Path, reported: Option<PathBuf>) -> Result<PathBuf, Failure> {
    reported
        .and_then(|path| path.canonicalize().ok())
        .filter(|path| {
            let extension = path.extension().and_then(|s| s.to_str());
            path.parent() == Some(root)
                && path
                    .file_stem()
                    .and_then(|s| s.to_str())
                    .is_some_and(|s| s.ends_with(']'))
                && !matches!(extension, Some("part" | "ytdl" | "ytdlpart") | None)
                && fingerprint(path).is_some()
        })
        .ok_or_else(|| {
            fail(
                "Vérification",
                "yt-dlp n’a pas fourni de fichier final valide.",
            )
        })
}
async fn transfer(
    id: &str,
    url: &str,
    dir: &Path,
    o: &Options,
    clip_key: Option<&str>,
    session: Option<&YouTubeSession>,
    j: &Job,
) -> Result<Value, Failure> {
    validate(url)?;
    if !allowed(o) {
        return Err(fail("Format", "Choix de sortie invalide."));
    }
    let dest = dir.canonicalize().map_err(file_error)?;
    let temp = tempfile::Builder::new()
        .prefix(".downloadvideo-")
        .tempdir_in(&dest)
        .map_err(file_error)?;
    let (media_url, clip_title) = crate::clipcafe::resolve(url, clip_key, &o.quality, j).await?;
    let root = temp.path();
    let mut c = ytdlp();
    let cookie_jar = session
        .map(|s| s.configure(&mut c, &media_url))
        .transpose()?;
    c.args(["--no-simulate","--newline","--progress","--progress-delta","0.3","--progress-template",r#"download:DV {"bytes":%(progress.downloaded_bytes)j,"total":%(progress.total_bytes)j,"estimate":%(progress.total_bytes_estimate)j,"speed":%(progress.speed)j,"eta":%(progress.eta)j}"#,"--progress-template","postprocess:PP %(progress.postprocessor)s","--print",r#"before_dl:META {"title":%(title)j,"duration":%(duration)j,"creator":%(uploader)j,"width":%(width)j,"height":%(height)j}"#,"--print",r#"after_move:FILE %(filepath)j"#,"--merge-output-format","mkv","-P"]).arg(root);
    c.args([
        "-o",
        "%(title).100B [%(id).40B].%(ext)s",
        "-f",
        if o.mode == "audio" {
            "ba/b"
        } else {
            "bv*+ba/b"
        },
    ]);
    let sort = if o.quality == "best" {
        "res".into()
    } else {
        format!("res:{}", o.quality)
    };
    let sort = if o.mode == "audio" {
        if o.audio == "m4a" {
            "acodec:aac,abr".into()
        } else {
            "abr".into()
        }
    } else {
        format!("{sort},fps,hdr:sdr,vcodec:h264,acodec:aac")
    };
    c.args(["--format-sort-force", "-S", &sort, "--", &media_url]);
    let mut input = None;
    let mut title = String::new();
    let mut phase = "Analyse";
    event(id, phase, Value::Null);
    let result = run(j, c, "yt-dlp", "Téléchargement", |s| {
        if let Some(s) = s.strip_prefix("FILE ") {
            input = serde_json::from_str::<String>(s).ok().map(PathBuf::from)
        } else if let Some(s) = s.strip_prefix("META ") {
            let mut meta = serde_json::from_str::<Value>(s).unwrap_or_else(|_| json!({}));
            title = clip_title
                .clone()
                .unwrap_or_else(|| meta["title"].as_str().unwrap_or_default().into());
            meta["title"] = json!(title);
            phase = "Téléchargement";
            event(id, phase, meta)
        } else if let Some(s) = s.strip_prefix("DV ") {
            phase = "Téléchargement";
            if let Ok(v) = serde_json::from_str(s) {
                event(id, phase, v)
            }
        } else if s.starts_with("PP Merger") {
            phase = "Assemblage";
            event(id, phase, Value::Null)
        }
    })
    .await;
    drop(cookie_jar);
    result.map_err(|mut e| {
        e.stage = phase.into();
        e
    })?;
    let input = verified_input(root, input)?;
    event(id, "Vérification", Value::Null);
    let info = probe(j, &input).await?;
    let (video, audio, _) = streams(&info);
    if audio.is_empty() {
        return Err(if o.mode == "audio" {
            fail(
                "Vérification",
                "Cette source ne contient aucune piste audio.",
            )
        } else {
            media_error()
        });
    }
    if o.mode != "audio" && video.is_empty() {
        return Err(media_error());
    }
    let audio_only = o.mode == "audio";
    let ext = if audio_only {
        o.audio.as_str()
    } else {
        o.container.as_str()
    };
    let result_dir = root.join("final");
    fs::create_dir(&result_dir).map_err(file_error)?;
    let out = result_dir.join("media").with_extension(ext);
    let audio_codec = if audio_only {
        match ext {
            "wav" => "pcm_s24le",
            "mp3" => "mp3",
            "flac" => "flac",
            _ => "aac",
        }
    } else {
        "aac"
    };
    let filter = video_filter(&info, &o.quality);
    let copy_video = video == "h264" && filter.is_none();
    let mut method = None;
    let encode = |hardware: bool| {
        let mut f = Command::new(FF);
        f.args([
            "-nostdin",
            "-hide_banner",
            "-loglevel",
            "error",
            "-xerror",
            "-y",
            "-i",
        ])
        .arg(&input);
        if audio_only {
            f.args(["-vn"]);
        } else {
            f.args(["-map", "0:V:0"]);
            if copy_video {
                f.args(["-c:v", "copy"]);
            } else {
                if hardware {
                    f.args(["-c:v", "h264_videotoolbox", "-q:v", "70", "-allow_sw", "0"]);
                } else {
                    f.args(["-c:v", "libx264", "-preset", "veryfast", "-crf", "18"]);
                }
                f.args([
                    "-vf",
                    filter.as_deref().unwrap_or("pad=ceil(iw/2)*2:ceil(ih/2)*2"),
                    "-pix_fmt",
                    "yuv420p",
                ]);
            }
        }
        f.args([
            "-map",
            "0:a:0",
            "-c:a",
            if audio == audio_codec {
                "copy"
            } else if audio_codec == "mp3" {
                "libmp3lame"
            } else {
                audio_codec
            },
        ]);
        if audio != audio_codec && audio_codec == "aac" {
            f.args(["-b:a", "256k"]);
        }
        if matches!(ext, "mp4" | "mov" | "m4a") {
            f.args(["-movflags", "+faststart"]);
        }
        f.args(["-progress", "pipe:1", "-nostats"]).arg(&out);
        f
    };
    let total_seconds = duration(&info);
    let report = |stage: &'static str| {
        move |line: &str| {
            if let Some(us) = line.strip_prefix("out_time_us=").and_then(|v| v.parse::<f64>().ok()) {
                if total_seconds > 0. {
                    event(id, stage, json!({"percent":(us / 1e6 / total_seconds).clamp(0., 1.)}));
                }
            }
        }
    };
    if audio_only || copy_video {
        let stage = if audio_only {
            "Préparation audio"
        } else {
            "Copie vidéo H.264"
        };
        event(id, stage, Value::Null);
        run(j, encode(false), "FFmpeg", stage, report(stage)).await?;
        if !audio_only {
            method = Some("H.264 copié");
        }
    } else {
        let stage = "Conversion H.264 matérielle";
        event(id, stage, Value::Null);
        match run(j, encode(true), "FFmpeg", stage, report(stage)).await {
            Ok(()) => method = Some("H.264 matériel"),
            Err(e) if !e.stopped && e.message == "Encodeur matériel H.264 indisponible." => {
                let stage = "Conversion H.264 logicielle";
                event(id, stage, Value::Null);
                run(j, encode(false), "FFmpeg", stage, report(stage)).await?;
                method = Some("H.264 logiciel");
            }
            Err(e) => return Err(e),
        }
    }
    event(id, "Vérification", Value::Null);
    let check = probe(j, &out).await?;
    let (v, a, p) = streams(&check);
    let seconds = duration(&check);
    let dimensions = image_size(&check);
    let valid = a == audio_codec
        && if audio_only {
            v.is_empty()
        } else {
            v == "h264" && (copy_video || p == "yuv420p")
        };
    if !valid || seconds == 0. {
        return Err(fail(
            "Vérification",
            "Les pistes ou la durée du fichier final ne correspondent pas à la sortie choisie.",
        ));
    }
    let mut decode = Command::new(FF);
    decode
        .args(["-nostdin", "-v", "error", "-xerror", "-i"])
        .arg(&out)
        .args([
            "-t", "1", "-map", "0:V:0?", "-map", "0:a:0", "-f", "null", "-",
        ]);
    run(j, decode, "FFmpeg", "Lecture de contrôle", |_| {}).await?;
    let mut c = j.lock().unwrap();
    if c.stopped {
        return Err(stopped("Publication"));
    }
    let stem = input
        .file_stem()
        .and_then(|s| s.to_str())
        .unwrap_or("Vidéo");
    for n in 1..10000 {
        let name = if n == 1 {
            format!("{stem}.{ext}")
        } else {
            format!("{stem} ({n}).{ext}")
        };
        let path = dest.join(name);
        match publish_new(&out, &path) {
            Ok(()) => {
                c.published = true;
                return Ok(
                    json!({"path":path,"title":title,"fingerprint":fingerprint(&path),"duration":seconds,"width":dimensions.map(|s| s.0),"height":dimensions.map(|s| s.1),"video":v,"audio":a,"sourceVideo":if audio_only {None} else {Some(video)},"videoProcessing":method}),
                );
            }
            Err(error) if error.kind() == io::ErrorKind::AlreadyExists => continue,
            Err(error) => return Err(file_error(error)),
        }
    }
    Err(fail(
        "Destination",
        "Trop de fichiers homonymes dans ce dossier.",
    ))
}
pub async fn download_video(
    id: String,
    url: String,
    directory: String,
    options: Options,
    clip_key: Option<String>,
    session: &YouTubeSession,
    j: &Job,
) -> Result<Value, Failure> {
    let dest = Path::new(&directory);
    let public = transfer(&id, &url, dest, &options, clip_key.as_deref(), None, j).await;
    if let Err(failure) = &public {
        if let Some(video) = session.retry_url(&url, failure) {
            event(&id, "Accès avec la session YouTube", Value::Null);
            return transfer(
                &id,
                &video,
                dest,
                &options,
                clip_key.as_deref(),
                Some(session),
                j,
            )
            .await;
        }
    }
    public
}

#[cfg(test)]
#[path = "../../tests/engine.rs"]
mod tests;
