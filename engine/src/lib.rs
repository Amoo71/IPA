//! LiteSpot playback engine.
//!
//! A librespot Spotify Connect device that LiteSpot controls *directly* (no Web API round
//! trips): load a context, play/pause, skip, seek, shuffle, repeat, queue. Decoded PCM is
//! handed to iOS through a small ring buffer that AVAudioEngine pulls from (`ls_render`).
use std::{
    collections::VecDeque,
    ffi::{c_char, CStr, CString},
    path::PathBuf,
    sync::{
        atomic::{AtomicBool, AtomicI32, AtomicU64, Ordering},
        Condvar, LazyLock, Mutex, OnceLock,
    },
    time::{Duration, Instant},
};

use librespot_connect::{
    ConnectConfig, LoadContextOptions, LoadRequest, LoadRequestOptions, Options, PlayingTrack, Spirc,
};
use librespot_core::{
    authentication::Credentials,
    cache::Cache,
    config::{DeviceType, SessionConfig},
    session::Session,
    Error, SpotifyUri,
};
use librespot_playback::{
    audio_backend::{Sink, SinkError, SinkResult},
    config::{Bitrate, PlayerConfig},
    convert::Converter,
    decoder::AudioPacket,
    mixer::{self, MixerConfig},
    player::{Player, PlayerEvent},
};
use serde_json::json;

const KEYMASTER_CLIENT_ID: &str = "65b708073fc0480ea92a077233ca87bd";

/// 0 idle, 1 connecting, 2 ready, 3 error
static STATUS: AtomicI32 = AtomicI32::new(0);
static GENERATION: AtomicU64 = AtomicU64::new(0);
static LAST_ERROR: Mutex<String> = Mutex::new(String::new());
static SPIRC: Mutex<Option<Spirc>> = Mutex::new(None);
static DEVICE_ID: Mutex<String> = Mutex::new(String::new());
static CALLBACK: Mutex<Option<EventCallback>> = Mutex::new(None);
static RUNTIME: OnceLock<tokio::runtime::Runtime> = OnceLock::new();
static SHUFFLE: AtomicBool = AtomicBool::new(false);
static REPEAT: AtomicI32 = AtomicI32::new(0);
/// Set by iOS while AVAudioEngine is actually pulling samples.
static OUTPUT_RUNNING: AtomicBool = AtomicBool::new(false);
/// Audio-key refusals seen in the log ("error audio key 0 1") and when the last one happened.
static KEY_ERRORS: AtomicU64 = AtomicU64::new(0);
static KEY_ERROR_AT: AtomicU64 = AtomicU64::new(0);

fn now_ms() -> u64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_millis() as u64)
        .unwrap_or(0)
}

/// Event kinds (value = position in ms unless noted, json = optional payload):
///  0 ready {device_id, username}      1 playing        2 paused       3 stopped
///  4 end of track                     5 loading        6 unavailable  7 position/seek
///  8 volume (value 0..65535)          9 error          10 session lost
/// 11 audio output start              12 audio output stop
/// 13 track changed {uri,name,artists,album,cover,duration_ms}
/// 14 shuffle (value 0/1)             15 repeat (value 0 off, 1 context, 2 track)
/// 16 Spotify refused the audio key (value = number of refusals)
pub type EventCallback = extern "C" fn(kind: i32, value: u32, json: *const c_char);

fn emit(kind: i32, value: u32) {
    emit_json(kind, value, None);
}

fn emit_json(kind: i32, value: u32, payload: Option<String>) {
    if let Some(cb) = *CALLBACK.lock().unwrap() {
        match payload.and_then(|p| CString::new(p).ok()) {
            Some(c) => cb(kind, value, c.as_ptr()),
            None => cb(kind, value, std::ptr::null()),
        }
    }
}

fn set_error(msg: String) {
    *LAST_ERROR.lock().unwrap() = msg;
    STATUS.store(3, Ordering::SeqCst);
    emit(9, 0);
}

fn runtime() -> &'static tokio::runtime::Runtime {
    RUNTIME.get_or_init(|| {
        tokio::runtime::Builder::new_multi_thread()
            .worker_threads(2)
            .thread_name("litespot-engine")
            .enable_all()
            .build()
            .expect("tokio runtime")
    })
}

