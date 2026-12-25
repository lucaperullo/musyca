//! Musyca's YouTube playback as a small program the app starts and talks to over its pipes, one JSON
//! object a line. In: `{"do":"load","token":1,"id":"<video>"}`, then `play`, `pause`, `stop`,
//! `seek` (`"ms"`) for the same token, `volume` (`"level"`, 0 to 1), `warm` to start up early, and
//! `next` (`"id"`) for the song that probably follows. `{"do":"file","token":2,"path":..,"ms":0}` plays a
//! song in a file, with the same commands after it, and `singer` (`"level"`, 0 to 1, `"ready"`) says how
//! loud the singer is, answered with `{"singer":..}`: 1 while the voice is looked for, 2 when found. Out: `{"token":1,"state":..,
//! "playing":..,"position":..,"duration":..,"message":..}` with the fields that changed. It ends when
//! its input closes. Adapted from the YMusicV4 YouTube session, as the phone apps' library is.

use std::path::{Path, PathBuf};
use std::sync::{
    Arc, Mutex, PoisonError,
    atomic::{AtomicBool, Ordering},
};
use std::time::Duration;

use serde_json::{Value, json};
use tokio::io::{AsyncBufReadExt, AsyncWriteExt, BufReader};
use tokio::sync::mpsc::{self, UnboundedSender};
use tokio::task::JoinHandle;
use tokio::time::timeout;
use ym_common::http::HttpClients;
use ym_common::log::Logger;
use ym_engine::player::LoadRequest;
use ym_engine::{DiskCacheStore, DynamicEngine, EngineConfig, EngineError, HttpCache, MemoryCookieJar, MseAttachment};
use ym_mse::{LocalAv, MseHost};
use ym_settings::MemorySettings;

const ENGINE: &str = include_str!(concat!(env!("YMUSIC_V4_DIR"), "/scripts/engine.js"));
const PLAYER: &str = include_str!(concat!(env!("YMUSIC_V4_DIR"), "/scripts/player.js"));
/// The YMusic app version whose host protocols these crates serve.
const HOST_VERSION: i32 = 39;
const PATIENCE: Duration = Duration::from_secs(30);

type Result<T> = std::result::Result<T, EngineError>;
type Out = UnboundedSender<Value>;

struct Session {
    player: Arc<DynamicEngine>,
    main: Arc<DynamicEngine>,
    host: Arc<MseHost>,
    log: Logger,
    /// YouTube refused this session. The next song starts a new one, as YMusic does.
    refused: Arc<AtomicBool>,
}

impl Session {
    async fn boot(folder: &Path, volume: f32) -> Result<Self> {
        let log = if std::env::var_os("MUSYCA_LOG").is_some() {
            // For finding faults: what the engine does, on the error output.
            ym_mse::set_log_sink(|_, line| eprintln!("sound: {line}"));
            Logger::new(Arc::new(ym_common::log::StderrSink { min_level: ym_common::log::Level::Info }))
        } else {
            Logger::none()
        };
        let startup = |error: String| EngineError::site("R90001", error);
        std::fs::create_dir_all(folder).map_err(|error| startup(error.to_string()))?;
        let cache = DiskCacheStore::open(&folder.join("engine.db"), folder.join("blobs"), log.clone())
            .map_err(|error| startup(error.to_string()))?;
        let mut config = EngineConfig {
            app_version: HOST_VERSION,
            http: HttpClients::new().map_err(|error| startup(error.to_string()))?,
            logger: log.clone(),
            // A guest's cookies live as long as this program.
            cookies: Some(Arc::new(MemoryCookieJar::default())),
            settings: Some(Arc::new(MemorySettings::default())),
            remote_features: Some(Arc::new(|_| None)),
            cache: Some(cache),
            http_cache: Some(Arc::new(HttpCache::new(folder.join("http"), 32 * 1024 * 1024, log.clone()))),
            mse: None,
            main: None,
            media_proxy: None,
        };
        let main = Arc::new(DynamicEngine::create(ENGINE.to_owned(), config.clone()).await?);
        main.health_check().await?;
        let weak = main.runtime().downgrade();
        config.main = Some(Arc::new(move || weak.upgrade()));
        let host = Arc::new(MseHost::create().ok_or_else(|| startup("no audio host".into()))?);
        host.set_volume(volume);
        let (raw, vtable) = host.attach_pointers();
        config.mse = Some(MseAttachment { host: raw, vtable, owner: host.clone() });
        let player = Arc::new(DynamicEngine::create(PLAYER.to_owned(), config).await?);
        let session = Self { player, main, host, log, refused: Arc::default() };
        let init = async {
            session.player.health_check().await?;
            let weak = session.player.runtime().downgrade();
            ym_mse::set_event_sink(move |name| {
                if let Some(runtime) = weak.upgrade() {
                    runtime.fire_event(name);
                }
            });
            session.player.player_init(None, false, &session.log).await
        };
        match timeout(PATIENCE, init).await {
            Ok(Ok(_)) => Ok(session),
            Ok(Err(error)) => {
                session.close().await;
                Err(error)
            }
            Err(_) => {
                session.close().await;
                Err(EngineError::site("R90033", "player startup timed out"))
            }
        }
    }

