// Adapted from the YMusicV4 YouTube session and playback controller for the phone apps.
use serde_json::{Value, json};
use std::ffi::{CStr, CString, c_char};
use std::path::{Path, PathBuf};
use std::sync::{
    Arc, Mutex, OnceLock, Weak,
    atomic::{AtomicBool, Ordering},
};
use std::time::Duration;
use tokio::sync::mpsc::{self, UnboundedSender};
use tokio::time::timeout;
use ym_common::{http::HttpClients, log::Logger};
use ym_engine::{
    DiskCacheStore, DynamicEngine, EngineConfig, EngineError, HttpCache, MemoryCookieJar,
    MseAttachment, player::LoadRequest,
};
use ym_mse::MseHost;
use ym_settings::MemorySettings;

type Callback = extern "C" fn(u64, *const c_char);
type Result<T> = std::result::Result<T, EngineError>;
enum Command {
    Load(String),
    Next(String),
    Play,
    Pause,
    Stop,
    Seek(i64),
}
/// What is playing now. Android pulls its sound from here.
static AUDIO: Mutex<Option<(u64, Weak<MseHost>)>> = Mutex::new(None);
static TX: OnceLock<UnboundedSender<(u64, Command)>> = OnceLock::new();
fn emit(callback: Callback, token: u64, event: Value) {
    if let Ok(s) = CString::new(event.to_string()) {
        callback(token, s.as_ptr());
    }
}

struct Session {
    player: Arc<DynamicEngine>,
    main: Arc<DynamicEngine>,
    host: Arc<MseHost>,
    log: Logger,
    /// YouTube refused this session. The next song starts a new one, as YMusic does.
    refused: Arc<AtomicBool>,
}

impl Session {
    async fn boot(folder: &Path) -> Result<Self> {
        let log = if cfg!(target_abi = "sim") && std::env::var_os("YM_DIAGNOSTIC").is_some() {
            ym_mse::set_log_sink(|_, m| eprintln!("Audio: {m}"));
            Logger::new(Arc::new(ym_common::log::StderrSink {
                min_level: ym_common::log::Level::Info,
            }))
        } else {
            Logger::none()
        };
        let startup = |e: String| EngineError::site("R90001", e);
        std::fs::create_dir_all(folder).map_err(|e| startup(e.to_string()))?;
        let cache =
            DiskCacheStore::open(&folder.join("engine.db"), folder.join("blobs"), log.clone())
                .map_err(|e| startup(e.to_string()))?;
        let mut config = EngineConfig {
            app_version: 39,
            http: HttpClients::new().map_err(|e| startup(e.to_string()))?,
            logger: log.clone(),
            cookies: Some(Arc::new(MemoryCookieJar::default())),
            settings: Some(Arc::new(MemorySettings::default())),
            remote_features: Some(Arc::new(|_| None)),
            cache: Some(cache),
            http_cache: Some(Arc::new(HttpCache::new(
                folder.join("http"),
                32 * 1024 * 1024,
                log.clone(),
            ))),
            mse: None,
            main: None,
            media_proxy: None,
        };
        let main = Arc::new(
            DynamicEngine::create(
                include_str!(concat!(env!("YMUSIC_V4_DIR"), "/scripts/engine.js")).to_owned(),
                config.clone(),
            )
            .await?,
        );
        main.health_check().await?;
        let weak = main.runtime().downgrade();
        config.main = Some(Arc::new(move || weak.upgrade()));
        let host = Arc::new(MseHost::create().ok_or_else(|| startup("Audio host".into()))?);
        if cfg!(target_abi = "sim") && std::env::var_os("YM_DIAGNOSTIC").is_some() {
            host.set_volume(0.0);
        }
        let (raw, vtable) = host.attach_pointers();
        #[cfg(target_os = "android")]
        output::attach(raw as *mut _);
        config.mse = Some(MseAttachment {
            host: raw,
            vtable,
            owner: host.clone(),
        });
        let player = Arc::new(
            DynamicEngine::create(include_str!(concat!(env!("YMUSIC_V4_DIR"), "/scripts/player.js")).to_owned(), config)
                .await?,
        );
        let session = Self {
            player,
            main,
            host,
            log,
            refused: Arc::default(),
        };
        let init = async {
            session.player.health_check().await?;
            let weak = session.player.runtime().downgrade();
            ym_mse::set_event_sink(move |name| {
                if let Some(rt) = weak.upgrade() {
                    rt.fire_event(name);
                }
            });
            session.player.player_init(None, false, &session.log).await
        };
        let result = timeout(Duration::from_secs(30), init)
            .await
            .unwrap_or_else(|_| Err(EngineError::site("R90033", "Player startup timed out")));
        if let Err(err) = result {
            session.close().await;
            return Err(err);
        }
        Ok(session)
    }