unsafe fn cstr(p: *const c_char) -> String {
    if p.is_null() {
        String::new()
    } else {
        CStr::from_ptr(p).to_string_lossy().into_owned()
    }
}

fn to_c(s: String) -> *mut c_char {
    CString::new(s.replace('\0', "")).map(|c| c.into_raw()).unwrap_or(std::ptr::null_mut())
}

// MARK: - Log capture (last 800 lines, viewable/shareable in the app)

static LOG: LazyLock<Mutex<VecDeque<String>>> = LazyLock::new(|| Mutex::new(VecDeque::with_capacity(800)));

fn push_log(line: String) {
    let mut q = LOG.lock().unwrap();
    if q.len() >= 800 {
        q.pop_front();
    }
    q.push_back(line);
}

fn clock() -> String {
    let t = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_millis())
        .unwrap_or(0);
    let s = (t / 1000) % 86_400;
    format!("{:02}:{:02}:{:02}.{:03}", s / 3600, (s / 60) % 60, s % 60, t % 1000)
}

struct RingLogger;

impl log::Log for RingLogger {
    fn enabled(&self, m: &log::Metadata) -> bool {
        let t = m.target();
        if t.starts_with("litespot") {
            return true;
        }
        if t.starts_with("symphonia") {
            return m.level() <= log::Level::Error; // the MP3 demuxer floods the log otherwise
        }
        if t.starts_with("librespot") {
            // trace is far too chatty; debug is useful for load/playback problems
            return m.level() <= log::Level::Debug;
        }
        m.level() <= log::Level::Warn
    }
    fn log(&self, r: &log::Record) {
        if r.target().starts_with("librespot_core::audio_key") && format!("{}", r.args()).starts_with("error audio key") {
            KEY_ERRORS.fetch_add(1, Ordering::Relaxed);
            KEY_ERROR_AT.store(now_ms(), Ordering::Relaxed);
        }
        if self.enabled(r.metadata()) {
            push_log(format!("{} {:<5} {}: {}", clock(), r.level(), r.target(), r.args()));
        }
    }
    fn flush(&self) {}
}

fn init_logging() {
    static ONCE: OnceLock<()> = OnceLock::new();
    ONCE.get_or_init(|| {
        let _ = log::set_logger(&RingLogger);
        log::set_max_level(log::LevelFilter::Debug);
    });
}

// MARK: - Audio bridge: librespot writes PCM here, iOS (AVAudioEngine) pulls it via ls_render.

/// ~0.4 s of 44.1 kHz stereo: small enough that pause/skip feel instant.
const RING_MAX: usize = 44_100 * 2 * 4 / 10;
const SAMPLES_PER_MS: f64 = 44.1 * 2.0;

struct Ring {
    buf: Mutex<VecDeque<f32>>,
    cv: Condvar,
}

static RING: LazyLock<Ring> = LazyLock::new(|| Ring {
    buf: Mutex::new(VecDeque::with_capacity(RING_MAX + 8192)),
    cv: Condvar::new(),
});

struct BridgeSink;

impl Sink for BridgeSink {
    fn start(&mut self) -> SinkResult<()> {
        log::debug!(target: "litespot", "sink start");
        emit(11, 0);
        Ok(())
    }

    fn stop(&mut self) -> SinkResult<()> {
        log::debug!(target: "litespot", "sink stop");
        RING.buf.lock().unwrap().clear();
        RING.cv.notify_all();
        emit(12, 0);
        Ok(())
    }

    fn write(&mut self, packet: AudioPacket, converter: &mut Converter) -> SinkResult<()> {
        let samples = packet.samples().map_err(|e| SinkError::OnWrite(e.to_string()))?;
        let data = converter.f64_to_f32(samples);
        let mut i = 0;
        let mut waited_without_output = Duration::ZERO;
        while i < data.len() {
            let mut q = RING.buf.lock().unwrap();
            while q.len() >= RING_MAX {
                let t0 = Instant::now();
                q = RING.cv.wait_timeout(q, Duration::from_millis(50)).unwrap().0;
                if !OUTPUT_RUNNING.load(Ordering::Relaxed) {
                    waited_without_output += t0.elapsed();
                    // iOS isn't pulling audio. Never fast-forward through the song: drop at
                    // real-time pace only, so position/skips stay correct, and log it.
                    if waited_without_output > Duration::from_secs(2) {
                        let n = ((t0.elapsed().as_secs_f64() * 1000.0) * SAMPLES_PER_MS) as usize;
                        let n = n.min(q.len()) & !1;
                        q.drain(..n);
                        if waited_without_output.as_millis() % 5000 < 60 {
                            log::warn!(target: "litespot", "audio output not running – dropping samples");
                        }
                    }
                }
            }
            let n = (RING_MAX - q.len()).min(data.len() - i);
            q.extend(&data[i..i + n]);
            i += n;
        }
        Ok(())
    }
}