    async fn close(self) {
        self.player.close().await;
        self.main.close().await;
    }

    async fn run(&self, command: &Value) -> Result<()> {
        match command["do"].as_str().unwrap_or_default() {
            "load" => {
                self.host.set_video_hidden(true);
                let id = command["id"].as_str().unwrap_or_default();
                self.player.player_load(&LoadRequest::audio(id), &self.log).await.map(|_| ())
            }
            "play" => self.player.player_play(&self.log).await,
            "pause" => self.player.player_pause(&self.log).await,
            "stop" => self.player.player_stop(&self.log).await,
            "seek" => self.player.player_seek(command["ms"].as_i64().unwrap_or(0), &self.log).await,
            _ => Ok(()),
        }
    }

    /// Reports the song `id` until the task is stopped.
    fn listen(&self, token: u64, id: String, out: Out) -> JoinHandle<()> {
        let engine = self.player.clone();
        let refused = self.refused.clone();
        tokio::spawn(async move {
            // The song before may still be letting go of the line: then it is "busy" for a moment.
            let mut tries = 0;
            let heard = loop {
                let (events, id, refused) = (out.clone(), id.clone(), refused.clone());
                let spoke = Arc::new(AtomicBool::new(false));
                let (seen, mut first, mut early) = (spoke.clone(), true, false);
                let heard = engine
                    .listen_player("listen/player/status", move |value| {
                        seen.store(true, Ordering::Relaxed);
                        if let Some(progress) = value.get("progress").filter(|it| it["videoId"].as_str() == Some(&id)) {
                            let at = progress.get("progress").or(progress.get("positionMs"));
                            // It moves, so that first word was about this song: one asked for ahead is ready at once.
                            if at.and_then(Value::as_f64).is_some_and(|at| at > 0.) && std::mem::take(&mut early) {
                                let _ = events.send(json!({"token": token, "state": "ready", "playing": true}));
                            }
                            let _ = events.send(json!({
                                "token": token,
                                "position": at,
                                "duration": progress.get("duration").or(progress.get("durationMs")),
                            }));
                        }
                        if let Some(state) = value.get("state") {
                            // The last song's farewell arrives after the next one has started loading, and
                            // the first word can still be how that song was doing.
                            if std::mem::take(&mut first) && matches!(state["newState"].as_str(), Some("ready" | "ended")) {
                                early = state["newState"] == "ready" && state["playWhenReady"] != false;
                                return;
                            }
                            early = false;
                            if state["videoId"].as_str().is_some_and(|it| !it.is_empty() && it != id) {
                                return;
                            }
                            let _ = events.send(json!({
                                "token": token, "state": state["newState"], "playing": state["playWhenReady"],
                                "code": state["code"], "message": state["userMessage"],
                            }));
                        }
                        if value["poRejected"] == true {
                            refused.store(true, Ordering::Relaxed);
                            let _ = events.send(
                                json!({"token": token, "state": "error", "message": "YouTube declined this stream."}),
                            );
                        }
                    })
                    .await;
                if heard.is_ok() || spoke.load(Ordering::Relaxed) || tries == 60 {
                    break heard;
                }
                tries += 1;
                tokio::time::sleep(Duration::from_millis(25)).await;
            };
            if heard.is_err() {
                let _ = out.send(json!({"token": token, "state": "error", "code": "R20018"}));
            }
        })
    }
}