    async fn close(self) {
        self.player.close().await;
        self.main.close().await;
    }

    async fn command(&self, cmd: Command) -> Result<()> {
        match cmd {
            Command::Load(id) => {
                self.host.set_video_hidden(true);
                self.player
                    .player_load(&LoadRequest::audio(&id), &self.log)
                    .await
                    .map(|_| ())
            }
            Command::Next(id) => {
                let (player, log) = (self.player.clone(), self.log.clone());
                tokio::spawn(async move {
                    let _ = timeout(Duration::from_secs(30), player.player_preload(&id, &log)).await;
                });
                Ok(())
            }
            Command::Play => self.player.player_play(&self.log).await,
            Command::Pause => self.player.player_pause(&self.log).await,
            Command::Seek(ms) => self.player.player_seek(ms, &self.log).await,
            Command::Stop => self.player.player_stop(&self.log).await,
        }
    }

    fn listen(&self, token: u64, cb: Callback, id: String) -> tokio::task::JoinHandle<()> {
        let engine = self.player.clone();
        let host = self.host.clone();
        let refused = self.refused.clone();
        tokio::spawn(async move {
            // The song before may still be letting go of the line: then it is "busy" for a moment.
            let mut tries = 0;
            let result = loop {
                let (id, host, refused) = (id.clone(), host.clone(), refused.clone());
                let heard = Arc::new(AtomicBool::new(false));
                let (seen, mut first, mut early) = (heard.clone(), true, false);
                let result=engine.listen_player("listen/player/status",move |v| {
                    seen.store(true, Ordering::Relaxed);
                    let progress=v.get("progress").filter(|p| p["videoId"].as_str()==Some(&id));
                    if let Some(p)=progress {
                        // It moves, so that first word was about this song: one asked for ahead is ready at once.
                        let at = p.get("progress").or(p.get("positionMs")).and_then(Value::as_f64);
                        if at.is_some_and(|at| at > 0.0) && std::mem::take(&mut early) {
                            emit(cb,token,json!({"state":"ready","playing":true}));
                        }
                        emit(cb,token,json!({"position":p.get("progress").or(p.get("positionMs")),
                            "duration":p.get("duration").or(p.get("durationMs")),"samples":host.samples_played()}));
                    }
                    if let Some(state)=v.get("state") {
                        // The first word can still be how the last song was doing.
                        if std::mem::take(&mut first) && matches!(state["newState"].as_str(), Some("ready" | "ended")) {
                            early = state["newState"] == "ready" && state["playWhenReady"] != false;
                            return;
                        }
                        early = false;
                        if state.get("videoId").and_then(Value::as_str).is_some_and(|s|!s.is_empty() && s!=id){return;}
                        emit(cb,token,json!({"state":state["newState"],"playing":state["playWhenReady"],
                            "code":state["code"],"message":state["userMessage"]}));
                    }
                    if v["poRejected"]==true {
                        refused.store(true, Ordering::Relaxed);
                        emit(cb,token,json!({"state":"error","message":"YouTube declined this stream."}));
                    }
                }).await;
                if result.is_ok() || heard.load(Ordering::Relaxed) || tries == 60 {
                    break result;
                }
                tries += 1;
                tokio::time::sleep(Duration::from_millis(25)).await;
            };
            if result.is_err() {
                emit(cb, token, json!({"state":"error","code":"R20018"}));
            }
        })
    }
}