/// Called from the real-time audio thread. Fills `frames` frames of non-interleaved stereo float.
#[no_mangle]
pub unsafe extern "C" fn ls_render(left: *mut f32, right: *mut f32, frames: u32) -> u32 {
    let frames = frames as usize;
    if left.is_null() || right.is_null() {
        return 0;
    }
    let l = std::slice::from_raw_parts_mut(left, frames);
    let r = std::slice::from_raw_parts_mut(right, frames);
    let mut filled = 0;
    if let Ok(mut q) = RING.buf.try_lock() {
        while filled < frames && q.len() >= 2 {
            l[filled] = q.pop_front().unwrap_or(0.0);
            r[filled] = q.pop_front().unwrap_or(0.0);
            filled += 1;
        }
        drop(q);
        RING.cv.notify_one();
    }
    for i in filled..frames {
        l[i] = 0.0;
        r[i] = 0.0;
    }
    filled as u32
}

#[no_mangle]
pub extern "C" fn ls_set_output_running(running: bool) {
    OUTPUT_RUNNING.store(running, Ordering::Relaxed);
    RING.cv.notify_all();
}

/// Pushes a short sine tone into the bridge (to test the iOS audio path on its own).
#[no_mangle]
pub extern "C" fn ls_test_tone() {
    let mut q = RING.buf.lock().unwrap();
    q.clear();
    let n = 44_100 * 6 / 10; // 0.6 s fits into the ring
    for k in 0..n {
        let t = k as f32 / 44_100.0;
        let env = (1.0 - (k as f32 / n as f32)).min(k as f32 / 2000.0).min(1.0);
        let v = (t * 440.0 * std::f32::consts::TAU).sin() * 0.25 * env;
        q.push_back(v);
        q.push_back(v);
    }
    log::info!(target: "litespot", "test tone queued");
}

// MARK: - Engine

fn stable_device_id(dir: &PathBuf) -> String {
    let path = dir.join("device_id");
    if let Ok(s) = std::fs::read_to_string(&path) {
        let s = s.trim().to_string();
        if s.len() == 40 {
            return s;
        }
    }
    let seed = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_nanos())
        .unwrap_or(0);
    let mut x = seed ^ 0x9E37_79B9_7F4A_7C15_F39C_C060_5CED_C834u128;
    let mut id = String::new();
    while id.len() < 40 {
        x ^= x << 13;
        x ^= x >> 7;
        x ^= x << 17;
        id.push_str(&format!("{:08x}", (x as u64) & 0xffff_ffff));
    }
    id.truncate(40);
    let _ = std::fs::write(&path, &id);
    id
}

fn track_json(item: &librespot_metadata::audio::AudioItem) -> String {
    use librespot_metadata::audio::UniqueFields;
    let (artists, album): (Vec<String>, String) = match &item.unique_fields {
        UniqueFields::Track { artists, album, .. } => (artists.0.iter().map(|a| a.name.clone()).collect(), album.clone()),
        UniqueFields::Episode { show_name, .. } => (vec![show_name.clone()], show_name.clone()),
        UniqueFields::Local { artists, album, .. } => {
            (artists.clone().into_iter().collect(), album.clone().unwrap_or_default())
        }
    };
    let cover = item
        .covers
        .iter()
        .max_by_key(|c| c.width)
        .map(|c| c.url.clone())
        .unwrap_or_default();
    json!({
        "uri": item.uri,
        "name": item.name,
        "artists": artists,
        "album": album,
        "cover": cover,
        "duration_ms": item.duration_ms,
    })
    .to_string()
}