/// A song in a file.
struct Own {
    token: u64,
    player: Arc<Mutex<LocalAv>>,
    watch: JoinHandle<()>,
}

impl Own {
    fn open(token: u64, command: &Value, volume: f32, out: Out) -> std::result::Result<Self, String> {
        let mut player = LocalAv::create().ok_or("no audio player")?;
        player.set_video_enabled(false);
        player.open(Path::new(command["path"].as_str().unwrap_or_default()))?;
        player.set_volume(volume.into());
        let at = command["ms"].as_f64().unwrap_or(0.) / 1000.;
        if at > 0. {
            player.seek(at);
        }
        player.play();
        let duration = player.duration() * 1000.;
        let _ = out.send(json!({"token": token, "state": "ready", "playing": true, "position": at * 1000., "duration": duration}));
        let player = Arc::new(Mutex::new(player));
        let playing = player.clone();
        let watch = tokio::spawn(async move {
            let mut told = -1.;
            loop {
                tokio::time::sleep(Duration::from_millis(80)).await;
                let (over, position) = {
                    let mut player = playing.lock().unwrap_or_else(PoisonError::into_inner);
                    player.step();
                    (player.ended(), player.position() * 1000.)
                };
                // Paused, there is nothing to tell.
                if position != told && out.send(json!({"token": token, "position": position, "duration": duration})).is_err() {
                    return;
                }
                told = position;
                if over {
                    let _ = out.send(json!({"token": token, "state": "ended", "playing": false}));
                    return;
                }
            }
        });
        Ok(Self { token, player, watch })
    }

    fn run(&self, command: &Value) {
        let mut player = self.player.lock().unwrap_or_else(PoisonError::into_inner);
        match command["do"].as_str().unwrap_or_default() {
            "play" => player.play(),
            "pause" => player.pause(),
            "seek" => player.seek(command["ms"].as_f64().unwrap_or(0.) / 1000.),
            _ => {}
        }
    }
}

impl Drop for Own {
    fn drop(&mut self) {
        self.watch.abort();
    }
}

fn failure(token: u64, error: EngineError) -> Value {
    let message = error.details.and_then(|details| details.user_message);
    json!({"token": token, "state": "error", "code": error.code, "message": message})
}

