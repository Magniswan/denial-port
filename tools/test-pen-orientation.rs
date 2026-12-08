// Exercise the real firmware parser/classifier without building a host engine.
extern crate self as tracing;
#[macro_export]
macro_rules! info { ($($arg:tt)*) => {} }
#[macro_export]
macro_rules! warn { ($($arg:tt)*) => {} }
#[derive(Clone, Copy, Debug, Eq, PartialEq)]
enum Orientation { Undefined, Normal, BottomUp, LeftUp, RightUp }
type Sender<T> = std::sync::mpsc::Sender<T>;
struct Demand;
impl Demand {
    fn wanted(&self) -> bool { true }
    fn wait_until_wanted(&self) {}
}
fn publish(events: &Sender<Orientation>, previous: &mut Option<Orientation>, value: Orientation) -> Result<(), ()> {
    if *previous != Some(value) { events.send(value).map_err(|_| ())?; *previous = Some(value); }
    Ok(())
}
#[path = "../../denial/compositor/src/bin/deniald/orientation_sensor_pen.rs"]
mod pen;