async fn run(dir: PathBuf, name: String, token: String, bitrate: i32, gen: u64) -> Result<(), Error> {
    let files = dir.join("audio");
    // Audio cache (max 1 GB): replays come from flash instead of the network.
    let cache = Cache::new(Some(&dir), Some(&dir), Some(&files), Some(1 << 30))?;

    let mut session_config = SessionConfig::default();
    session_config.client_id = KEYMASTER_CLIENT_ID.to_string();
    session_config.device_id = stable_device_id(&dir);
    *DEVICE_ID.lock().unwrap() = session_config.device_id.clone();

    // Step 1 – only right after a login: trade the OAuth token for reusable credentials
    // (same flow as librespot's get_creds example).
    if !token.is_empty() {
        log::info!(target: "litespot", "exchanging login token for stored credentials");
        let tmp = Session::new(session_config.clone(), Some(cache.clone()));
        tmp.connect(Credentials::with_access_token(token), true).await?;
        log::info!(target: "litespot", "logged in as {}", tmp.username());
        tmp.shutdown();
    }

    // Step 2 – the Connect device always runs on the stored credentials.
    let credentials = cache
        .credentials()
        .ok_or_else(|| Error::unauthenticated("Nicht angemeldet – bitte neu anmelden."))?;

    let session = Session::new(session_config, Some(cache));

    let mut player_config = PlayerConfig::default();
    player_config.bitrate = match bitrate {
        96 => Bitrate::Bitrate96,
        160 => Bitrate::Bitrate160,
        _ => Bitrate::Bitrate320,
    };
    player_config.gapless = true;

    let mixer_fn = mixer::find(None).ok_or_else(|| Error::unavailable("kein Mixer"))?;
    let mixer = mixer_fn(MixerConfig::default())?;

    let player = Player::new(player_config, session.clone(), mixer.get_soft_volume(), || {
        Box::new(BridgeSink) as Box<dyn Sink>
    });
    let mut events = player.get_player_event_channel();

    let connect_config = ConnectConfig {
        name,
        device_type: DeviceType::Smartphone,
        initial_volume: u16::MAX,
        ..Default::default()
    };

    log::info!(target: "litespot", "connecting Spotify Connect device");
    let (spirc, task) = Spirc::new(connect_config, session.clone(), credentials, player, mixer).await?;
    if GENERATION.load(Ordering::SeqCst) != gen {
        let _ = spirc.shutdown();
        return Ok(());
    }
    let _ = spirc.activate();
    *SPIRC.lock().unwrap() = Some(spirc);
    STATUS.store(2, Ordering::SeqCst);
    log::info!(target: "litespot", "ready as {}", session.username());
    emit_json(
        0,
        0,
        Some(json!({ "device_id": session.device_id(), "username": session.username() }).to_string()),
    );

    tokio::spawn(async move {
        while let Some(ev) = events.recv().await {
            match ev {
                PlayerEvent::Playing { position_ms, .. } => {
                    KEY_ERROR_AT.store(0, Ordering::Relaxed);
                    emit(1, position_ms)
                }
                PlayerEvent::Paused { position_ms, .. } => emit(2, position_ms),
                PlayerEvent::Stopped { .. } => emit(3, 0),
                PlayerEvent::EndOfTrack { .. } => emit(4, 0),
                PlayerEvent::Loading { position_ms, track_id, .. } => {
                    log::debug!(target: "litespot", "loading {track_id}");
                    emit(5, position_ms)
                }
                PlayerEvent::Unavailable { track_id, .. } => {
                    log::warn!(target: "litespot", "track unavailable: {track_id}");
                    let at = KEY_ERROR_AT.load(Ordering::Relaxed);
                    if at > 0 && now_ms().saturating_sub(at) < 10_000 {
                        // Spotify refuses the decryption key: stop instead of racing through the queue.
                        let _ = with_spirc(|s| s.pause());
                        log::error!(target: "litespot", "audio key refused by Spotify – playback paused");
                        emit(16, KEY_ERRORS.load(Ordering::Relaxed) as u32)
                    } else {
                        emit(6, 0)
                    }
                }
                PlayerEvent::Seeked { position_ms, .. }
                | PlayerEvent::PositionCorrection { position_ms, .. }
                | PlayerEvent::PositionChanged { position_ms, .. } => emit(7, position_ms),
                PlayerEvent::VolumeChanged { volume } => emit(8, volume as u32),
                PlayerEvent::TrackChanged { audio_item } => emit_json(13, audio_item.duration_ms, Some(track_json(&audio_item))),
                PlayerEvent::ShuffleChanged { shuffle } => {
                    SHUFFLE.store(shuffle, Ordering::Relaxed);
                    emit(14, shuffle as u32)
                }
                PlayerEvent::RepeatChanged { context, track } => {
                    let mode = if track { 2 } else if context { 1 } else { 0 };
                    REPEAT.store(mode, Ordering::Relaxed);
                    emit(15, mode as u32)
                }
                _ => {}
            }
        }
    });

    task.await;
    if GENERATION.load(Ordering::SeqCst) == gen {
        *SPIRC.lock().unwrap() = None;
        STATUS.store(0, Ordering::SeqCst);
        log::warn!(target: "litespot", "connect device stopped");
        emit(10, 0);
    }
    Ok(())
}