async fn serve(folder: PathBuf, out: Out) {
    let mut lines = BufReader::new(tokio::io::stdin()).lines();
    let mut session: Option<Session> = None;
    let mut listener: Option<JoinHandle<()>> = None;
    let mut current = 0;
    let mut volume = 1.;
    let mut own: Option<Own> = None;
    let mut looking: Option<JoinHandle<()>> = None;
    while let Ok(Some(line)) = lines.next_line().await {
        let Ok(command) = serde_json::from_str::<Value>(&line) else { continue };
        if command["do"] == "volume" {
            volume = command["level"].as_f64().unwrap_or(1.).clamp(0., 1.) as f32;
            if let Some(session) = &session {
                session.host.set_volume(volume);
            }
            if let Some(own) = &own {
                own.player.lock().unwrap_or_else(PoisonError::into_inner).set_volume(volume.into());
            }
            continue;
        }
        if command["do"] == "singer" {
            let (level, ready) = (command["level"].as_f64().unwrap_or(1.) as f32, command["ready"] == true);
            ym_mse::set_singer(level, ready);
            if let Some(old) = looking.take() {
                old.abort();
            }
            if ready || level < 1. {
                let out = out.clone();
                looking = Some(tokio::spawn(async move {
                    let mut told = None;
                    loop {
                        let state = ym_mse::singer_state();
                        if told != Some(state) && out.send(json!({"singer": state})).is_err() {
                            return;
                        }
                        told = Some(state);
                        tokio::time::sleep(Duration::from_millis(250)).await;
                    }
                }));
            }
            continue;
        }
        if command["do"] == "warm" {
            // Someone is looking for a song. Being ready before they choose saves them the start-up.
            if session.is_none() {
                session = Session::boot(&folder, volume).await.ok();
            }
            continue;
        }
        if command["do"] == "next" {
            // YouTube makes a guest wait before it sends many songs, counted from when they were asked
            // for. Asking while another song plays puts that wait where nobody hears it.
            if let (Some(session), Some(id)) = (&session, command["id"].as_str()) {
                let (player, log, id) = (session.player.clone(), session.log.clone(), id.to_owned());
                tokio::spawn(async move {
                    let _ = timeout(PATIENCE, player.player_preload(&id, &log)).await;
                });
            }
            continue;
        }
        let token = command["token"].as_u64().unwrap_or(0);
        if command["do"] == "file" {
            current = token;
            own = None;
            match Own::open(token, &command, volume, out.clone()) {
                Ok(opened) => own = Some(opened),
                Err(message) => {
                    let _ = out.send(json!({"token": token, "state": "error", "code": "file", "message": message}));
                }
            }
            continue;
        }
        if own.as_ref().is_some_and(|own| own.token == token) {
            if command["do"] == "stop" {
                own = None;
            } else if let Some(own) = &own {
                own.run(&command);
            }
            continue;
        }
        let loading = command["do"] == "load";
        if loading {
            own = None;
        }
        if loading {
            if let Some(old) = listener.take() {
                old.abort();
            }
            current = token;
            if session.as_ref().is_some_and(|session| session.refused.load(Ordering::Relaxed))
                && let Some(old) = session.take()
            {
                old.close().await;
            }
            if session.is_none() {
                match Session::boot(&folder, volume).await {
                    Ok(booted) => session = Some(booted),
                    Err(error) => {
                        let _ = out.send(failure(token, error));
                        continue;
                    }
                }
            }
            if let Some(session) = &session {
                listener = Some(session.listen(token, command["id"].as_str().unwrap_or_default().to_owned(), out.clone()));
            }
        } else if token != current {
            continue;
        }
        let Some(running) = &session else { continue };
        let result = timeout(PATIENCE, running.run(&command))
            .await
            .unwrap_or_else(|_| Err(EngineError::site("R90033", "command timed out")));
        if (command["do"] == "stop" || result.is_err())
            && let Some(old) = listener.take()
        {
            old.abort();
        }
        if let Err(error) = result {
            let _ = out.send(failure(token, error));
            // A fresh engine for the next song.
            if let Some(broken) = session.take() {
                broken.close().await;
            }
        }
    }
    if let Some(session) = session {
        let _ = timeout(Duration::from_secs(2), session.close()).await;
    }
}

fn main() {
    let folder = std::env::args_os().nth(1).map(PathBuf::from).unwrap_or_else(|| std::env::temp_dir().join("musyca-core"));
    // Beside this program, or where the app says it is
    let model = std::env::args_os().nth(2).map(PathBuf::from).or_else(|| Some(std::env::current_exe().ok()?.with_file_name("sing.bin")));
    if let Some(model) = model.filter(|it| it.is_file()) {
        ym_mse::singer_model(&model);
    }
    let runtime = tokio::runtime::Builder::new_multi_thread()
        .worker_threads(2)
        .max_blocking_threads(6)
        .enable_all()
        .build()
        .expect("a thread pool");
    runtime.block_on(async {
        let (out, mut events) = mpsc::unbounded_channel::<Value>();
        let writer = tokio::spawn(async move {
            let mut stdout = tokio::io::stdout();
            while let Some(event) = events.recv().await {
                if stdout.write_all(format!("{event}\n").as_bytes()).await.is_err() || stdout.flush().await.is_err() {
                    break;
                }
            }
        });
        serve(folder, out).await;
        writer.abort();
    });
    runtime.shutdown_timeout(Duration::from_secs(1));
}
