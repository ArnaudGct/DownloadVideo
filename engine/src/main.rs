mod clipcafe;
mod engine;
mod storage;

use engine::{fail, Failure, Job, Options};
use serde::Deserialize;
use serde_json::{json, Value};
use std::io::{self, BufRead, Write};
use std::path::{Path, PathBuf};

#[derive(Deserialize)]
#[serde(tag = "action", rename_all = "camelCase")]
enum Request {
    Analyze {
        url: String,
        key: Option<String>,
    },
    Download {
        id: String,
        url: String,
        directory: String,
        options: Options,
        key: Option<String>,
        #[serde(flatten)]
        session: engine::YouTubeSession,
    },
    Versions,
    UpgradeEngines {
        packages: Vec<String>,
    },
    MoveMedia {
        path: PathBuf,
        fingerprint: Option<String>,
        directory: PathBuf,
    },
    Availability {
        files: Vec<(PathBuf, Option<String>)>,
    },
    PreviousProfile,
    Legacy,
}

pub fn send(message: Value) {
    let _ = writeln!(io::stdout().lock(), "{message}");
}

async fn execute(request: Request, job: &Job) -> Result<Value, Failure> {
    let webkit =
        || PathBuf::from(std::env::var_os("HOME").unwrap_or_default()).join("Library/WebKit");
    match request {
        Request::Analyze { url, key } => engine::analyze_url(url, key, job).await,
        Request::Download {
            id,
            url,
            directory,
            options,
            key,
            session,
        } => engine::download_video(id, url, directory, options, key, &session, job).await,
        Request::UpgradeEngines { packages } => {
            Ok(storage::upgrade_packages(&packages).await?.into())
        }
        Request::Versions => Ok(storage::engines().await.into()),
        Request::MoveMedia {
            path,
            fingerprint,
            directory,
        } => engine::move_media(&path, fingerprint.as_deref(), &directory),
        Request::Availability { files } => Ok(files
            .iter()
            .map(|(p, expected)| {
                engine::fingerprint(Path::new(p))
                    .is_some_and(|s| expected.as_ref().is_none_or(|old| *old == s))
            })
            .collect::<Vec<_>>()
            .into()),
        Request::PreviousProfile => {
            storage::previous(&webkit().join("fr.arnaudgct.downloadvideo/WebsiteData"))
                .map_err(|s| fail("Migration", &s))
        }
        Request::Legacy => storage::legacy(&webkit().join("com.remuxfast.app/WebsiteData"))
            .map_err(|s| fail("Import", &s)),
    }
}

// One request per helper. Closing the parent's pipe stops this job's entire process group,
// including if the GUI exits while FFmpeg is assembling the result.
#[tokio::main(worker_threads = 2)]
async fn main() {
    let mut line = String::new();
    if io::stdin().lock().read_line(&mut line).is_err() {
        return;
    }
    let request = match serde_json::from_str(&line) {
        Ok(v) => v,
        Err(_) => {
            send(json!({"error":fail("Moteur","Commande illisible.")}));
            return;
        }
    };
    let job = Job::default();
    let guard = job.clone();
    std::thread::spawn(move || {
        let mut stop = String::new();
        let _ = io::stdin().lock().read_line(&mut stop);
        engine::stop(&guard);
    });
    match execute(request, &job).await {
        Ok(v) => send(json!({"result":v})),
        Err(e) => send(json!({"error":e})),
    }
}
