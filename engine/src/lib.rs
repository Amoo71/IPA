//! LiteSpot playback engine: a librespot Spotify Connect device exposed over a tiny C API.
use std::{
    collections::VecDeque,
    ffi::{c_char, CStr, CString},
    path::PathBuf,
    sync::{
        atomic::{AtomicI32, AtomicU64, Ordering},
        Condvar, LazyLock, Mutex, OnceLock,
    },
    time::{Duration, Instant},
};

use librespot_connect::{ConnectConfig, Spirc};
use librespot_core::{
    authentication::Credentials,
    cache::Cache,
    config::{DeviceType, SessionConfig},
    session::Session,
    Error,
};
use librespot_playback::{
    audio_backend::{Sink, SinkError, SinkResult},
    config::{Bitrate, PlayerConfig},
    convert::Converter,
    decoder::AudioPacket,
    mixer::{self, MixerConfig},
    player::{Player, PlayerEvent},
};

const KEYMASTER_CLIENT_ID: &str = "65b708073fc0480ea92a077233ca87bd";

/// 0 idle, 1 connecting, 2 ready, 3 error
static STATUS: AtomicI32 = AtomicI32::new(0);
static GENERATION: AtomicU64 = AtomicU64::new(0);
static LAST_ERROR: Mutex<String> = Mutex::new(String::new());
static SPIRC: Mutex<Option<Spirc>> = Mutex::new(None);
static DEVICE_ID: Mutex<String> = Mutex::new(String::new());
static CALLBACK: Mutex<Option<EventCallback>> = Mutex::new(None);
static RUNTIME: OnceLock<tokio::runtime::Runtime> = OnceLock::new();

// MARK: - Audio bridge: librespot writes PCM here, iOS (AVAudioEngine) pulls it via ls_render.

/// ~0.35 s of 44.1 kHz stereo: small enough that pause/skip feel instant.
const RING_MAX: usize = 44_100 * 2 * 35 / 100;

struct Ring {
    buf: Mutex<VecDeque<f32>>,
    cv: Condvar,
}

static RING: LazyLock<Ring> = LazyLock::new(|| Ring {
    buf: Mutex::new(VecDeque::with_capacity(RING_MAX + 4096)),
    cv: Condvar::new(),
});

struct BridgeSink;

impl Sink for BridgeSink {
    fn start(&mut self) -> SinkResult<()> {
        emit(11, 0);
        Ok(())
    }

    fn stop(&mut self) -> SinkResult<()> {
        RING.buf.lock().unwrap().clear();
        RING.cv.notify_all();
        emit(12, 0);
        Ok(())
    }

