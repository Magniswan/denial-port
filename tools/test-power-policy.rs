// Run the compositor's real idle/power policy tests without building a host
// Flutter engine. The topology type also comes from the compositor source.
extern crate self as denial_core;
#[path = "../../denial/compositor/src/topology.rs"]
pub mod topology;
#[path = "../../denial/compositor/src/bin/deniald/idle_policy.rs"]
mod idle_policy;
