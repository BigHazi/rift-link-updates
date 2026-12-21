# Community Game Hub 1.2.0 — shared rollback runtime

## Included
- Versioned input packet codec with strict payload length checks.
- Frame-indexed input timeline with last-known-input prediction.
- Bounded state snapshot history with SHA-256 state checksums.
- Rollback coordinator that restores the snapshot before a corrected frame and re-simulates to the former present.
- Transport, game-adapter, local-input, and observer interfaces.
- Console self-test for packet encoding, prediction replacement, bounded state history, and checksums.

## Build and test
Requires .NET 8 SDK:
```powershell
cd Runtime
dotnet run --project CommunityGameHub.SelfTest
```

## Critical integration contract
A real game adapter must:
1. Read/inject input at exact simulation frame boundaries.
2. Advance exactly one deterministic simulation frame.
3. Serialize every gameplay-relevant state component.
4. Restore the full state exactly.
5. Produce stable checksums for desync diagnostics.

If any item is missing, rollback must remain disabled for that title.

## Current limitations
This is an early reusable runtime core, not production-ready netcode. It does not yet include peer authentication, encryption, NAT traversal, retransmission/ack windows, congestion control, clock synchronization, host migration, platform transport implementations, or a production adapter process sandbox. Transport callbacks must be marshalled onto the simulation thread by the eventual host. Packet authentication and replay protection must be added before public deployment.

## Rushdown Revolt
Rushdown Revolt already has a reported working Steam P2P/custom-lobby path and game-side rollback symbols. Do not layer this generic coordinator over the game's own rollback. First instrument and document the existing path, then choose a thin adapter/bridge that reuses it or a carefully tested replacement path.