// MARK: - C API: lifecycle

#[no_mangle]
pub extern "C" fn ls_set_callback(cb: Option<EventCallback>) {
    *CALLBACK.lock().unwrap() = cb;
}

/// Starts (or restarts) the Connect device. `access_token` may be NULL/empty to use stored credentials.
#[no_mangle]
pub unsafe extern "C" fn ls_start(
    cache_dir: *const c_char,
    device_name: *const c_char,
    access_token: *const c_char,
    bitrate: i32,
) -> i32 {
    let dir = PathBuf::from(cstr(cache_dir));
    let name = cstr(device_name);
    let token = cstr(access_token);
    let _ = std::fs::create_dir_all(&dir);
    init_logging();
    log::info!(target: "litespot", "start engine ({} kbit/s, {})", bitrate, if token.is_empty() { "stored credentials" } else { "fresh login" });

    ls_stop();
    let gen = GENERATION.fetch_add(1, Ordering::SeqCst) + 1;
    STATUS.store(1, Ordering::SeqCst);
    LAST_ERROR.lock().unwrap().clear();

    runtime().spawn(async move {
        if let Err(e) = run(dir, name, token, bitrate, gen).await {
            log::error!(target: "litespot", "engine error: {e}");
            if GENERATION.load(Ordering::SeqCst) == gen {
                set_error(e.to_string());
            }
        }
    });
    0
}

#[no_mangle]
pub extern "C" fn ls_stop() {
    GENERATION.fetch_add(1, Ordering::SeqCst);
    if let Some(spirc) = SPIRC.lock().unwrap().take() {
        let _ = spirc.shutdown();
    }
    STATUS.store(0, Ordering::SeqCst);
}

#[no_mangle]
pub extern "C" fn ls_status() -> i32 {
    STATUS.load(Ordering::SeqCst)
}

#[no_mangle]
pub extern "C" fn ls_copy_error() -> *mut c_char {
    to_c(LAST_ERROR.lock().unwrap().clone())
}

#[no_mangle]
pub extern "C" fn ls_copy_device_id() -> *mut c_char {
    to_c(DEVICE_ID.lock().unwrap().clone())
}

#[no_mangle]
pub extern "C" fn ls_copy_log() -> *mut c_char {
    let q = LOG.lock().unwrap();
    to_c(q.iter().cloned().collect::<Vec<_>>().join("\n"))
}

/// Lets the iOS side write into the same log.
#[no_mangle]
pub unsafe extern "C" fn ls_log(message: *const c_char) {
    init_logging();
    push_log(format!("{} INFO  ios: {}", clock(), cstr(message)));
}

#[no_mangle]
pub unsafe extern "C" fn ls_free_string(s: *mut c_char) {
    if !s.is_null() {
        drop(CString::from_raw(s));
    }
}

#[no_mangle]
pub unsafe extern "C" fn ls_has_credentials(cache_dir: *const c_char) -> bool {
    PathBuf::from(cstr(cache_dir)).join("credentials.json").exists()
}

#[no_mangle]
pub unsafe extern "C" fn ls_logout(cache_dir: *const c_char) {
    ls_stop();
    let _ = std::fs::remove_file(PathBuf::from(cstr(cache_dir)).join("credentials.json"));
}

