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
}
pub(crate) fn fail(stage: &str, message: &str) -> Failure {
    Failure {
        stage: stage.into(),
        message: message.into(),
        diagnostic: format!("{stage} · {message}"),
        stopped: false,
    }
}
pub(crate) fn stopped(stage: &str) -> Failure {
    Failure {
        stopped: true,
        ..fail(stage, "Arrêt demandé.")
    }
}
fn classify(s: &str) -> &'static str {
    let s = s.to_lowercase();
    if s.contains("http error 404") || s.contains("410 gone") {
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
        "not a bot",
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

    result?;
    info.ok_or_else(|| fail("Analyse", "Métadonnées indisponibles."))
}
#[derive(Deserialize, Clone)]
pub struct Options {
    mode: String,
    container: String,
    quality: String,
    audio: String,
    #[serde(default = "default_codec")]
    codec: String,
}
fn default_codec() -> String {
    "h264".into()
}
fn allowed(o: &Options) -> bool {
    ["edit", "source", "audio"].contains(&o.mode.as_str())
        && match o.container.as_str() {
            "mp4" | "mkv" => ["h264", "hevc", "vp9", "av1"].contains(&o.codec.as_str()),
            "mov" => ["h264", "hevc"].contains(&o.codec.as_str()),
            "webm" => ["vp9", "av1"].contains(&o.codec.as_str()),
            _ => false,
        }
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
fn media_error() -> Failure {
    fail(
        "Vérification",
        "La sortie vidéo exige une image et un son. Vérifie la source ou choisis Audio seul.",
    )
}
fn file_error(e: io::Error) -> Failure {
    fail("Destination",&format!("Dossier inaccessible ou écriture impossible ({:?}). Reconnecte le volume ou change le dossier.",e.kind()))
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
    c.args(["--no-simulate","--newline","--progress","--progress-delta","0.3","--progress-template",r#"download:DV {"bytes":%(progress.downloaded_bytes)j,"total":%(progress.total_bytes)j,"estimate":%(progress.total_bytes_estimate)j,"speed":%(progress.speed)j,"eta":%(progress.eta)j}"#,"--progress-template","postprocess:PP %(progress.postprocessor)s","--print",r#"before_dl:TITLE %(title)j"#,"--print",r#"after_move:FILE %(filepath)j"#,"--merge-output-format","mkv","-P"]).arg(root);
    c.args([
        "-o",
        "%(title).100B [%(id).40B].%(ext)s",
        "-f",
        if o.mode == "audio" { "ba/b" } else { "bv+ba/b" },
    ]);
    let sort = if o.quality == "best" {
        "res".into()
    } else {
        format!("res:{}", o.quality)
    };
    c.args(["-S", &sort, "--", &media_url]);
    let mut input = None;
    let mut title = String::new();
    let mut phase = "Analyse";
    event(id, phase, Value::Null);
    let result = run(j, c, "yt-dlp", "Téléchargement", |s| {
        if let Some(s) = s.strip_prefix("FILE ") {
            input = serde_json::from_str::<String>(s).ok().map(PathBuf::from)
        } else if let Some(s) = s.strip_prefix("TITLE ") {
            title = clip_title
                .clone()
                .unwrap_or_else(|| serde_json::from_str(s).unwrap_or_default());
            phase = "Transfert";
            event(id, phase, json!({"title":title}))
        } else if let Some(s) = s.strip_prefix("DV ") {
            phase = "Transfert";
            if let Ok(v) = serde_json::from_str(s) {
                event(id, phase, v)
            }
        } else if s.starts_with("PP Merger") {
            phase = "Assemblage";
            event(id, phase, Value::Null)
        }
    })
    .await;
    result.map_err(|mut e| {
        e.stage = phase.into();
        e
    })?;
    let input = verified_input(root, input)?;
    event(id, "Vérification", Value::Null);
    let info = probe(j, &input).await?;
    let (video, audio, pix) = streams(&info);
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
    let ext = match o.mode.as_str() {
        "audio" => o.audio.as_str(),
        "source" => "mkv",
        _ => o.container.as_str(),
    };
    let result_dir = root.join("final");
    fs::create_dir(&result_dir).map_err(file_error)?;
    let out = result_dir.join("media").with_extension(ext);
    event(id, "Préparation du fichier", Value::Null);
    let mut f = Command::new(FF);
    f.args([
        "-nostdin",
        "-hide_banner",
        "-loglevel",
        "error",
        "-xerror",
        "-i",
    ])
    .arg(&input);
    if o.mode == "audio" {
        f.args([
            "-map",
            "0:a:0",
            "-vn",
            "-c:a",
            match ext {
                "wav" => "pcm_s24le",
                "mp3" => "libmp3lame",
                "flac" => "flac",
                _ => "aac",
            },
        ]);
    } else {
        f.args(["-map", "0:V:0", "-map", "0:a:0"]);
        if o.mode == "source" {
            f.args(["-c", "copy"]);
        } else {
            if video == o.codec && pix == "yuv420p" {
                f.args(["-c:v", "copy"]);
            } else {
                let encoder: &[&str] = match o.codec.as_str() {
                    "hevc" => &["-c:v", "libx265", "-preset", "veryfast", "-crf", "23"],
                    "vp9" => &[
                        "-c:v",
                        "libvpx-vp9",
                        "-row-mt",
                        "1",
                        "-cpu-used",
                        "5",
                        "-crf",
                        "32",
                        "-b:v",
                        "0",
                    ],
                    "av1" => &["-c:v", "libsvtav1", "-preset", "9", "-crf", "32"],
                    _ => &["-c:v", "libx264", "-preset", "veryfast", "-crf", "18"],
                };
                f.args(encoder).args([
                    "-vf",
                    "pad=ceil(iw/2)*2:ceil(ih/2)*2",
                    "-pix_fmt",
                    "yuv420p",
                ]);
            }
            let webm = o.container == "webm";
            if audio == if webm { "opus" } else { "aac" } {
                f.args(["-c:a", "copy"]);
            } else {
                f.args([
                    "-c:a",
                    if webm { "libopus" } else { "aac" },
                    "-b:a",
                    if webm { "160k" } else { "256k" },
                ]);
            }
            if ["mp4", "mov"].contains(&o.container.as_str()) {
                f.args(["-movflags", "+faststart"]);
                if o.codec == "hevc" {
                    f.args(["-tag:v", "hvc1"]);
                }
            }
        }
    }
    f.arg(&out);
    run(j, f, "FFmpeg", "Préparation du fichier", |_| {}).await?;
    event(id, "Vérification", Value::Null);
    let check = probe(j, &out).await?;
    let (v, a, p) = streams(&check);
    let seconds = duration(&check);
    let valid = match o.mode.as_str() {
        "edit" => {
            v == o.codec
                && p == "yuv420p"
                && a == if o.container == "webm" { "opus" } else { "aac" }
        }
        "audio" => {
            v.is_empty()
                && a == match ext {
                    "wav" => "pcm_s24le",
                    "mp3" => "mp3",
                    "flac" => "flac",
                    _ => "aac",
                }
        }
        _ => v == video && a == audio,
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
    // renamex_np(RENAME_EXCL) atomically publishes on the destination volume, including external disks.
    use std::{ffi::CString, os::unix::ffi::OsStrExt};
    let from = CString::new(out.as_os_str().as_bytes()).unwrap();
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
        let to = CString::new(path.as_os_str().as_bytes()).unwrap();
        if unsafe { libc::renamex_np(from.as_ptr(), to.as_ptr(), libc::RENAME_EXCL) } == 0 {
            c.published = true;
            return Ok(
                json!({"path":path,"title":title,"fingerprint":fingerprint(&path),"duration":seconds,"video":v,"audio":a}),
            );
        }
        let err = io::Error::last_os_error();
        if err.kind() != io::ErrorKind::AlreadyExists {
            return Err(file_error(err));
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
    j: &Job,
) -> Result<Value, Failure> {
    transfer(
        &id,
        &url,
        Path::new(&directory),
        &options,
        clip_key.as_deref(),
        &j,
    )
    .await
}

#[cfg(test)]
#[path = "../../tests/engine.rs"]
mod tests;
