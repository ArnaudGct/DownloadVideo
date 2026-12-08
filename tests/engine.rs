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
    assert!(account_required(
        "Private video. Sign in if you have been granted access."
    ));
    assert!(account_required("Sign in to confirm your age"));
    assert!(!account_required(
        "Private video: sign in to confirm you’re not a bot"
    ));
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
    let other = "https://www.example.org/video.mp4";
    assert_eq!(
        use_session(&mut cmd, other, Some("firefox")).unwrap(),
        other
    );
    assert_eq!(use_session(&mut cmd, canonical, None).unwrap(), canonical);
    assert!(!cmd
        .as_std()
        .get_args()
        .any(|a| a == "--cookies-from-browser"));
    assert!(use_session(&mut cmd, canonical, Some("invalid")).is_err());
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