// MARK: - C API: playback control (all instant, handled by the local Connect device)

fn with_spirc(f: impl FnOnce(&Spirc) -> Result<(), Error>) -> i32 {
    match SPIRC.lock().unwrap().as_ref() {
        Some(s) => match f(s) {
            Ok(()) => 0,
            Err(e) => {
                log::warn!(target: "litespot", "command failed: {e}");
                -1
            }
        },
        None => -2,
    }
}

fn load_options(track_uri: Option<String>, index: Option<u32>, shuffle: bool) -> LoadRequestOptions {
    let repeat = REPEAT.load(Ordering::Relaxed);
    LoadRequestOptions {
        start_playing: true,
        seek_to: 0,
        context_options: Some(LoadContextOptions::Options(Options {
            shuffle,
            repeat: repeat == 1,
            repeat_track: repeat == 2,
        })),
        playing_track: match (track_uri, index) {
            (Some(uri), _) => Some(PlayingTrack::Uri(uri)),
            (None, Some(i)) => Some(PlayingTrack::Index(i)),
            _ => None,
        },
    }
}

/// Plays a context (album, playlist, artist, liked songs, ...), optionally starting at a track.
#[no_mangle]
pub unsafe extern "C" fn ls_load_context(context_uri: *const c_char, track_uri: *const c_char, shuffle: bool) -> i32 {
    let ctx = cstr(context_uri);
    let track = cstr(track_uri);
    log::info!(target: "litespot", "load {ctx} @ {track} shuffle={shuffle}");
    let opts = load_options((!track.is_empty()).then_some(track), None, shuffle);
    with_spirc(|s| {
        s.activate()?;
        s.load(LoadRequest::from_context_uri(ctx, opts))
    })
}

/// Plays a list of track URIs (newline separated) starting at `index`.
#[no_mangle]
pub unsafe extern "C" fn ls_load_tracks(uris: *const c_char, index: u32, shuffle: bool) -> i32 {
    let list: Vec<String> = cstr(uris).lines().map(str::to_string).filter(|s| !s.is_empty()).collect();
    log::info!(target: "litespot", "load {} tracks @ {index}", list.len());
    let opts = load_options(None, Some(index), shuffle);
    with_spirc(|s| {
        s.activate()?;
        s.load(LoadRequest::from_tracks(list, opts))
    })
}

#[no_mangle]
pub unsafe extern "C" fn ls_add_to_queue(uri: *const c_char) -> i32 {
    let uri = cstr(uri);
    match SpotifyUri::from_uri(&uri) {
        Ok(u) => with_spirc(|s| s.add_to_queue(u)),
        Err(_) => -1,
    }
}

#[no_mangle]
pub extern "C" fn ls_activate() -> i32 {
    with_spirc(|s| s.activate())
}
#[no_mangle]
pub extern "C" fn ls_play() -> i32 {
    with_spirc(|s| s.play())
}
#[no_mangle]
pub extern "C" fn ls_pause() -> i32 {
    with_spirc(|s| s.pause())
}
#[no_mangle]
pub extern "C" fn ls_play_pause() -> i32 {
    with_spirc(|s| s.play_pause())
}
#[no_mangle]
pub extern "C" fn ls_next() -> i32 {
    with_spirc(|s| s.next())
}
#[no_mangle]
pub extern "C" fn ls_prev() -> i32 {
    with_spirc(|s| s.prev())
}
#[no_mangle]
pub extern "C" fn ls_seek(position_ms: u32) -> i32 {
    with_spirc(|s| s.set_position_ms(position_ms))
}
#[no_mangle]
pub extern "C" fn ls_shuffle(on: bool) -> i32 {
    with_spirc(|s| s.shuffle(on))
}
/// 0 off, 1 repeat context, 2 repeat track
#[no_mangle]
pub extern "C" fn ls_repeat(mode: i32) -> i32 {
    with_spirc(|s| {
        s.repeat(mode == 1)?;
        s.repeat_track(mode == 2)
    })
}
#[no_mangle]
pub extern "C" fn ls_set_volume(volume: u16) -> i32 {
    with_spirc(|s| s.set_volume(volume))
}
