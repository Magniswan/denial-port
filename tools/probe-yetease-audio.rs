// Link against the app's already-built ncm_player to exercise its exact
// Symphonia -> f32 ring buffer -> CPAL -> ALSA Pulse path on the pen.
use ncm_player::{Player, PlayerEvent, Source};
use std::time::{Duration, Instant};

fn main() {
    let mut args = std::env::args().skip(1);
    let path = args.next().expect("audio file");
    let seconds: u64 = args.next().unwrap_or_else(|| "35".into()).parse().unwrap();
    let (player, events) = Player::new();
    let volume: f32 = std::env::var("DENIAL_AUDIO_PROBE_VOLUME")
        .unwrap_or_else(|_| "0.25".into()).parse().unwrap();
    let repeat = std::env::var_os("DENIAL_AUDIO_PROBE_REPEAT").is_some();
    player.set_volume(volume.clamp(0.0, 1.0));
    player.load(Source::File(path.clone().into()), true);
    let started = Instant::now();
    let mut last_log = Instant::now();
    let mut position = 0;
    let mut progress_at = Instant::now();
    while started.elapsed() < Duration::from_secs(seconds) {
        match events.recv_timeout(Duration::from_millis(500)) {
            Ok(PlayerEvent::Error(error)) => panic!("player: {error}"),
            Ok(PlayerEvent::Loaded { duration_ms, sample_rate, channels }) =>
                println!("loaded rate={sample_rate} channels={channels} duration_ms={duration_ms}"),
            Ok(PlayerEvent::Position { position_ms, .. }) => {
                if position != position_ms { progress_at = Instant::now(); }
                position = position_ms;
                if last_log.elapsed() >= Duration::from_secs(1) {
                    println!("wall_ms={} played_ms={position}", started.elapsed().as_millis());
                    last_log = Instant::now();
                }
            }
            Ok(PlayerEvent::Ended) => {
                if !repeat { break; }
                player.load(Source::File(path.clone().into()), true);
                progress_at = Instant::now();
            }
            _ => (),
        }
        assert!(progress_at.elapsed() < Duration::from_secs(5), "audio progress stalled");
    }
    player.stop();
    assert!(position > 1000, "player made no progress");
    println!("finished played_ms={position}");
}
