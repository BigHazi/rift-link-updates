# Phase 9: Steam discovery and compatibility profiles

## Steam discovery
The scanner reads Steam registry install paths, Steam roots, `libraryfolders.vdf`, and `appmanifest_*.acf` files. Installed titles are retained in the library even if an executable is nested or cannot be identified. When no executable is identified, the launcher can use the Steam `steam://run/<AppID>` URI. Detection is read-only.

## Compatibility profile accuracy
The launcher displays networking, multiplayer, compatibility, installation requirements, rollback status, and profile status. Values without evidence remain `Not assessed`, `Unknown`, or `Not validated`; they are not guessed. Detecting a game engine does not establish networking behavior, multiplayer availability, dependency requirements, or rollback support.

## Scope
This is a Steam-discovery and profile-foundation build, not a universal game integration release. It does not inject DLLs or make arbitrary games rollback-compatible. The profile catalog is not complete; each game-specific claim requires a source and tested game version.