    fn write(&mut self, packet: AudioPacket, converter: &mut Converter) -> SinkResult<()> {
        let samples = packet.samples().map_err(|e| SinkError::OnWrite(e.to_string()))?;
        let data = converter.f64_to_f32(samples);
        let mut i = 0;
        let started = Instant::now();
        while i < data.len() {
            let mut q = RING.buf.lock().unwrap();
            while q.len() >= RING_MAX {
                // Nobody is pulling (audio output not running)? Don't block the player forever.
                if started.elapsed() > Duration::from_secs(3) {
                    let drop_n = (data.len() - i).min(q.len());
                    q.drain(..drop_n);
                    break;
                }
                q = RING.cv.wait_timeout(q, Duration::from_millis(40)).unwrap().0;
            }
            let n = (RING_MAX.saturating_sub(q.len())).min(data.len() - i).max(1).min(data.len() - i);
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

// MARK: - Log capture (last 600 lines, viewable/shareable in the app)

static LOG: LazyLock<Mutex<VecDeque<String>>> = LazyLock::new(|| Mutex::new(VecDeque::with_capacity(600)));

struct RingLogger;

impl log::Log for RingLogger {
    fn enabled(&self, m: &log::Metadata) -> bool {
        m.target().starts_with("librespot") || m.target().starts_with("litespot") || m.level() <= log::Level::Warn
    }
    fn log(&self, r: &log::Record) {
        if !self.enabled(r.metadata()) {
            return;
        }
        let t = std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .map(|d| d.as_secs() % 86_400)
            .unwrap_or(0);
        let line = format!(
            "{:02}:{:02}:{:02} {} {}: {}",
            t / 3600, (t / 60) % 60, t % 60, r.level(), r.target(), r.args()
        );
        let mut q = LOG.lock().unwrap();
        if q.len() >= 600 {
            q.pop_front();
        }
        q.push_back(line);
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

#[no_mangle]
pub extern "C" fn ls_copy_log() -> *mut c_char {
    let q = LOG.lock().unwrap();
    to_c(q.iter().cloned().collect::<Vec<_>>().join("\n").replace('\0', ""))
}

/// kind: 0 ready, 1 playing, 2 paused, 3 stopped, 4 end of track, 5 loading,
///       6 unavailable, 7 position changed, 8 volume, 9 error, 10 session lost,
///       11 audio output start, 12 audio output stop
pub type EventCallback = extern "C" fn(kind: i32, position_ms: u32);

fn emit(kind: i32, pos: u32) {
    if let Some(cb) = *CALLBACK.lock().unwrap() {
        cb(kind, pos);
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

fn stable_device_id(dir: &PathBuf) -> String {
    let path = dir.join("device_id");
    if let Ok(s) = std::fs::read_to_string(&path) {
        let s = s.trim().to_string();
        if s.len() == 40 {
            return s;
        }
    }
    // 40 hex chars, like the official clients
    let mut id = String::new();
    let seed = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_nanos())
        .unwrap_or(0);
    let mut x = seed ^ 0x9E37_79B9_7F4A_7C15_F39C_C060_5CED_C834u128;
    while id.len() < 40 {
        x ^= x << 13;
        x ^= x >> 7;
        x ^= x << 17;
        id.push_str(&format!("{:x}", (x as u64) & 0xffff_ffff));
    }
    id.truncate(40);
    let _ = std::fs::write(&path, &id);
    id
}

async fn run(dir: PathBuf, name: String, token: String, bitrate: i32, gen: u64) -> Result<(), Error> {
    let files = dir.join("audio");
    // Audio cache (max 1 GB): replays come from flash instead of the network.
    let cache = Cache::new(Some(&dir), Some(&dir), Some(&files), Some(1 << 30))?;

    let credentials = if !token.is_empty() {
        Credentials::with_access_token(token)
    } else {
        cache
            .credentials()
            .ok_or_else(|| Error::unauthenticated("Nicht angemeldet – bitte Wiedergabe aktivieren."))?
    };

    let mut session_config = SessionConfig::default();
    session_config.client_id = KEYMASTER_CLIENT_ID.to_string();
    session_config.device_id = stable_device_id(&dir);
    *DEVICE_ID.lock().unwrap() = session_config.device_id.clone();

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

    let (spirc, task) = Spirc::new(connect_config, session.clone(), credentials, player, mixer).await?;
    if GENERATION.load(Ordering::SeqCst) != gen {
        let _ = spirc.shutdown();
        return Ok(());
    }
    *SPIRC.lock().unwrap() = Some(spirc);
    STATUS.store(2, Ordering::SeqCst);
    emit(0, 0);

    tokio::spawn(async move {
        while let Some(ev) = events.recv().await {
            let (kind, pos) = match ev {
                PlayerEvent::Playing { position_ms, .. } => (1, position_ms),
                PlayerEvent::Paused { position_ms, .. } => (2, position_ms),
                PlayerEvent::Stopped { .. } => (3, 0),
                PlayerEvent::EndOfTrack { .. } => (4, 0),
                PlayerEvent::Loading { position_ms, .. } => (5, position_ms),
                PlayerEvent::Unavailable { track_id, .. } => {
                    log::warn!(target: "litespot", "track unavailable: {track_id:?}");
                    (6, 0)
                }
                PlayerEvent::Seeked { position_ms, .. } => (7, position_ms),
                PlayerEvent::PositionCorrection { position_ms, .. } => (7, position_ms),
                PlayerEvent::VolumeChanged { .. } => (8, 0),
                _ => continue,
            };
            emit(kind, pos);
        }
    });

    task.await;
    if GENERATION.load(Ordering::SeqCst) == gen {
        *SPIRC.lock().unwrap() = None;
        STATUS.store(0, Ordering::SeqCst);
        emit(10, 0);
    }
    Ok(())
}

// MARK: - C API

#[no_mangle]
pub extern "C" fn ls_set_callback(cb: Option<EventCallback>) {
    *CALLBACK.lock().unwrap() = cb;
}

/// Starts (or restarts) the Connect device. `access_token` may be NULL/empty to use cached credentials.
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
    log::info!(target: "litespot", "start engine, bitrate {bitrate}, token {}", if token.is_empty() { "cached" } else { "fresh" });

    ls_stop();
    let gen = GENERATION.fetch_add(1, Ordering::SeqCst) + 1;
    STATUS.store(1, Ordering::SeqCst);
    LAST_ERROR.lock().unwrap().clear();

    runtime().spawn(async move {
        if let Err(e) = run(dir, name, token, bitrate, gen).await {
            log::error!(target: "litespot", "engine stopped: {e}");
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

fn to_c(s: String) -> *mut c_char {
    CString::new(s).map(|c| c.into_raw()).unwrap_or(std::ptr::null_mut())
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

fn with_spirc(f: impl FnOnce(&Spirc) -> Result<(), Error>) -> i32 {
    match SPIRC.lock().unwrap().as_ref() {
        Some(s) => match f(s) {
            Ok(()) => 0,
            Err(_) => -1,
        },
        None => -2,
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
