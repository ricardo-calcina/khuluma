// The wire types (DaemonRequest, DaemonResponse, ...) live in the
// dependency-free KhulumaProtocol target, shared with KhulumaCore's client;
// re-exported so the daemon and its tests keep seeing them through this kit.
@_exported import KhulumaProtocol
