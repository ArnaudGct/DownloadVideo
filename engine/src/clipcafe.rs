use crate::engine::{fail, stopped, Failure, Job};
use serde_json::Value;
use std::time::Duration;
use url::Url;

// Only the official Clip Café endpoint receives the session key. Neither it nor a signed
// media URL is written to preferences, task history or diagnostics.
pub async fn resolve(
    input: &str,
    key: Option<&str>,
    quality: &str,
    job: &Job,
) -> Result<(String, Option<String>), Failure> {
    let u = Url::parse(input).map_err(|_| fail("Analyse", "Adresse invalide."))?;
    if !matches!(u.host_str(), Some("clip.cafe" | "www.clip.cafe")) {
        return Ok((input.to_owned(), None));
    }
    let key = key.filter(|s| !s.trim().is_empty()).ok_or_else(|| {
        fail(
            "Analyse",
            "Clip Café demande une clé API. Renseigne-la dans Réglages puis réessaie.",
        )
    })?;
    let parts: Vec<_> = u
        .path_segments()
        .into_iter()
        .flatten()
        .filter(|v| !v.is_empty())
        .collect();
    if parts.len() < 2 {
        return Err(fail("Analyse", "Utilise l’adresse d’un extrait Clip Café."));
    }
    let slug = parts[parts.len() - 1];
    let movie = parts[parts.len() - 2];
    let fetch = async {
        let client = reqwest::Client::builder()
            .timeout(Duration::from_secs(20))
            .redirect(reqwest::redirect::Policy::none())
            .build()
            .map_err(|_| fail("Analyse", "Client Clip Café indisponible."))?;
        let response = client
            .get("https://api.clip.cafe/")
            .query(&[("api_key", key), ("movie_slug", movie), ("slug", slug)])
            .send()
            .await
            .map_err(|_| fail("Analyse", "Connexion à Clip Café impossible."))?;
        if !response.status().is_success() {
            let status = response.status().as_u16();
            return Err(fail(
                "Analyse",
                match status {
                    401 | 403 => "Clip Café a refusé la clé ou l’accès à cet extrait.",
                    404 => "Extrait Clip Café introuvable (404).",
                    429 => "Limite temporaire de Clip Café. Réessaie plus tard.",
                    _ => "Réponse inattendue de l’API Clip Café.",
                },
            ));
        }
        let data: Value = response
            .json()
            .await
            .map_err(|_| fail("Analyse", "Réponse Clip Café illisible."))?;
        let height = quality.parse::<i32>().unwrap_or(10000);
        let source = data
            .pointer("/hits/hits")
            .and_then(Value::as_array)
            .into_iter()
            .flatten()
            .filter_map(|row| row.get("_source"))
            .filter(|s| {
                s["slug"].as_str().is_some_and(|s| {
                    s == slug
                        || s.strip_prefix(slug)
                            .is_some_and(|tail| tail.starts_with('-'))
                })
            })
            .filter(|s| {
                s["download"]
                    .as_str()
                    .and_then(|v| Url::parse(v).ok())
                    .is_some_and(|u| u.scheme() == "https")
            })
            .min_by_key(|s| {
                let h = s["resolution"]
                    .as_str()
                    .and_then(|r| r.split_once('x'))
                    .and_then(|(_, h)| h.parse::<i32>().ok())
                    .unwrap_or(0);
                height.abs_diff(h)
            });
        let s = source.ok_or_else(|| {
            fail(
                "Analyse",
                "Aucun téléchargement autorisé pour cet extrait Clip Café.",
            )
        })?;
        Ok((
            s["download"].as_str().unwrap().to_owned(),
            Some(s["title"].as_str().unwrap_or(slug).to_owned()),
        ))
    };
    tokio::pin!(fetch);
    loop {
        tokio::select! {r=&mut fetch=>return r,_=tokio::time::sleep(Duration::from_millis(100))=>{if job.lock().unwrap().stopped{return Err(stopped("Analyse"))}}}
    }
}
