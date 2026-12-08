use super::*;
#[test]
fn causes_distinctes() {
    let samples = [
        "HTTP Error 404: Not Found",
        "HTTP Error 429: Too Many Requests",
        "HTTP Error 403: Forbidden",
        "Connection refused",
        "Requested format is not available",
    ];
    let different = samples
        .map(classify)
        .into_iter()
        .collect::<std::collections::HashSet<_>>();
    assert_eq!(different.len(), samples.len());
}
#[tokio::test]
async fn processus_en_echec_et_outil_absent() {
    let j = Job::default();
    let mut cmd = Command::new("/bin/sh");
    // Diagnostic contains only safe facts even if the extractor has logged a signed address.
    cmd.args([
        "-c",
        "echo 'ERROR: HTTP Error 404 https://invalid.example/a?token=private-test' >&2; exit 1",
    ]);
    let e = run(&j, cmd, "yt-dlp", "Analyse", |_| {}).await.unwrap_err();
    assert!(e.diagnostic.contains("HTTP 404"));
    assert!(!e.diagnostic.contains("private-test"));
    let e = run(
        &j,
        Command::new("/no-such-downloadvideo-test-engine"),
        "ffprobe",
        "Vérification",
        |_| {},
    )
    .await
    .unwrap_err();
    assert!(e.message.contains("démarrer ffprobe"));
}
#[tokio::test]
async fn annulation_ffmpeg() {
    let job = Job::default();
    let run_job = job.clone();
    let work = tokio::spawn(async move {
        let mut c = Command::new(FF);
        c.args([
            "-nostdin",
            "-v",
            "error",
            "-re",
            "-f",
            "lavfi",
            "-i",
            "testsrc2=s=160x90:r=25",
            "-t",
            "50",
            "-f",
            "null",
            "-",
        ]);
        run(&run_job, c, "FFmpeg", "Préparation du fichier", |_| {}).await
    });
    tokio::time::timeout(std::time::Duration::from_secs(3), async {
        while job.lock().unwrap().pid.is_none() {
            tokio::time::sleep(std::time::Duration::from_millis(10)).await
        }
    })
    .await
    .unwrap();
    let pid = job.lock().unwrap().pid.unwrap();
    stop(&job);
    assert!(work.await.unwrap().unwrap_err().stopped);
    assert_eq!(unsafe { libc::kill(-pid, 0) }, -1);
}

#[test]
fn session_restraint_et_resolution() {
    assert!(!account_required(
        "Private video. Sign in if you have been granted access."
    ));
    assert!(account_required("Sign in to confirm your age"));
    assert!(!account_required(
        "Private video: sign in to confirm you’re not a bot"
    ));
    for message in [
        "HTTP Error 429: Too Many Requests",
        "This content isn't available, try again later",
        "YouTube rate-limited this session",
    ] {
        assert_eq!(site_limit(message), Some("rate"));
        assert!(!account_required(message));
    }
    assert_eq!(
        site_limit("Sign in to confirm you're not a bot"),
        Some("verification")
    );
    assert_eq!(site_limit("Sign in to confirm your age"), None);
    assert_eq!(site_limit("HTTP Error 403: Forbidden"), None);
    assert!(!account_required("HTTP Error 429: too many requests"));
    assert!(!account_required("HTTP Error 403: Forbidden"));
    let canonical = "https://www.youtube.com/watch?v=abcdefghijk";
    assert_eq!(
        youtube_video("https://youtu.be/abcdefghijk?t=18").as_deref(),
        Some(canonical)
    );
    assert_eq!(
        youtube_video("https://www.youtube.com/shorts/abcdefghijk").as_deref(),
        Some(canonical)
    );
    for url in [
        "https://youtube.com.example.org/watch?v=abcdefghijk",
        "https://youtube.com/redirect?q=elsewhere",
        "http://youtube.com/watch?v=abcdefghijk",
        "https://youtube.com:444/watch?v=abcdefghijk",
        "https://youtu.be/../elsewhere",
    ] {
        assert!(youtube_video(url).is_none());
    }
    let mut cmd = ytdlp();
    let session = YouTubeSession::default();
    assert!(session.configure(&mut cmd, canonical).unwrap().is_none());
    let session = YouTubeSession {
        browser: Some("invalid".into()),
        ..session
    };
    assert!(session.configure(&mut cmd, canonical).is_err());
    assert!(!cmd
        .as_std()
        .get_args()
        .any(|a| a == "--cookies-from-browser" || a == "--cookies"));
    assert!(!account_required(
        "Join this channel to get access to members-only content."
    ));
    assert!(!account_required(
        "This video is private. Sign in to confirm your age."
    ));
    let info = json!({"streams":[{"codec_type":"video","width":3840,"height":2160}]});
    assert_eq!(video_filter(&info, "best"), None);
    assert_eq!(video_filter(&info, "2160"), None);
    assert_eq!(
        video_filter(&info, "1080").as_deref(),
        Some("scale=-2:1080")
    );
}
#[test]
fn validate_reported_path() {
    let tmp = tempfile::tempdir().unwrap();
    let dir = tmp.path().canonicalize().unwrap();
    let stage = dir.join("job");
    fs::create_dir(&stage).unwrap();
    let real = stage.join("Mire [1].mp4");
    fs::write(&real, b"fixture").unwrap();
    assert_eq!(verified_input(&stage, Some(real.clone())).unwrap(), real);
    assert!(verified_input(&stage, None).is_err());
    assert!(verified_input(&stage, Some(PathBuf::new())).is_err());
    for candidate in [
        dir.join("Mire [1].mp4"),
        stage.join("Mire [1].part"),
        stage.join("Mire [1].mp4.part-Frag2"),
        stage.join("Mire [1].f137.mp4"),
    ] {
        fs::write(&candidate, b"fixture").unwrap();
        assert!(verified_input(&stage, Some(candidate)).is_err());
    }
    fs::write(&real, b"").unwrap();
    assert!(verified_input(&stage, Some(real)).is_err());
}
#[test]
fn fichier_chrome_limite_a_youtube_et_isole_par_tache() {
    use std::os::unix::fs::PermissionsExt;
    let tmp = tempfile::tempdir().unwrap();
    let path = tmp.path().join("export.txt");
    let row = "#HttpOnly_.youtube.com\tTRUE\t/\tTRUE\t0\tfixture\tvalue";
    let header = "# Netscape HTTP Cookie File";
    let sample =
        format!("{header}\r\n{row}\r\n.youtube.com.invalid\tTRUE\t/\tTRUE\t0\tother\tvalue\r\n");
    fs::write(&path, &sample).unwrap();
    let session = YouTubeSession {
        browser: Some("chrome".into()),
        youtube_cookies_file: Some(path.clone()),
    };
    let url = "https://www.youtube.com/watch?v=abcdefghijk";
    let mut cmd = ytdlp();
    let first = session.configure(&mut cmd, url).unwrap().unwrap();
    let second = session.configure(&mut ytdlp(), url).unwrap().unwrap();
    assert_ne!(first.path(), second.path());
    assert_eq!(
        fs::read_to_string(first.path()).unwrap(),
        format!("{header}\n{row}\n")
    );
    assert_eq!(
        first.as_file().metadata().unwrap().permissions().mode() & 0o777,
        0o600
    );
    assert!(cmd.as_std().get_args().any(|a| a == "--cookies"));
    assert!(!cmd
        .as_std()
        .get_args()
        .any(|a| a == "--cookies-from-browser"));
    let first_path = first.path().to_owned();
    drop(first);
    assert!(!first_path.exists());
    assert_eq!(fs::read_to_string(&path).unwrap(), sample);
    assert!(session
        .configure(&mut ytdlp(), "https://example.org/")
        .is_err());
    let failure = Failure {
        needs_account: true,
        ..fail("Analyse", "essai")
    };
    assert_eq!(
        session
            .retry_url("https://youtu.be/abcdefghijk", &failure)
            .as_deref(),
        Some(url)
    );
    assert!(session
        .retry_url("https://example.org/", &failure)
        .is_none());
    assert!(session.retry_url(url, &fail("Analyse", "quota")).is_none());
    for bad in [
        "pas un fichier de cookies",
        "# HTTP Cookie File\n.youtube.com\tTRUE",
        "# HTTP Cookie File\n# vide",
    ] {
        fs::write(&path, bad).unwrap();
        assert!(youtube_cookie_file(&path).is_err());
    }
}