fn failed(cb: Callback, token: u64, e: EngineError) {
    #[cfg(target_abi = "sim")]
    eprintln!("YMusic error {} {}", e.code, e.message);
    emit(
        cb,
        token,
        json!({"state":"error","code":e.code,"message":e.details.and_then(|d|d.user_message)}),
    );
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn ym_open(cache: *const c_char, cb: Callback) {
    if cache.is_null() {
        return;
    }
    let folder = PathBuf::from(unsafe { CStr::from_ptr(cache) }.to_string_lossy().as_ref());
    TX.get_or_init(|| {
        let (tx, mut rx) = mpsc::unbounded_channel::<(u64, Command)>();
        std::thread::spawn(move || {
            let Ok(rt) = tokio::runtime::Builder::new_multi_thread()
                .worker_threads(2)
                .max_blocking_threads(6)
                .enable_all()
                .build()
            else {
                return;
            };
            rt.block_on(async move {
                let mut session: Option<Session> = None;
                let mut listener: Option<tokio::task::JoinHandle<()>> = None;
                let mut current = 0;
                while let Some((token, cmd)) = rx.recv().await {
                    if let Command::Next(id) = &cmd {
                        // Someone is looking for a song: being ready saves them the start-up.
                        if session.is_none() {
                            session = Session::boot(&folder).await.ok();
                        }
                        if let Some(s) = session.as_ref().filter(|_| !id.is_empty()) {
                            let _ = s.command(cmd).await;
                        }
                        continue;
                    }
                    if let Command::Load(id) = &cmd {
                        if let Some(old) = listener.take() {
                            old.abort();
                        }
                        current = token;
                        *AUDIO.lock().unwrap() = None;
                        if session.as_ref().is_some_and(|s| s.refused.load(Ordering::Relaxed))
                            && let Some(old) = session.take()
                        {
                            old.close().await;
                        }
                        if session.is_none() {
                            match Session::boot(&folder).await {
                                Ok(s) => session = Some(s),
                                Err(e) => {
                                    failed(cb, token, e);
                                    continue;
                                }
                            }
                        }
                        if let Some(s) = &session {
                            listener = Some(s.listen(token, cb, id.clone()));
                        }
                    } else if token != current {
                        continue;
                    }
                    if let Some(s) = &session {
                        let stop = matches!(cmd, Command::Stop);
                        let loading = matches!(cmd, Command::Load(_));
                        let result = timeout(Duration::from_secs(30), s.command(cmd))
                            .await
                            .unwrap_or_else(|_| {
                                Err(EngineError::site("R90033", "Command timeout"))
                            });
                        if loading && result.is_ok() {
                            *AUDIO.lock().unwrap() = Some((token, Arc::downgrade(&s.host)));
                        }
                        if stop || result.is_err() {
                            *AUDIO.lock().unwrap() = None;
                            if let Some(old) = listener.take() {
                                old.abort();
                            }
                        }
                        if let Err(e) = result {
                            failed(cb, token, e);
                            if let Some(s) = session.take() {
                                s.close().await;
                            }
                        }
                    }
                }
            })
        });
        tx
    });
}
fn send(token: u64, command: Command) {
    if let Some(tx) = TX.get() {
        let _ = tx.send((token, command));
    }
}
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ym_load(token: u64, id: *const c_char) {
    if id.is_null() {
        return;
    }
    let id = unsafe { CStr::from_ptr(id) }.to_string_lossy().into_owned();
    send(token, Command::Load(id));
}
/// The song that probably follows; none only starts the engine. YouTube makes a guest wait before it
/// sends many songs, counted from when they were asked for. Asking while another song plays puts that
/// wait where nobody hears it.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ym_next(id: *const c_char) {
    let id = if id.is_null() { String::new() } else { unsafe { CStr::from_ptr(id) }.to_string_lossy().into_owned() };
    send(0, Command::Next(id));
}
#[unsafe(no_mangle)]
pub extern "C" fn ym_play(token: u64) {
    send(token, Command::Play)
}
#[unsafe(no_mangle)]
pub extern "C" fn ym_pause(token: u64) {
    send(token, Command::Pause)
}
#[unsafe(no_mangle)]
pub extern "C" fn ym_stop(token: u64) {
    send(token, Command::Stop)
}
#[unsafe(no_mangle)]
pub extern "C" fn ym_seek(token: u64, ms: i64) {
    send(token, Command::Seek(ms))
}

/// Android has no audio output in C, so the app pulls the samples and says how far they were heard.
#[cfg(target_os = "android")]
mod output {
    use super::{AUDIO, Arc, MseHost};
    use std::ffi::c_void;

    unsafe extern "C" {
        fn mse_host_dac_attach(host: *mut c_void, attached: i32);
        fn mse_host_dac_poll(host: *mut c_void, data: *mut u8, size: i32, wait: i32, state: *mut i32) -> i32;
        fn mse_host_dac_report(host: *mut c_void, generation: i32, pos: i64, total: i64, pending: i32, buffer: i64);
    }

    pub fn attach(host: *mut c_void) {
        // SAFETY: the pointer comes from a live MseHost that its caller holds.
        unsafe { mse_host_dac_attach(host, 1) }
    }

    fn live(token: u64) -> Option<Arc<MseHost>> {
        AUDIO.lock().ok()?.as_ref().filter(|(t, _)| *t == token)?.1.upgrade()
    }

    /// # Safety
    /// `data` holds `len` bytes and `state` five numbers.
    #[unsafe(no_mangle)]
    pub unsafe extern "C" fn ym_poll(token: u64, data: *mut u8, len: i32, state: *mut i32) -> i32 {
        let Some(host) = live(token) else { return -1 };
        // SAFETY: the local Arc keeps the host alive, and the caller vouches for the buffers.
        unsafe { mse_host_dac_poll(host.attach_pointers().0 as *mut _, data, len, 25, state) }
    }

    #[unsafe(no_mangle)]
    pub extern "C" fn ym_report(token: u64, generation: i32, pos: i64, total: i64, pending: i32, buffer: i64) {
        if let Some(host) = live(token) {
            // SAFETY: the local Arc keeps the host alive for the call.
            unsafe { mse_host_dac_report(host.attach_pointers().0 as *mut _, generation, pos, total, pending, buffer) }
        }
    }
}