#[test]
fn publication_exfat_concurrente_et_nettoyage() {
    let tmp = tempfile::tempdir().unwrap();
    let output = tmp.path().join("meme-nom.mp4");
    let missing = tmp.path().join("absent");
    assert!(reserve_and_rename(&missing, &output).is_err());
    assert!(!output.exists());
    let a = tmp.path().join("a");
    let b = tmp.path().join("b");
    fs::write(&a, b"A").unwrap();
    fs::write(&b, b"B").unwrap();
    let (left, right) = std::thread::scope(|s| {
        let first = s.spawn(|| reserve_and_rename(&a, &output));
        let second = s.spawn(|| reserve_and_rename(&b, &output));
        (first.join().unwrap(), second.join().unwrap())
    });
    let content = fs::read(&output).unwrap();
    match (left, right) {
        (Ok(()), Err(e)) => {
            assert_eq!(content, b"A");
            assert_eq!(e.kind(), io::ErrorKind::AlreadyExists);
            assert!(b.exists());
        }
        (Err(e), Ok(())) => {
            assert_eq!(content, b"B");
            assert_eq!(e.kind(), io::ErrorKind::AlreadyExists);
            assert!(a.exists());
        }
        _ => panic!("La réservation doit avoir un seul gagnant."),
    }
}

#[test]
fn deplacement_fichier_historique() {
    let source_dir = tempfile::tempdir().unwrap();
    let dest_dir = tempfile::tempdir().unwrap();
    let source = source_dir.path().join("Plan été #1.mp4");
    let target = dest_dir.path().join(source.file_name().unwrap());
    fs::write(&source, b"source").unwrap();
    let id = fingerprint(&source).unwrap();
    let result = move_media(&source, Some(&id), source_dir.path()).unwrap();
    assert_eq!(result["fingerprint"], id);
    fs::write(&target, b"homonyme").unwrap();
    assert!(move_media(&source, Some(&id), dest_dir.path()).is_err());
    assert_eq!(fs::read(&target).unwrap(), b"homonyme");
    assert_eq!(fs::read(&source).unwrap(), b"source");
    fs::remove_file(&target).unwrap();
    assert!(move_media(&source, Some("remplacé"), dest_dir.path()).is_err());
    assert!(!target.exists());
    let moved = move_media(&source, None, dest_dir.path()).unwrap();
    assert_eq!(fs::read(&target).unwrap(), b"source");
    assert_eq!(moved["fingerprint"], fingerprint(&target).unwrap());
    assert!(!source.exists());
    assert!(move_media(&source, Some(&id), dest_dir.path()).is_err());
}
