# Internals reference (`_G.Yapper` / `YapperTable`)

> ⚠️ Everything documented here is **internal**. Use `YapperAPI` (see `API.md`) when possible.
> By interacting with, using and/or modifying internals directly (e.g. through `_G.Yapper`), you accept that these internals may change or be removed at any time, without notice, and that you are solely responsible for maintenance. Always prefer API over internals, and if you find yourself missing critical surface area for which it makes sense to create API, please reach out.

All sections below follow TOC load order from [`Yapper.toc`](../Yapper.toc).

## YapperTable root (`_G.Yapper`)

Published in [`../Yapper.lua#L64`](../Yapper.lua#L64).

- Description: global namespace alias for the addon-private table.
- Fields:
  - `YapperTable.YAPPER_DISABLED: boolean` set by override toggle ([`../Yapper.lua#L290`](../Yapper.lua#L290)).
- Methods:
  - `YapperTable:OverrideYapper(disable: boolean) → nil` ([`../Yapper.lua#L288`](../Yapper.lua#L288)) — toggles runtime ownership between Yapper overlay and Blizzard chat; cancels queue and unregisters events when disabling.

## Core

Initialised on `ADDON_LOADED` by [`Yapper.lua#L105-L110`](../Yapper.lua#L105-L110).

- Description: SavedVariables schema/default/migration authority.
- Fields:
  - `Yapper.Config: table` live config root ([`../Src/Core.lua#L284`](../Src/Core.lua#L284)).
- Methods:
  - `Core:IsLanguageCacheValid() → boolean isValid`: Check if the language cache is still valid for the current character. ([`../Src/Core.lua#L320`](../Src/Core.lua#L320))
  - `Core:RegisterFrame(category, key, frame) → nil`: Register a frame in the central UI registry for external access. ([`../Src/Core.lua#L378`](../Src/Core.lua#L378))
  - `Core:DemoteGlobalToCharacter() → nil`: Unpack stashed local settings when switching away from Global Profile. ([`../Src/Core.lua#L813`](../Src/Core.lua#L813))
  - `Core:RefreshInheritance() → nil`: Initialise inheritance chain (Global vs Local). ([`../Src/Core.lua#L614`](../Src/Core.lua#L614))
  - `Core:GetCharacterLanguage(lang) → number langId`: Get the language or defaults if not present. ([`../Src/Core.lua#L349`](../Src/Core.lua#L349))
  - `Core:BuildLanguageCache() → nil`: No description provided. ([`../Src/Core.lua#L292`](../Src/Core.lua#L292))
  - `Core:InitSavedVars() → nil` ([`../Src/Core.lua#L505`](../Src/Core.lua#L505)) — creates/migrates `YapperDB`, `YapperLocalConf`, `YapperLocalHistory`; mutates metatables for inheritance.
  - `Core:GetVersion() → string` ([`../Src/Core.lua#L635`](../Src/Core.lua#L635))
  - `Core:GetDefaults() → table` ([`../Src/Core.lua#L639`](../Src/Core.lua#L639))
  - `Core:SetVerbose(bool: boolean) → nil` ([`../Src/Core.lua#L643`](../Src/Core.lua#L643))
  - `Core:SaveSetting(category, key, value) → nil` ([`../Src/Core.lua#L656`](../Src/Core.lua#L656)) — delegates to `Interface:SetLocalPath` for profile-aware write routing.
  - `Core:PromoteCharacterToGlobal() → nil` ([`../Src/Core.lua#L720`](../Src/Core.lua#L720)) — wipes local overrides (excluding `MainWindowPosition`) and re-seeds metatable inheritance from `YapperDB`.
  - `Core:PushToGlobal() → nil` ([`../Src/Core.lua#L834`](../Src/Core.lua#L834)) — deep-copies character settings into `YapperDB`. Whitelists `System` keys; excludes `MainWindowPosition`; migrates `_themeOverrides` and `_appliedTheme` markers; no-op when already global.
- Invariants:
  - Must run before feature init (`LoadSavedVariablesFirst: 1`).
  - Metatable chain must remain intact for local fallback/inheritance logic.

## Utils

Loaded at startup; used by most modules.

- Description: Print/debug/fullscreen/chat utility helpers.
- Fields:
  - `_G.YAPPER_UTILS: table` alias for debug access ([`../Src/Utils.lua#L133`](../Src/Utils.lua#L133)).
- Methods:
  - `Utils:Print(...) → nil` ([`../Src/Utils.lua#L17`](../Src/Utils.lua#L17))
  - `Utils:VerbosePrint(...) → nil` ([`../Src/Utils.lua#L41`](../Src/Utils.lua#L41))
  - `Utils:DebugPrint(...) → nil` ([`../Src/Utils.lua#L47`](../Src/Utils.lua#L47))
  - `Utils:GetChatParent() → Frame` ([`../Src/Utils.lua#L56`](../Src/Utils.lua#L56))
  - `Utils:MakeFullscreenAware(frame) → nil` ([`../Src/Utils.lua#L65`](../Src/Utils.lua#L65))
  - `Utils:IsChatLockdown() → boolean` ([`../Src/Utils.lua#L86`](../Src/Utils.lua#L86))
  - `Utils:IsSecret(value) → boolean` ([`../Src/Utils.lua#L245`](../Src/Utils.lua#L245))

## Error

Loaded early; used for warnings and fatal throws.

- Description: Central error code registry and formatting.
- Methods:
  - `Error:PrintError(code, ...) → nil` ([`../Src/Error.lua#L102`](../Src/Error.lua#L102))
  - `Error:Throw(code, ...) → nil` ([`../Src/Error.lua#L112`](../Src/Error.lua#L112)) — halts via `error()` after printing.

## Frame

Created by `Frames.lua`; consumed by event system.

- Description: Marker table for frame container module.
- Fields:
  - `Frame.defined: boolean` ([`../Src/Frames.lua#L8-L10`](../Src/Frames.lua#L8-L10)).

## EventFrames

Initialised from boot entrypoint (`Yapper.lua`).

- Description: Creates and stores event-listening frames.
- Fields:
  - `EventFrames.Container: table` map of frame names to frame objects ([`../Src/Frames.lua#L19`](../Src/Frames.lua#L19)).
- Methods:
  - `EventFrames:Init() → nil` ([`../Src/Frames.lua#L22`](../Src/Frames.lua#L22))
  - `EventFrames:HideParent() → nil` ([`../Src/Frames.lua#L37`](../Src/Frames.lua#L37))

## Events

Starts being used immediately in `Yapper.lua` to register lifecycle handlers.

- Description: Lightweight event bus over Blizzard frame events.
- Methods:
  - `Events:Register(frameName, event, fn, handlerId?) → nil` ([`../Src/Events.lua#L21`](../Src/Events.lua#L21))
  - `Events:Unregister(frameName, event) → nil` ([`../Src/Events.lua#L46`](../Src/Events.lua#L46))
  - `Events:UnregisterAll() → nil` ([`../Src/Events.lua#L55`](../Src/Events.lua#L55))
  - `Events:Dispatch(event, ...) → nil` ([`../Src/Events.lua#L72`](../Src/Events.lua#L72))
- Invariants:
  - `frameName` must exist in `EventFrames.Container`.

## API (internal helper table)

Loaded before all integration hooks.

- Description: Internal dispatch table behind public `_G.YapperAPI`.
- Fields:
  - `Yapper.API: table` internal object ([`../Src/API.lua#L379-L380`](../Src/API.lua#L379-L380)).
  - `_lastCancelOwner: string|nil` *private by convention; do not rely on* ([`../Src/API.lua#L1217`](../Src/API.lua#L1217)).
- Methods:
  - `API:_createClaim(text, chatType, language, target, owner) → number` ([`../Src/API.lua#L1220`](../Src/API.lua#L1220))
  - `API:RunFilter(hookPoint, payload) → table|false` ([`../Src/API.lua#L1394`](../Src/API.lua#L1394))
  - `API:Fire(event, ...) → nil` ([`../Src/API.lua#L1438`](../Src/API.lua#L1438))
- Side effects:
  - Catches external addon errors and emits/targets `API_ERROR`.

## State

Loaded early; central orchestrator for the addon's operational mode.

- Description: Finite state machine managing transitions between idle, editing, and sending states.
- Fields:
  - `STATES: table` enum of valid states (`IDLE`, `EDITING`, `MULTILINE`, `SENDING`, `STALLED`, `LOCKDOWN`).
  - `_current: string` current active state.
- Flags:
  - `SuppressNextEnter`: Session flag used to block the next native `OnEnterPressed` event (e.g. after selecting an emote with auto-send disabled).
- Methods:
  - `State:ToConfig() → nil`: Transition to CONFIG (settings) state. ([`../Src/State.lua#L255`](../Src/State.lua#L255))
  - `State:IsConfig() → boolean`: Is the settings/interface window open? ([`../Src/State.lua#L211`](../Src/State.lua#L211))
  - `State:IsInitialised() → boolean`: Has the machine completed initialisation (i.e. not in INITIALISING state)? ([`../Src/State.lua#L176`](../Src/State.lua#L176))
  - `State:SetFlag(name, value, persistent) → nil`: Set a state flag value. ([`../Src/State.lua#L72`](../Src/State.lua#L72))
  - `State:GetFlag(name, default) → any`: Get a state flag value. ([`../Src/State.lua#L52`](../Src/State.lua#L52))
  - `State:IsInitialising() → boolean`: Is the machine in INITIALISING state? ([`../Src/State.lua#L170`](../Src/State.lua#L170))
  - `State:ToLockdown() → nil`: Transition to LOCKDOWN state. ([`../Src/State.lua#L251`](../Src/State.lua#L251))
  - `State:ToStalled() → nil`: Transition to STALLED state. ([`../Src/State.lua#L247`](../Src/State.lua#L247))
  - `State:ToSending() → nil`: Transition to SENDING state. ([`../Src/State.lua#L243`](../Src/State.lua#L243))
  - `State:ToMultiline() → nil`: Transition to MULTILINE state. ([`../Src/State.lua#L239`](../Src/State.lua#L239))
  - `State:ToEditing() → nil`: Transition to EDITING state. ([`../Src/State.lua#L235`](../Src/State.lua#L235))
  - `State:ToIdle() → nil`: Transition to IDLE state. ([`../Src/State.lua#L231`](../Src/State.lua#L231))
  - `State:IsInputActive() → boolean`: Helper: is the user currently typing (either overlay or multiline)? ([`../Src/State.lua#L217`](../Src/State.lua#L217))
  - `State:IsLockdown() → boolean`: Is the addon suppressed by combat or manual lockdown? ([`../Src/State.lua#L206`](../Src/State.lua#L206))
  - `State:IsStalled() → boolean`: Is the queue stalled awaiting hardware input? ([`../Src/State.lua#L201`](../Src/State.lua#L201))
  - `State:IsSending() → boolean`: Is a message currently being delivered? ([`../Src/State.lua#L196`](../Src/State.lua#L196))
  - `State:IsMultiline() → boolean`: Is the user typing in the expanded multiline editor? ([`../Src/State.lua#L191`](../Src/State.lua#L191))
  - `State:IsEditing() → boolean`: Is the user typing in the single-line overlay? ([`../Src/State.lua#L186`](../Src/State.lua#L186))
  - `State:IsIdle() → boolean`: Is the machine in IDLE state? ([`../Src/State.lua#L181`](../Src/State.lua#L181))
  - `State:IsInitialising() → boolean`: Is the machine in INITIALISING state? ([`../Src/State.lua#L170`](../Src/State.lua#L170))
  - `State:GetLogCount() → number` ([`../Src/State.lua#L312`](../Src/State.lua#L312)) — returns the number of transitions stored in the history buffer.
  - `State:GetLog(index) → table|nil` ([`../Src/State.lua#L319`](../Src/State.lua#L319)) — returns the transition log at the given index.
  - `State:GetLogs() → table` ([`../Src/State.lua#L325`](../Src/State.lua#L325)) — returns the raw circular buffer table.
  - `State:Get() → string`: Returns the current state.
  - `State:Is(state: string) → boolean`: Returns true if the current state matches.
  - `State:Transition(newState: string, ...) → nil`: Transitions to a new state and fires `STATE_CHANGED`.
  - `State:Reset() → nil`: Resets to `IDLE`.
- Callbacks fired:
  - `STATE_CHANGED(newState, oldState, ...)`.

## Names

Session-only registry of player names harvested in-world. Feeds the
spellcheck pipeline so character names count as known vocabulary: never
flagged, never autocorrected, and offered to autocomplete as a tier below
YAS/learned words and user dictionary additions but above the base
dictionary. Memory only — a bounded FIFO ring that is never written to
SavedVariables.

Safety model is fail-closed:

- Every ingress passes `Utils:IsSecret` *before any comparison or string
  operation* — comparing a secret string (even `== ""`) raises an error
  in tainted execution — and the combat/restriction gate precedes even
  that. Secret values are never stored, compared, or persisted.
- No harvesting during combat (`InCombatLockdown`) — an absolute stop,
  including "safe" combat where APIs still return data.
- No harvesting while any `Enum.AddOnRestrictionType` is enforced.
- No harvesting while `Spellcheck.Enabled` is false: the registry exists
  only for spellcheck/autocomplete, so the feature gate is a hard no-op
  rather than a deferred catch-up. Disabling purges the session buffer;
  re-enabling performs a normal guarded full sweep.
- `ADDON_RESTRICTION_STATE_CHANGED` Activating/Active purges the buffer;
  Inactive re-sweeps. ANY harvest attempted while unsafe (sweep or
  single `Add`) defers the whole catch-up to the first moment no gate is
  active at all: a slow retry chain guarantees it (restriction-end
  dispatches can be swallowed by loading screens), while
  `PLAYER_REGEN_ENABLED` and restriction `Inactive` flush promptly.

- Description: Bounded session name set fed by an initial full roster
  sweep (player, party/raid, friends, guild, Battle.net), source-scoped
  debounced roster refreshes, indexed Battle.net presence harvesting, and
  chat-sender events, active only while spellcheck is enabled.
  `BN_FRIEND_INFO_CHANGED` inspects only its payload index; the nil/batch
  form and `BN_FRIEND_LIST_SIZE_CHANGED` dirty only the Battle.net source.
- Fields:
  - `_set: table` canonical lowercase name/part → true.
  - `_order: table` FIFO key list used for eviction (capacity 512).
  - `_pendingSweep: boolean` a harvest was deferred by a safety gate.
  - `_retryScheduled: boolean` a catch-up-sweep retry timer is queued.
  - `_dirtySources: table` source keys (`group`/`friends`/`guild`/`bnet`) waiting for the coalesced sweep timer.
  - `_dirtySweepScheduled: boolean` a dirty-source sweep timer is queued.
  - `_spellcheckAvailable: boolean|nil` last observed spellcheck enablement, used to react only to effective transitions.
- Methods:
  - `Names:Add(raw) → nil`: Store a raw name after spellcheck/secret/combat/restriction gates; strips BattleTag discrims and normalises via `Utils:NormaliseCharName` (Forever `Firstname-Lastname`/`Firstname Lastname` → `firstname lastname`, each part indexed). Rejects oversized inputs (>128 raw / >64 normalised bytes) and strings with no letter-ish byte, bounding stored-key size and keeping punctuation/digit junk out of the ring. ([`../Src/Names.lua#L145`](../Src/Names.lua#L145))
  - `Names:IsName(token) → boolean`: True when a token is a known player name, case-insensitive. ([`../Src/Names.lua#L187`](../Src/Names.lua#L187))
  - `Names:FindByPrefix(lowerPrefix) → string|nil`: First stored name extending the prefix; autocomplete tier source. ([`../Src/Names.lua#L195`](../Src/Names.lua#L195))
  - `Names:Clear() → nil`: Purge the registry. ([`../Src/Names.lua#L209`](../Src/Names.lua#L209))
  - `Names:OnSpellcheckConfigChanged() → nil`: Live-follow effective `Spellcheck.Enabled` transitions: disabling purges names and cancels pending/dirty harvest state, while enabling requests a guarded full sweep. Called by `Spellcheck:OnConfigChanged`, which also covers effective changes from profile inheritance. ([`../Src/Names.lua#L224`](../Src/Names.lua#L224))
  - `Names:SweepRoster() → nil`: Harvest self/group/friends/guild/Battle.net rosters; no-ops while spellcheck is disabled and defers while unsafe. Event handlers normally sweep only their dirty source rather than calling this full sweep. ([`../Src/Names.lua#L392`](../Src/Names.lua#L392))
  - `Names:Init() → nil`: Register chat-sender, source-scoped roster, indexed-Battle.net, regen-flush, and restriction-transition handlers, then sweep when spellcheck is enabled. Idempotent — all registrations are keyed `handlerId "Names"`, so re-calling it (e.g. `OverrideYapper` re-enable after `UnregisterAll`) restores handlers rather than duplicating them. ([`../Src/Names.lua#L434`](../Src/Names.lua#L434))

## Spellcheck

Initialised on `ADDON_LOADED` (`Spellcheck:Init`) and rebound to overlay lifecycle.

- Description: Spellchecking runtime hub and shared state.
- Fields:
  - `Dictionaries: table` locale → dictionary state ([`../Src/Spellcheck.lua#L43`](../Src/Spellcheck.lua#L43)).
  - `LanguageEngines: table` family → engine ([`../Src/Spellcheck.lua#L44`](../Src/Spellcheck.lua#L44)).
  - `KnownLocales: string[]` ([`../Src/Spellcheck.lua#L39-L44`](../Src/Spellcheck.lua#L39-L44)).
  - `LocaleAddons: table` locale → addon name ([`../Src/Spellcheck.lua#L49-L55`](../Src/Spellcheck.lua#L49-L55)).
  - Frame references: `EditBox`, `Overlay`, `MeasureFS`, `SuggestionFrame`, `HintFrame` ([`../Src/Spellcheck.lua#L56-L58`](../Src/Spellcheck.lua#L56-L58), [`../Src/Spellcheck.lua#L61-L67`](../Src/Spellcheck.lua#L61-L67)).
  - Suggestion state: `SuggestionRows`, `ActiveSuggestions`, `ActiveIndex`, `ActiveWord`, `ActiveRange`, `_debounceTimer` ([`../Src/Spellcheck.lua#L59-L60`](../Src/Spellcheck.lua#L59-L60), [`../Src/Spellcheck.lua#L62-L66`](../Src/Spellcheck.lua#L62-L66), [`../Src/Spellcheck.lua#L76`](../Src/Spellcheck.lua#L76)).
  - Dictionary/user state: `UserDictCache` [`../Src/Spellcheck.lua#L71`](../Src/Spellcheck.lua#L71)
  - Dictionary/user state: `_pendingLocaleLoads` [`../Src/Spellcheck.lua#L72`](../Src/Spellcheck.lua#L72)
  - Dictionary/user state: `DictionaryBuilders` [`../Src/Spellcheck.lua#L74`](../Src/Spellcheck.lua#L74)
  - Edit-distance buffers: `_ed_prev`, `_ed_cur`, `_ed_prev_prev` *private by convention; do not rely on* ([`../Src/Spellcheck.lua#L73-L75`](../Src/Spellcheck.lua#L73-L75)).
  - Tunable constants/helpers: `_SCORE_WEIGHTS`, `_MAX_SUGGESTION_ROWS`, `_RAID_ICONS`, `_DICT_CHUNK_SIZE` *private by convention; do not rely on* ([`../Src/Spellcheck.lua`](../Src/Spellcheck.lua)).
- Methods:
  - `Spellcheck:ResolveLocale() → string`: Resolve the active spellcheck locale — the configured locale via `EnsureLocale`, else the region/client default with fallback while the preferred dictionary is unavailable (LOD delay). Internal memo-miss body behind `GetLocale`; lifecycle events that can change the answer (`ApplyState`, `RegisterDictionary`, `_PurgeEngine`, `UnloadAllDictionaries`) clear the memo. ([`../Src/Spellcheck.lua#L821`](../Src/Spellcheck.lua#L821))
  - `Spellcheck:GetNgramTopCandidates() → number`: Return the clamped NgramTopCandidates config value (1-5000, default 500). ([`../Src/Spellcheck.lua#L1227`](../Src/Spellcheck.lua#L1227))
  - `Spellcheck:GetNgramMaxPosting() → number`: Return the clamped NgramMaxPosting config value (1-5000, default 500). ([`../Src/Spellcheck.lua#L1222`](../Src/Spellcheck.lua#L1222))
  - `Spellcheck:GetNgramN() → number`: Return the clamped NgramN config value (2-4, default 2). ([`../Src/Spellcheck.lua#L1217`](../Src/Spellcheck.lua#L1217))
  - `Spellcheck:GetUserDictWordCap() → number`: Returns the maximum number of words in `AddedWords` before oldest entries are FIFO-evicted. Configurable via `UserDictWordCap`; default 2000, min 50, max 10000. ([`../Src/Spellcheck.lua#L1237`](../Src/Spellcheck.lua#L1237))
  - `Spellcheck:IsWordBlocked(word, locale, ignoreManual) → boolean`: Convenience function for checking a single word (e.g., during YAS learning). ([`../Src/Spellcheck.lua#L1091`](../Src/Spellcheck.lua#L1091))
  - `Spellcheck:GetBlockData(locale) → table|nil addedSet`: Returns the data needed to check if a word is blocked at runtime. ([`../Src/Spellcheck.lua#L1072`](../Src/Spellcheck.lua#L1072))
  - `Spellcheck:EvictRandomMeta() → nil`: No description provided. ([`../Src/Spellcheck.lua#L911`](../Src/Spellcheck.lua#L911))
  - `Spellcheck:Init() → nil` ([`../Src/Spellcheck.lua#L210`](../Src/Spellcheck.lua#L210))
  - `Spellcheck:_RegisterLanguageEngine(familyId, engine, owner) → boolean` ([`../Src/Spellcheck.lua`](../Src/Spellcheck.lua)) — **Contract**: strict whitelist + type checks + runtime probes (see `Documentation/Dictionaries.md`); required fields include `NormaliseWord`, `NormaliseVowels`, `GetPhoneticHash`, `HashWord`, `BlockedHashes`, `WordBytes`, `WordStartBytes`. Owner-locks the family to the registering addon. Returns `false` and prints a chat error on any violation.
  - `Spellcheck:_ValidateEngineContract(familyId, engine) → boolean, string|nil` — the contract checker used at registration.
  - `Spellcheck:_PurgeEngine(familyId, reason) → nil` — removes a faulting engine, every dictionary bound to its family, and all derived caches; marks locales `ENGINE_PURGED`.
  - `Spellcheck:_PurgeEngineCaches(familyId) → nil` — wipes suggestion/KB/user-dict/meta caches derived from an engine.
  - `Spellcheck:_SafeEngineCall(engine, key, passSelf, ...) → any` — pcall boundary for engine entry points; purges on error.
  - `Spellcheck:_FamilyForLocale(locale) → string|nil`, `Spellcheck:_EngineForLocale(locale) → table|nil, string|nil`, `Spellcheck:_NormForLocale(locale) → function` — locale → family/engine/normaliser resolution.
  - `Spellcheck:GetActiveEngine() → table|nil` ([`../Src/Spellcheck.lua`](../Src/Spellcheck.lua)) — engine of the active locale; **nil** when none is registered (no silent fallback).
  - `Spellcheck:GetEngine(familyId) → table|nil` ([`../Src/Spellcheck.lua`](../Src/Spellcheck.lua))
  - Engine delegates (dot-call): `Spellcheck.NormaliseWord`, `Spellcheck.NormaliseVowels`, `Spellcheck.GetPhoneticHash`, `Spellcheck.IsWordByte`, `Spellcheck.IsWordStartByte` — dispatch to the active engine, neutral fallback only when no engine is loaded.
  - `Spellcheck:GetConfig() → table` ([`../Src/Spellcheck.lua#L800`](../Src/Spellcheck.lua#L800))
  - `Spellcheck:IsEnabled() → boolean` ([`../Src/Spellcheck.lua#L804`](../Src/Spellcheck.lua#L804))
  - `Spellcheck:GetLocale() → string` ([`../Src/Spellcheck.lua#L809`](../Src/Spellcheck.lua#L809))
  - `Spellcheck:GetFallbackLocale() → string` ([`../Src/Spellcheck.lua#L849`](../Src/Spellcheck.lua#L849))
  - `Spellcheck:GetDictionary() → table|nil` ([`../Src/Spellcheck.lua#L857`](../Src/Spellcheck.lua#L857))
  - `Spellcheck:GetMeta(dict, word) → table|nil` ([`../Src/Spellcheck.lua#L873`](../Src/Spellcheck.lua#L873))

  - `Spellcheck:GetUserDictStore() → table` ([`../Src/Spellcheck.lua#L949`](../Src/Spellcheck.lua#L949))
  - `Spellcheck:GetUserDict(locale) → table` ([`../Src/Spellcheck.lua#L987`](../Src/Spellcheck.lua#L987))
  - `Spellcheck:TouchUserDict(dict) → nil` ([`../Src/Spellcheck.lua#L1025`](../Src/Spellcheck.lua#L1025))
  - `Spellcheck:BuildWordSet(list) → table` ([`../Src/Spellcheck.lua#L1037`](../Src/Spellcheck.lua#L1037))
  - `Spellcheck:GetUserSets(locale) → table, table` ([`../Src/Spellcheck.lua#L1052`](../Src/Spellcheck.lua#L1052))
  - `Spellcheck:AddUserWord(locale, word) → nil` ([`../Src/Spellcheck.lua#L1108`](../Src/Spellcheck.lua#L1108)) — adds `word` to `AddedWords`; FIFO-evicts the oldest entry when the list exceeds `GetUserDictWordCap()`. An explicit add also lifts any YAS `rejected` re-learn block (`YAS:ClearReject`).
  - `Spellcheck:IgnoreWord(locale, word) → nil` ([`../Src/Spellcheck.lua#L1142`](../Src/Spellcheck.lua#L1142))
  - `Spellcheck:RemoveUserWord(locale, word) → nil` ([`../Src/Spellcheck.lua#L1168`](../Src/Spellcheck.lua#L1168)) — removes `word` from `AddedWords` (normalised match, all duplicates); used by the learned-word toast's Unlearn action.
  - `Spellcheck:ClearSuggestionCache() → nil` ([`../Src/Spellcheck.lua#L1187`](../Src/Spellcheck.lua#L1187))
  - Accessors: `GetMaxSuggestions` [`../Src/Spellcheck.lua#L1192`](../Src/Spellcheck.lua#L1192)
  - Accessors: `GetMaxCandidates` [`../Src/Spellcheck.lua#L1197`](../Src/Spellcheck.lua#L1197)
  - Accessors: `GetSuggestionCacheSize` [`../Src/Spellcheck.lua#L1202`](../Src/Spellcheck.lua#L1202)
  - Accessors: `GetReshuffleAttempts` [`../Src/Spellcheck.lua#L1207`](../Src/Spellcheck.lua#L1207)
  - Accessors: `GetMaxWrongLetters` [`../Src/Spellcheck.lua#L1212`](../Src/Spellcheck.lua#L1212)
  - Accessors: `GetMinWordLength` [`../Src/Spellcheck.lua#L1232`](../Src/Spellcheck.lua#L1232)
  - Accessors: `GetMisspellingColour` [`../Src/Spellcheck.lua#L1244`](../Src/Spellcheck.lua#L1244)
  - Accessors: `GetKeyboardLayout` ([`../Src/Spellcheck.lua`](../Src/Spellcheck.lua)) — resolves against the active engine's `KBLayouts`/`DefaultLayout`; nil without an engine.
  - Accessors: `GetKeyboardLayoutNames` ([`../Src/Spellcheck.lua`](../Src/Spellcheck.lua)) — sorted layout names offered by the active engine.
  - Accessors: `_GetKBDistFromLayouts` ([`../Src/Spellcheck.lua`](../Src/Spellcheck.lua)) — builds/caches a distance table from an engine's `KBLayouts`; nil when the layout is unknown.
- Callbacks fired:
  - `SPELLCHECK_WORD_ADDED`, `SPELLCHECK_WORD_IGNORED`.

## Spellcheck.Dictionary

Used lazily by `GetDictionary`, locale switches, and LOD registration.

- Description: Dictionary registration/loading, locale availability, async indexing.
- Methods:
  - `Spellcheck:LoadDictionary(locale) → nil` ([`../Src/Spellcheck/Dictionary.lua#L32`](../Src/Spellcheck/Dictionary.lua#L32))
  - `Spellcheck:RegisterDictionary(locale, data, owner) → nil` ([`../Src/Spellcheck/Dictionary.lua`](../Src/Spellcheck/Dictionary.lua)) — **Contract**: rejects dictionaries that don't resolve to a `languageFamily` with a registered, contract-valid engine (no implicit `"en"` default); indexes words through the family's engine normalisers. `owner` is the registering addon name used for the engine owner-lock.
  - `Spellcheck:_OnDictRegistrationComplete(locale) → nil` ([`../Src/Spellcheck/Dictionary.lua#L414`](../Src/Spellcheck/Dictionary.lua#L414))
  - `Spellcheck:GetAvailableLocales() → string[]` ([`../Src/Spellcheck/Dictionary.lua#L451`](../Src/Spellcheck/Dictionary.lua#L451))
  - `Spellcheck:GetLocaleAddon(locale) → string|nil` ([`../Src/Spellcheck/Dictionary.lua#L460`](../Src/Spellcheck/Dictionary.lua#L460))
  - `Spellcheck:HasLocaleAddon(locale) → boolean` ([`../Src/Spellcheck/Dictionary.lua#L465`](../Src/Spellcheck/Dictionary.lua#L465))
  - `Spellcheck:HasAnyDictionary() → boolean` ([`../Src/Spellcheck/Dictionary.lua#L487`](../Src/Spellcheck/Dictionary.lua#L487))
  - `Spellcheck:IsLocaleAvailable(locale) → boolean` ([`../Src/Spellcheck/Dictionary.lua#L499`](../Src/Spellcheck/Dictionary.lua#L499))
  - `Spellcheck:CanLoadLocale(locale) → boolean` ([`../Src/Spellcheck/Dictionary.lua#L513`](../Src/Spellcheck/Dictionary.lua#L513))
  - `Spellcheck:Notify(msg) → nil` ([`../Src/Spellcheck/Dictionary.lua#L527`](../Src/Spellcheck/Dictionary.lua#L527))
  - `Spellcheck:EnsureLocale(locale) → boolean` ([`../Src/Spellcheck/Dictionary.lua#L531`](../Src/Spellcheck/Dictionary.lua#L531))
  - `Spellcheck:ScheduleLocaleRefresh(locale) → nil` ([`../Src/Spellcheck/Dictionary.lua#L604`](../Src/Spellcheck/Dictionary.lua#L604))
  - `dict:Contains(word: string) → boolean` ([`../Src/Spellcheck/Dictionary.lua#L242`](../Src/Spellcheck/Dictionary.lua#L242)) — returns true if the word (normalised) exists in the dictionary, its base, or the user's personal dictionary.
- Side effects:
  - Schedules `C_Timer.After(0, ...)` chunk processing and refresh tickers.

## Spellcheck.Engine

Runs during suggestion/recolour rebuild.

- Description: Tokenisation, misspelling detection, candidate scoring.
- Methods:
  - `Spellcheck:CollectAffixMatches() → nil`: Scans text for words recognized via affix-stripping. ([`../Src/Spellcheck/Engine.lua#L98`](../Src/Spellcheck/Engine.lua#L98))
  - `CollectMisspellings` [`../Src/Spellcheck/Engine.lua#L51`](../Src/Spellcheck/Engine.lua#L51)
  - `ShouldCheckWord` [`../Src/Spellcheck/Engine.lua#L119`](../Src/Spellcheck/Engine.lua#L119)
  - `ClassifyBoundary` [`../Src/Spellcheck/Engine.lua#L157`](../Src/Spellcheck/Engine.lua#L157) — boundary classification for a byte in canonical text; consults the engine's optional `ClassifyBoundary` override, then falls back to the core default (space/newline commit; `.,!?;:` and a parity-closing `"` close; an opening `"` opens). Drives autocorrect commits and autocomplete snap-back.
  - `GetIgnoredRanges` [`../Src/Spellcheck/Engine.lua#L182`](../Src/Spellcheck/Engine.lua#L182)
  - `IsRangeIgnored` [`../Src/Spellcheck/Engine.lua#L245`](../Src/Spellcheck/Engine.lua#L245)
  - `IsWordCorrect` [`../Src/Spellcheck/Engine.lua#L272`](../Src/Spellcheck/Engine.lua#L272) — memoised verdict wrapper over `IsWordCorrectUncached`; the scan pipeline re-asks the same words every keystroke, so repeats are served from a bounded per-session map (2048 entries, reset past the cap). Invalidates on a composite generation: `_verdictEpoch` (bumped by `TouchUserDict`, dictionary registration, engine registration and `_PurgeEngine`), the session name registry's `Names.epoch` (bumped by `Names:Add`/`Names:Clear`), and the resolved locale. Verdicts, including the affix `(true, true)` pair, are identical to the uncached body.
  - `ResolveImplicitTrace` [`../Src/Spellcheck/Engine.lua#L352`](../Src/Spellcheck/Engine.lua#L352)
  - `UpdateActiveWord` [`../Src/Spellcheck/Engine.lua#L393`](../Src/Spellcheck/Engine.lua#L393)
  - `ScheduleSuggestionPrewarm` [`../Src/Spellcheck/Engine.lua#L506`](../Src/Spellcheck/Engine.lua#L506) — idle-debounced (0.35 s) background build of `GetSuggestions(ActiveWord)` off the input path: the cold candidate pipeline measured 26 ms inside the Shift+Tab key handler (a dropped frame). Called from `UpdateActiveWord` for a misspelled active word while the panel is closed; rescheduling per word change cancels the pending build so a burst of keystrokes never runs the pipeline per keystroke. Fire-time re-validates (word cleared, disabled, no dictionary, panel opened) exactly like the opener, and the build populates the identical suggestion-cache key the keypress will hit — results are unchanged, only the timing moves.
  - `GetWordAtCursor` [`../Src/Spellcheck/Engine.lua#L540`](../Src/Spellcheck/Engine.lua#L540)
  - `GetSuggestions` [`../Src/Spellcheck/Engine.lua#L1122`](../Src/Spellcheck/Engine.lua#L1122) — synchronous driver over the shared job engine: `_BeginSuggestionBuild` → `_SuggestionBuildStep` to completion → `_FinishSuggestionBuild`, producing byte-identical results to the original monolith. YAS-learned bias targets are injected as priority candidates, but only after clearing `IsWordCorrect`: targets are stored `Clean()`ed (punctuation stripped), so a learned "i'm" resurfaces as "im" and non-dictionary corrections can linger in `db.bias`; emitting them would suggest words that still flag once applied. The bias pair still boosts the real dictionary candidate via `GetBonus`.
  - `_BeginSuggestionBuild(word) → job` [`../Src/Spellcheck/Engine.lua#L1141`](../Src/Spellcheck/Engine.lua#L1141) — everything up to and including candidate-pool gathering, the scoring context, and the prefix bucketing (moved up from its original mid-sequence position: it reads only `prefixCandidates`, fixed at begin). Early-return cases (raid icons, missing dictionary/engine, empty word, cache hit) come back as `job.done = true, job.result = ...` with nothing cached, exactly as before; otherwise the job carries the pools, scoring context, sets, hashes, caps, and the resumable work list.
  - `_SuggestionBuildStep(job) → boolean` [`../Src/Spellcheck/Engine.lua#L1342`](../Src/Spellcheck/Engine.lua#L1342) — processes one slice (`SUGGESTION_SLICE_BUDGET = 200` candidates iterated) across the pool sequence: added → learned → reshuffles → phonetic → variant injection (deliberately ungated on abort, as in the original) → n-gram → pref2/pref1/other. Pool gates are evaluated when a pool is first reached; the `#out >= 100` and `dynamicCap` aborts set `job.aborted` and skip the remaining gated pools. Returns true while candidates remain.
  - `_FinishSuggestionBuild(job, isAsync) → final` [`../Src/Spellcheck/Engine.lua#L1460`](../Src/Spellcheck/Engine.lua#L1460) — the original tail verbatim: sort, shadow classification, add/ignore actions, casing mirror, compound split detection, the `PRE_SPELLCHECK_SUGGESTIONS` filter, and the cache store under the job's frozen key. The frozen key is a valid entry for the context it was computed from regardless of later rev changes (lookups under new revs simply miss it), so the background driver needs no revalidation.
  - `EditDistance` [`../Src/Spellcheck/Engine.lua#L1453`](../Src/Spellcheck/Engine.lua#L1453)
  - `FormatSuggestionLabel` [`../Src/Spellcheck/Engine.lua#L1524`](../Src/Spellcheck/Engine.lua#L1524)
- Filters run:
  - `PRE_SPELLCHECK` via `API:RunFilter`.

## Spellcheck.UI

Bound when overlay exists; reacts to text/cursor updates.

- Description: UI state machine for recolour refresh, hint, and suggestions.
- Methods:
  - `Spellcheck:GetScrollOffset() → number`: Derive the horizontal scroll offset of a single-line EditBox. ([`../Src/Spellcheck/UI.lua#L1254`](../Src/Spellcheck/UI.lua#L1254))
  - `Spellcheck:MeasureText(text) → number`: Measure text width using a FontString matching the editbox's current font and spacing. ([`../Src/Spellcheck/UI.lua#L1228`](../Src/Spellcheck/UI.lua#L1228))
  - `Spellcheck:ApplyOverlayFont(fontString, maxSize) → number`: Apply the editbox's font to a FontString, optionally clamped to maxSize. Returns the effective size. ([`../Src/Spellcheck/UI.lua#L1214`](../Src/Spellcheck/UI.lua#L1214))
  - `Spellcheck:GetCaretXOffset() → number`: Compute the X offset of the caret for tooltip positioning, clamped to the visible text area. ([`../Src/Spellcheck/UI.lua#L1187`](../Src/Spellcheck/UI.lua#L1187))
  - `Spellcheck:SetSpellcheckOffset(hintX, hintY, suggestX, suggestY) → nil`: Set manual pixel offsets for spellcheck tooltips. ([`../Src/Spellcheck/UI.lua#L571`](../Src/Spellcheck/UI.lua#L571))
  - `Bind` [`../Src/Spellcheck/UI.lua#L35`](../Src/Spellcheck/UI.lua#L35)
  - `BindMultiline` [`../Src/Spellcheck/UI.lua#L72`](../Src/Spellcheck/UI.lua#L72)
  - `UnbindMultiline` [`../Src/Spellcheck/UI.lua#L127`](../Src/Spellcheck/UI.lua#L127)
  - `UnloadAllDictionaries` [`../Src/Spellcheck/UI.lua#L162`](../Src/Spellcheck/UI.lua#L162)
  - `ApplyState` [`../Src/Spellcheck/UI.lua#L202`](../Src/Spellcheck/UI.lua#L202)
  - `OnConfigChanged` [`../Src/Spellcheck/UI.lua#L234`](../Src/Spellcheck/UI.lua#L234)
  - `OnTextChanged` [`../Src/Spellcheck/UI.lua#L245`](../Src/Spellcheck/UI.lua#L245)
  - `OnCursorChanged` [`../Src/Spellcheck/UI.lua#L286`](../Src/Spellcheck/UI.lua#L286)
  - `OnOverlayHide` [`../Src/Spellcheck/UI.lua#L324`](../Src/Spellcheck/UI.lua#L324)
  - `ScheduleRefresh` [`../Src/Spellcheck/UI.lua#L332`](../Src/Spellcheck/UI.lua#L332)
  - `Rebuild` [`../Src/Spellcheck/UI.lua#L351`](../Src/Spellcheck/UI.lua#L351)
  - `EnsureMeasureFontString` [`../Src/Spellcheck/UI.lua#L365`](../Src/Spellcheck/UI.lua#L365)
  - `EnsureSuggestionFrame` [`../Src/Spellcheck/UI.lua#L380`](../Src/Spellcheck/UI.lua#L380)
  - `SuggestionsEqual` [`../Src/Spellcheck/UI.lua#L472`](../Src/Spellcheck/UI.lua#L472)
  - `EnsureHintFrame` [`../Src/Spellcheck/UI.lua#L482`](../Src/Spellcheck/UI.lua#L482)
  - `CancelHintTimer` [`../Src/Spellcheck/UI.lua#L508`](../Src/Spellcheck/UI.lua#L508)
  - `ScheduleHintShow` [`../Src/Spellcheck/UI.lua#L520`](../Src/Spellcheck/UI.lua#L520)
  - `ShowHint` [`../Src/Spellcheck/UI.lua#L586`](../Src/Spellcheck/UI.lua#L586)
  - `HideHint` [`../Src/Spellcheck/UI.lua#L613`](../Src/Spellcheck/UI.lua#L613)
  - `UpdateHint` [`../Src/Spellcheck/UI.lua#L618`](../Src/Spellcheck/UI.lua#L618)
  - `IsSuggestionOpen` [`../Src/Spellcheck/UI.lua#L641`](../Src/Spellcheck/UI.lua#L641)
  - `IsSuggestionEligible` [`../Src/Spellcheck/UI.lua#L645`](../Src/Spellcheck/UI.lua#L645)
  - `HandleKeyDown` [`../Src/Spellcheck/UI.lua#L659`](../Src/Spellcheck/UI.lua#L659)
  - `MoveSelection` [`../Src/Spellcheck/UI.lua#L716`](../Src/Spellcheck/UI.lua#L716)
  - `RefreshSuggestionSelection` [`../Src/Spellcheck/UI.lua#L738`](../Src/Spellcheck/UI.lua#L738)
  - `OpenOrCycleSuggestions` [`../Src/Spellcheck/UI.lua#L770`](../Src/Spellcheck/UI.lua#L770)
  - `ShowSuggestions` [`../Src/Spellcheck/UI.lua#L798`](../Src/Spellcheck/UI.lua#L798)
  - `NextSuggestionsPage` [`../Src/Spellcheck/UI.lua#L936`](../Src/Spellcheck/UI.lua#L936)
  - `HideSuggestions` [`../Src/Spellcheck/UI.lua#L963`](../Src/Spellcheck/UI.lua#L963)
  - `ApplySuggestion` [`../Src/Spellcheck/UI.lua#L982`](../Src/Spellcheck/UI.lua#L982)
- Fields:
  - `HintDelay: number` ([`../Src/Spellcheck/UI.lua#L551`](../Src/Spellcheck/UI.lua#L551)).
- Callbacks fired:
  - `SPELLCHECK_SUGGESTION`, `SPELLCHECK_APPLIED`.

## Spellcheck.Recolour

Runs during `Rebuild` (same debounce cadence the old underline refresh used).

- Description: canonical-text invariant and misspelling recolour engine.
  Misspelled words are wrapped in `|cffrrggbb … |r` escapes inside the
  EditBox's own text, so the renderer owns layout (immune to scroll, resize,
  and word-wrap inaccuracy). All module logic operates on canonical
  (escape-free) text and canonical byte offsets; escapes exist only at rest
  inside the widget and `Recolour:Apply` is their sole writer.
- Methods:
  - `CanonicalText` [`../Src/Spellcheck/Recolour.lua#L80`](../Src/Spellcheck/Recolour.lua#L80)
  - `CanonicalCursorFromText` [`../Src/Spellcheck/Recolour.lua#L132`](../Src/Spellcheck/Recolour.lua#L132)
  - `CanonicalCursor` [`../Src/Spellcheck/Recolour.lua#L205`](../Src/Spellcheck/Recolour.lua#L205)
  - `CanonicalTextAndCursor` [`../Src/Spellcheck/Recolour.lua#L230`](../Src/Spellcheck/Recolour.lua#L230)
  - `ResolveColour` [`../Src/Spellcheck/Recolour.lua#L272`](../Src/Spellcheck/Recolour.lua#L272) — seam for future visibility adaptation; currently returns the configured `Spellcheck.MisspellingColour` verbatim.
  - `ColourPrefix` [`../Src/Spellcheck/Recolour.lua#L283`](../Src/Spellcheck/Recolour.lua#L283)
  - `BuildDisplayText` [`../Src/Spellcheck/Recolour.lua#L304`](../Src/Spellcheck/Recolour.lua#L304)
  - `ToDisplayCursor` [`../Src/Spellcheck/Recolour.lua#L336`](../Src/Spellcheck/Recolour.lua#L336)
  - `Apply` [`../Src/Spellcheck/Recolour.lua#L438`](../Src/Spellcheck/Recolour.lua#L438) — diff-before-SetText is the recursion loop-breaker and caret-stability guarantee.
  - `Clear` [`../Src/Spellcheck/Recolour.lua#L480`](../Src/Spellcheck/Recolour.lua#L480)
  - `Invalidate` [`../Src/Spellcheck/Recolour.lua#L500`](../Src/Spellcheck/Recolour.lua#L500)
- Invariants:
  - Outgoing text is stripped at `Chat:SendPosts` entry and at Blizzard
    handoff writes; drafts/history are always stored canonical.

## Spellcheck.YAS

Initialised from `Spellcheck:Init` when present.

- Description: Adaptive learning model for frequency/bias and auto-promote.
- Fields:
  - `Spellcheck.YAS: table` ([`../Src/Spellcheck/Adaptive.lua#L8`](../Src/Spellcheck/Adaptive.lua#L8)).
- Locale store shape (`_G.YapperDB.SpellcheckLearned[locale]`):
  - `freq[word] = { c, t }` — usage count and last-seen timestamp.
  - `bias["typo:correction"] = { c, t, u }` — direct correction preference, count, timestamp, utility weight.
  - `phBias["phoneticHash:correction"] = { c, t }` — generalised phonetic correction memory.
  - `negBias["typo:word"] = { c, t, u }` — rejected suggestion penalties; penalty decays exponentially with age (~30-day half-life).
  - `rejected[word] = { t }` — words the user unlearned via the toast; blocks organic auto-promotion for ~30 days (`REJECT_BLOCK_AGE`). Explicit Add-to-Dictionary lifts it via `YAS:ClearReject`.
  - `auto[word] = { c, t }` — repeated uncorrected words pending auto-promotion.
  - `intent[token] = { c, t, sentUnchanged, waived, accepted, corrected, lastSeen, pinned? }` — per-token intent evidence. `pinned` is set by explicit user actions (Add to Dictionary → `INTENTIONAL`, Ignore Word → `WAIVER`) and by auto-promotion; pinned records are immune to pruning.
  - `intentCount: number` — cached count of `intent` entries.
  - `bigram[prev][next] = { c, t }` — context transitions between sane tokens; sentence-initial words use the `"<s>"` pseudo-token.
  - `bigramCount: number` — cached total transition count.
  - `errProfile = { ops, conf }` — habitual error classes (`transpose`/`substitute`/`insert`/`delete`/`other` counts) plus byte-level confusion pairs (`"o>a"`).
  - `autoCount: number` — cached count of `auto` entries (maintained for O(1) cap checks).
  - `negBiasCount: number` — cached count of `negBias` entries.
  - `total: number` — tracked unique vocabulary size for frequency-cap enforcement.
  ([`../Src/Spellcheck/Adaptive.lua#L63-L100`](../Src/Spellcheck/Adaptive.lua#L63-L100)).
- Methods:
  - `YAS:GetAutoCap() → number`: Returns the maximum number of entries tracked in the `auto` table before low-scoring ones are pruned. Configurable via `YASAutoCap`; default 500, min 50, max 5000. ([`../Src/Spellcheck/Adaptive.lua#L169`](../Src/Spellcheck/Adaptive.lua#L169))
  - `YAS:GetNegBiasCap() → number`: Returns the maximum number of `negBias` rejection-pair entries before low-scoring ones are pruned. Configurable via `YASNegBiasCap`; default 500, min 100, max 10000. ([`../Src/Spellcheck/Adaptive.lua#L162`](../Src/Spellcheck/Adaptive.lua#L162))
  - `YAS:Export() → nil`: Export current learned data for a locale as a text block. ([`../Src/Spellcheck/Adaptive.lua#L2152`](../Src/Spellcheck/Adaptive.lua#L2152))
  - `YAS:GetBiasTargets() → nil`: Returns a list of candidate words that have been learned as corrections for the given typo. ([`../Src/Spellcheck/Adaptive.lua#L1389`](../Src/Spellcheck/Adaptive.lua#L1389))
  - `YAS:EnsureFreqSorted() → nil`: Ensures the frequency-sorted index is up-to-date, rebuilding if dirty. ([`../Src/Spellcheck/Adaptive.lua#L532`](../Src/Spellcheck/Adaptive.lua#L532))
  - `IsEnabled() → boolean`: Returns true if YAS is enabled in the configuration. ([`../Src/Spellcheck/Adaptive.lua#L132`](../Src/Spellcheck/Adaptive.lua#L132))
  - `YAS:GetFreqCap()` ([`../Src/Spellcheck/Adaptive.lua#L122`](../Src/Spellcheck/Adaptive.lua#L122))
  - `YAS:GetBiasCap()` ([`../Src/Spellcheck/Adaptive.lua#L129`](../Src/Spellcheck/Adaptive.lua#L129))
  - `YAS:GetAutoThreshold()` ([`../Src/Spellcheck/Adaptive.lua#L136`](../Src/Spellcheck/Adaptive.lua#L136))
  - `YAS:GetIntentCap() → number` ([`../Src/Spellcheck/Adaptive.lua#L176`](../Src/Spellcheck/Adaptive.lua#L176)) — cap on `intent` records; configurable via `YASIntentCap`, default 1000, min 100, max 10000.
  - `YAS:GetBigramCap() → number` ([`../Src/Spellcheck/Adaptive.lua#L184`](../Src/Spellcheck/Adaptive.lua#L184)) — cap on bigram transitions; configurable via `YASBigramCap`, default 2000, min 200, max 20000.
  - `YAS:RecordExposure(word, locale)` ([`../Src/Spellcheck/Adaptive.lua#L699`](../Src/Spellcheck/Adaptive.lua#L699)) — session-only exposure credit: the suggestion popup is visible for this token now. Consumed by the next `RecordIgnored` for the same token; stale entries (>30s or >200 tracked) are dropped opportunistically.
  - `YAS:GetIntent(word, locale) → "ACCIDENT"|"WAIVER"|"INTENTIONAL"|nil` ([`../Src/Spellcheck/Adaptive.lua#L929`](../Src/Spellcheck/Adaptive.lua#L929)) — classify a token. Order: pin → any correction evidence (ACCIDENT) → ≥3 consistent unchanged sends (INTENTIONAL) → seen-and-sent-unchanged (WAIVER) → unclassified.
  - `YAS:PinIntent(word, class, locale)` ([`../Src/Spellcheck/Adaptive.lua#L734`](../Src/Spellcheck/Adaptive.lua#L734)) — permanent intent pin from explicit user actions.
  - `YAS:PruneBigrams(limit, locale)` ([`../Src/Spellcheck/Adaptive.lua#L1258`](../Src/Spellcheck/Adaptive.lua#L1258)) — evicts lowest-scored transitions to ~90% of the cap; empty buckets are dropped.
  - `YAS:StartConsolidation(locale)` / `YAS:_ConsolidationStep()` ([`../Src/Spellcheck/Adaptive.lua#L1305`](../Src/Spellcheck/Adaptive.lua#L1305)) — chunked background maintenance (≤200 entries/tick): halves cold counts (30d+), evicts stale unclassified intent (60d+), prunes bigrams/confusion pairs to cap. `C_Timer`-driven in-game; `_ConsolidationStep` is directly callable for deterministic tests.
  - `YAS:Init()` ([`../Src/Spellcheck/Adaptive.lua#L212`](../Src/Spellcheck/Adaptive.lua#L212)) — parks flat pre-partition data under `_legacy`; the first real locale partition folds it in via merge.
  - `YAS:GetLocaleDB(locale, noCreate)` ([`../Src/Spellcheck/Adaptive.lua#L245`](../Src/Spellcheck/Adaptive.lua#L245)) — nil locale resolves to the active spellcheck locale; pre-locale writes park under `_pending`. Read hot paths pass `noCreate=true` so lookups never allocate SavedVars tables. Stranded partitions (`_legacy`, `enBASE`, `enBase`, `_pending`) merge into the first real locale that asks.
  - `YAS:EnsureFreqSorted(locale)` ([`../Src/Spellcheck/Adaptive.lua#L306`](../Src/Spellcheck/Adaptive.lua#L306))
  - `YAS:IsSaneWord(w, locale)` ([`../Src/Spellcheck/Adaptive.lua#L338`](../Src/Spellcheck/Adaptive.lua#L338)) — consonant-cluster, keyboard-smash, engine veto, then an n-gram anchor against `"ngramIndex" .. GetNgramN()` (dynamic index name; check skipped while the index is absent during LOD).
  - `YAS:RecordUsage(text, locale)` ([`../Src/Spellcheck/Adaptive.lua#L563`](../Src/Spellcheck/Adaptive.lua#L563)) — records freq plus `prev→next` bigram transitions (only between sane tokens; `<s>` marks openers); bumps `db._rev` on any scoring-relevant write.
  - `YAS:RecordSelection(typo, correction, utilityGain, locale)` ([`../Src/Spellcheck/Adaptive.lua#L460`](../Src/Spellcheck/Adaptive.lua#L460))
  - `YAS:RecordImplicitCorrection(typo, correction, candidates, locale)` ([`../Src/Spellcheck/Adaptive.lua#L539`](../Src/Spellcheck/Adaptive.lua#L539))
  - `YAS:RecordRejection(typo, candidates, locale)` ([`../Src/Spellcheck/Adaptive.lua#L628`](../Src/Spellcheck/Adaptive.lua#L628)) — bumps `db._rev` on negBias writes. On an `INTENTIONAL` token the rejection is waiver evidence only — no `negBias` is written ("stop suggesting" semantics).
  - `YAS:RecordIgnored(word, locale)` ([`../Src/Spellcheck/Adaptive.lua#L664`](../Src/Spellcheck/Adaptive.lua#L664)) — gated by `IsEnabled()` like every other entry point; decrements `autoCount` on promotion. Auto-promotion additionally requires the token to classify `INTENTIONAL` — a correction event anywhere in the token's history blocks promotion permanently.
  - `YAS:GetBonus(cand, typo, typoPhHash, locale, prevWord)` ([`../Src/Spellcheck/Adaptive.lua#L1090`](../Src/Spellcheck/Adaptive.lua#L1090))
  - `YAS:Prune(tableName, limit, locale)` ([`../Src/Spellcheck/Adaptive.lua#L816`](../Src/Spellcheck/Adaptive.lua#L816))
  - `YAS:Reset(locale)` ([`../Src/Spellcheck/Adaptive.lua#L861`](../Src/Spellcheck/Adaptive.lua#L861))
  - `YAS:GetDataSummary(locale)` ([`../Src/Spellcheck/Adaptive.lua#L877`](../Src/Spellcheck/Adaptive.lua#L877))
  - `YAS:ClearSpecificUsage(usageType, key, locale)` ([`../Src/Spellcheck/Adaptive.lua#L970`](../Src/Spellcheck/Adaptive.lua#L970)) — supports `freq`/`bias`/`auto`/`phBias`/`negBias`; maintains cached counters and bumps `_rev` for scoring-relevant tables.
- Score model:
  - `GetBonus` sums six feature terms — `freqBonus`, `biasBonus`, `phBonus`, `negBias` penalty, `bigramBonus` (context: candidate follows the observed prev→next transition), `errAffinity` (candidate's required edit matches the user's habitual error class) — each as `WEIGHT_i * f_i * m_i`. The `negBias` penalty is time-decayed: `penalty × 1/(ageDays/30 + 1)`, halving roughly every 30 days. The suggestion cache key includes the normalised `prevWord` so context-sensitive scoring cannot collide across contexts.
  - Learned scorer (`db.model`): the per-feature multipliers `m_i` start at 1.0 (= frozen WEIGHTS behaviour) and get bounded perceptron updates — `RecordSelection` reinforces the accepted candidate's feature vector, `RecordRejection` dampens rejected candidates (≤5 per call). `lr = 0.02 / (1 + updates/500)`, multipliers clamped to [0.25, 4.0]. `FeatureVector` is shared between scoring and updates so both paths agree exactly.
  - Self-eval: a YAS-surfaced pick (`utilityGain > 0`) is remembered in the session-only `YAS._lastPromoted` map; if the same token is later manually re-corrected to a *different* word it counts as `retypeAfterPromoted`. Once ≥20 promoted picks have a ≥40% re-correction ratio, all multipliers regress halfway toward 1.0 and the eval counters reset — the model's own circuit breaker against overreach.
- Autocorrect decision machinery:
  - `YAS:ClassifySuggestion(typo, candidate, locale, prevWord)` returns `{ suggestion, confidence, tier, vetoReasons }`. Tiers: `AUTO` (≥0.8 conf, no vetoes), `SUGGEST` (≥0.4), `OFFER`, `SUPPRESS` (INTENTIONAL/WAIVER intent is a permanent hard veto). Confidence mixes learned evidence (bias/freq/phonetic/bigram, minus a decaying `negBias` rejection penalty) with `MechanicalTypoPrior` — a cold-start prior that pushes clean single-op edits (adjacent transposition, single insert/delete/substitute on 4+ char words) to AUTO with no history. When the engine ships `KBLayouts`, the substitution prior is gated on key adjacency under the active layout: adjacent swapped keys keep the full prior, distant keys get a weaker signal instead (doign->doing stays AUTO; doign->deign does not). Engine `Autocorrect.AutocorrectVeto`/`MaxConfidence` are honoured; a hot re-correction ratio suspends AUTO. `Spellcheck.Autocorrect` applies only `AUTO`-tier results.
  - `YAS:ShadowClassify(typo, candidate, locale, prevWord)` — opt-in via `Config.Spellcheck.YASAutocorrectShadow`; classifies and appends to a bounded `db.autocorrLog` ring (50 entries). Called for the top candidate in `Spellcheck.Engine`'s suggestion path.
  - `YAS:PushUndo(entry)`/`YAS:PopUndo()`/`YAS:PeekUndo()` — session-only LIFO ring (50) of revertable applied corrections; `PeekUndo` lets a toast validate it still targets the newest correction before reverting. ([`../Src/Spellcheck/Adaptive.lua#L1485`](../Src/Spellcheck/Adaptive.lua#L1485), [`../Src/Spellcheck/Adaptive.lua#L1516`](../Src/Spellcheck/Adaptive.lua#L1516)).
  - `YAS:RecordAutoReject(typo, correction, locale)` ([`../Src/Spellcheck/Adaptive.lua#L1532`](../Src/Spellcheck/Adaptive.lua#L1532)) — the user reverted an applied autocorrection: intent `corrected` bump on the typo (halves that pair's future confidence via `veto.recentRecorrect`), `negBias` on the pair, `retypeAfterPromoted` self-eval credit, and a negative model update. A later manual pick of the same pair via `RecordSelection` (suggestion click or implicit retype) clears the `negBias` entry and the session suppression — the pair returns to AUTO eligibility.
  - `YAS:UnlearnWord(word, locale)` ([`../Src/Spellcheck/Adaptive.lua#L1590`](../Src/Spellcheck/Adaptive.lua#L1590)) — forget a learned word entirely: removes it from `AddedWords`, `freq` and `auto`, then stamps `db.rejected` so organic learning can't re-promote it for ~30 days.
  - `YAS:ClearReject(word, locale)` ([`../Src/Spellcheck/Adaptive.lua#L1625`](../Src/Spellcheck/Adaptive.lua#L1625)) — lifts an Unlearn block; called by `Spellcheck:AddUserWord`.
- Learning entry points:
  - `Chat:DirectSend` records usage and ignored-word counts ([`../Src/Chat.lua#L199-L215`](../Src/Chat.lua#L199-L215)).
  - `Spellcheck.UI` records explicit suggestion picks/rejections ([`../Src/Spellcheck/UI.lua#L869-L962`](../Src/Spellcheck/UI.lua#L869-L962)).
  - `Spellcheck.Engine` records implicit corrections from retyped trace words ([`../Src/Spellcheck/Engine.lua#L236-L238`](../Src/Spellcheck/Engine.lua#L236-L238)).
- Invariants / safeguards:
  - `IsSaneWord` gates noisy tokens before learning; pruning preserves highest relevance entries by count/utility/recency score; caps/thresholds are clamped from config (`YASEnabled`, `YASFreqCap`, `YASBiasCap`, `YASNegBiasCap`, `YASAutoThreshold`, `YASAutoCap`) ([`../Src/Spellcheck/Adaptive.lua#L130-L170`](../Src/Spellcheck/Adaptive.lua#L130-L170), [`../Src/Spellcheck/Adaptive.lua#L269-L310`](../Src/Spellcheck/Adaptive.lua#L269-L310), [`../Src/Core.lua#L217-L224`](../Src/Core.lua#L217-L224)).
- Callbacks fired:
  - `YAS_WORD_LEARNED` (deprecated `YALLM_WORD_LEARNED` is automatically aliased to this event).

## Spellcheck.Autocorrect

Editing-stage autocorrect; opt-in via `Config.Spellcheck.AutocorrectEnabled` (requires spellcheck + YAS). Driven from `Spellcheck:OnTextChanged` — works identically in the single-line overlay and the multiline editor because both rebind `Spellcheck.EditBox`.

- Description: Applies `AUTO`-tier corrections the moment a word is completed by a commit/close boundary; tracks every applied correction for reversion.
- Methods:
  - `Autocorrect:IsEnabled()` [`../Src/Spellcheck/Autocorrect.lua#L55`](../Src/Spellcheck/Autocorrect.lua#L55) — config flag + spellcheck + YAS enabled.
  - `Autocorrect:OnUserTextChanged(editBox, text, cursor) → boolean` [`../Src/Spellcheck/Autocorrect.lua#L92`](../Src/Spellcheck/Autocorrect.lua#L92) — runs before the boundary check on every user edit. Stateless backspace-revert detection: recognises "the stored post-apply text minus its boundary byte, caret at `eApplied`" rather than an armed flag, so WoW's `OnCursorChanged`/`OnTextChanged` ordering cannot break it.
  - `Autocorrect:OnBoundaryCommit(editBox, text, cursor)` [`../Src/Spellcheck/Autocorrect.lua#L113`](../Src/Spellcheck/Autocorrect.lua#L113) — evaluates the word before a `"commit"`/`"close"` boundary. Two structural fixes run ahead of fuzzy matching: a stray-space join (the committed fragment and the previous fragment are both non-words separated by exactly one space, and their concatenation is a word or decomposes into exactly one two-word split — "whe nthere" -> "when there") and a missing-space split (an unambiguous `kind = "split"` candidate from `GetSuggestions` — "helloworld" -> "hello world"). Ambiguous decompositions are left to the popup. Space fixes additionally pass `_SpaceFixPermitted`, a certainty gate: with no learned opposition the structural case applies, but a source token the user demonstrably sends (freq > 2) or a pair carrying negBias demands pair-specific support — a learned `db.bias` pair or ACCIDENT intent on a source token — else it abstains. Otherwise the top five word candidates go through `YAS:ClassifySuggestion`, applying the highest-confidence AUTO (ties keep dictionary rank). Guards: slash commands, mid-word boundaries (the byte after the boundary must be non-word/EOL), already-correct words, ignored words, INTENTIONAL/WAIVER intent on any involved fragment, suppressed pairs (skipped per-candidate). Temporarily lends `Spellcheck.ActiveRange`/`EditBox` to the call so bigram context and the suggestion-cache key match the panel's.
  - `Autocorrect:LiveCorrectionAt(editBox, s, e) → corr|nil` [`../Src/Spellcheck/Autocorrect.lua#L65`](../Src/Spellcheck/Autocorrect.lua#L65) — newest un-reverted correction overlapping a word range; lets `UpdateActiveWord` keep a corrected word "active" so the suggestion popup can offer `Restore "<original>"` (entry `kind = "revert"`).
  - `Autocorrect:RevertCorrection(editBox, corr, source) → boolean` [`../Src/Spellcheck/Autocorrect.lua#L405`](../Src/Spellcheck/Autocorrect.lua#L405) — validates the applied word still sits at its recorded range (a drifted edit refuses), splices the original back, preserves the caret when it sat past the correction, then `_FlagReverted` (session pair suppression + `YAS:RecordAutoReject`).
  - `Autocorrect:OnUndo(editBox, prevText, restoredText)` [`../Src/Spellcheck/Autocorrect.lua#L314`](../Src/Spellcheck/Autocorrect.lua#L314) — called by `History:Undo`; an exact `after → before` transition flags the correction reverted.
  - `Autocorrect:UndoByToast(entry) → boolean` [`../Src/Spellcheck/Autocorrect.lua#L482`](../Src/Spellcheck/Autocorrect.lua#L482) — toast Undo; refuses unless `YAS:PeekUndo()` still returns this entry, so a stale card can't pop a newer correction.
  - `Autocorrect:ClearSuppression(typo, correction)` [`../Src/Spellcheck/Autocorrect.lua#L305`](../Src/Spellcheck/Autocorrect.lua#L305) — lifts the session suppression for a pair; called by `YAS:RecordSelection` when the user manually re-corrects a reverted pair.
- Fields:
  - `_corrections` — session ring (cap 20) of live corrections `{box, s, eApplied, original, applied, before, after, undoEntry, reverted, time}`.
  - `_suppressed` — `"typo\0correction"` set; a reverted pair never re-applies for the rest of the session unless the user manually picks the same correction again (which also clears the `negBias` entry).
- Callbacks fired:
  - `AUTOCORRECT_APPLIED`.

## IconGallery

Lazy-created; used by spellcheck/autocomplete edit flows and public API.

- Description: Raid icon picker popup and selection callbacks.
- Methods:
  - `Init` ([`../Src/IconGallery.lua#L18`](../Src/IconGallery.lua#L18))
  - `Show` ([`../Src/IconGallery.lua#L77`](../Src/IconGallery.lua#L77))
  - `Hide` ([`../Src/IconGallery.lua#L107`](../Src/IconGallery.lua#L107))
  - `Filter` ([`../Src/IconGallery.lua#L119`](../Src/IconGallery.lua#L119))
  - `Select` ([`../Src/IconGallery.lua#L145`](../Src/IconGallery.lua#L145))
  - `HandleKeyDown` ([`../Src/IconGallery.lua#L179`](../Src/IconGallery.lua#L179))
  - `_GetIconMeta` ([`../Src/IconGallery.lua#L222`](../Src/IconGallery.lua#L222))
  - `OnTextChanged` ([`../Src/IconGallery.lua#L233`](../Src/IconGallery.lua#L233))
- Callbacks fired:
  - `ICON_GALLERY_SHOW`, `ICON_GALLERY_HIDE`, `ICON_GALLERY_SELECT`.

## EditBox
- Methods:
  - `EditBox:ResolveWhisperTarget(chatType, source, fallback) → any target, boolean isSecure`: Resolve a whisper send target for reply-keybind compositions. Typed slash selections (`/w`, `/r`, `/r2`, channel commands) keep their resolved compose target. For character whispers the remembered Blizzard last-tell/told value is accepted only when there is no usable selected target or it matches exactly — differently qualified realm names (e.g. `Alice-RealmA` vs `Alice-RealmB`) are never collapsed. For BN_WHISPER the remembered `|K` token/secret is recovered via `BNet_GetBNetIDAccount` into a numeric account ID (unchanged). `isSecure` means Blizzard-sourced, not guaranteed untainted execution. Returns `(fallback, false)` when Blizzard has no matching remembered value or it differs from the selected target. ([`../Src/EditBox.lua#L523`](../Src/EditBox.lua#L523))
  - `EditBox:ResolveWhisperFrameTarget(chatFrame) → string|nil chatType, any target`: Resolve a temporary whisper tab's routing into a Yapper-usable pair. Plain chatTargets pass through SanitizeTarget; BN_WHISPER tabs carrying a `|K`-protected token or secret chatTarget are recovered via `BNet_GetBNetIDAccount` as a numeric account ID, which `Router:Send` consumes directly. ([`../Src/EditBox.lua#L588`](../Src/EditBox.lua#L588))
  - `EditBox:GetActiveEditor() → table|nil`: Return Yapper's currently visible chat editor, preferring multiline while it is open and falling back to the single-line overlay. `IsShown` reads go through `Utils:SafeWidgetBoolean` so a secret result under enforced addon restrictions fails closed (treated as hidden) instead of erroring on the boolean test. ([`../Src/EditBox.lua#L102`](../Src/EditBox.lua#L102))
  - `EditBox:IsChatTypeAvailable(chatType) → boolean`: Check if a chat type is currently available (e.g., in a guild, in a raid). ([`../Src/EditBox.lua#L840`](../Src/EditBox.lua#L840))
  - `EditBox:GetResolvedChatType(ct) → string`: Smartly switch from Party/Raid to Instance if the Home group is missing. ([`../Src/EditBox.lua#L818`](../Src/EditBox.lua#L818))
  - `EditBox:RegisterKeybindOverrides() → nil`: Register keybind overrides when timing is safe. ([`../Src/EditBox.lua#L939`](../Src/EditBox.lua#L939))
  - `EditBox:InitKeybinds() → nil`: Initialize keybind override system. ([`../Src/EditBox.lua#L929`](../Src/EditBox.lua#L929))
  - `EditBox:UpdateFocusOverride() → nil`: Centralize focus override updating. Sets/clears CHAT_FOCUS_OVERRIDE ([`../Src/EditBox.lua#L117`](../Src/EditBox.lua#L117))
  - `YapperTable.InstallCompatMethods(box) → nil`: Installs Blizzard chat-box compatibility methods and stubs on the overlay editbox so addons can query `GetChatType`, `GetChannelTarget`, `GetTellTarget`, `GetLanguage`, `GetAttribute`, and parity fields without nil-crashes. Also sets `box.disableActivate` (keeps `ActivateChat`/`SetLastActiveWindow` -- and therefore `LAST_ACTIVE_CHAT_EDIT_BOX` -- off our boxes) and installs a `Hide` post-hook that re-shows the widget, since its visibility is owned by the parent frame. ([`../Src/EditBoxCompat.lua#L32`](../Src/EditBoxCompat.lua#L32))
  - `box.UpdateHeader`: no-op stub installed by InstallCompatMethods to prevent nil-method crashes from Blizzard's chat-frame utility. ([`../Src/EditBoxCompat.lua#L75`](../Src/EditBoxCompat.lua#L75))
  - `box.SetFocusRegionsShown`: no-op stub installed by `InstallCompatMethods`. ([`../Src/EditBoxCompat.lua#L32`](../Src/EditBoxCompat.lua#L32))
  - `box.UpdateNewcomerEditBoxHint`: no-op stub installed by `InstallCompatMethods`. ([`../Src/EditBoxCompat.lua#L32`](../Src/EditBoxCompat.lua#L32))
  - `box:ParseText(send) → nil`: Execute slash lines through Yapper's forwarding path while leaving plain text for Blizzard's SendText dispatch. ([`../Src/EditBoxCompat.lua#L153`](../Src/EditBoxCompat.lua#L153))
  - `box:GetAttribute() → nil`: No description provided. ([`../Src/EditBoxCompat.lua#L46`](../Src/EditBoxCompat.lua#L46))
  - `box:GetLanguage() → nil`: No description provided. ([`../Src/EditBoxCompat.lua#L44`](../Src/EditBoxCompat.lua#L44))
  - `box:GetTellTarget() → nil`: No description provided. ([`../Src/EditBoxCompat.lua#L42`](../Src/EditBoxCompat.lua#L42))
  - `box:GetChannelTarget() → nil`: No description provided. ([`../Src/EditBoxCompat.lua#L40`](../Src/EditBoxCompat.lua#L40))
  - `box:GetChatType() → nil`: No description provided. ([`../Src/EditBoxCompat.lua#L38`](../Src/EditBoxCompat.lua#L38))

Overlay root; hooked on `PLAYER_ENTERING_WORLD` via `HookAllChatFrames`.

- Description: Core overlay state and high-level editbox operations.
- Fields:
  - Runtime frames/state: `Overlay` [`../Src/EditBox.lua#L25`](../Src/EditBox.lua#L25)
  - Runtime frames/state: `OverlayEdit` [`../Src/EditBox.lua#L26`](../Src/EditBox.lua#L26)
  - Runtime frames/state: `ChannelLabel` [`../Src/EditBox.lua#L27`](../Src/EditBox.lua#L27)
  - Runtime frames/state: `LabelBg` [`../Src/EditBox.lua#L28`](../Src/EditBox.lua#L28)
  - Runtime frames/state: `OrigEditBox` [`../Src/EditBox.lua#L32`](../Src/EditBox.lua#L32)
  - Runtime frames/state: `ChatType` [`../Src/EditBox.lua#L33`](../Src/EditBox.lua#L33)
  - Runtime frames/state: `Language` [`../Src/EditBox.lua#L34`](../Src/EditBox.lua#L34)
  - Runtime frames/state: `Target` [`../Src/EditBox.lua#L35`](../Src/EditBox.lua#L35)
  - Runtime frames/state: `ChannelName` [`../Src/EditBox.lua#L36`](../Src/EditBox.lua#L36)
  - State tables: `HookedBoxes`, `LastUsed`, `ReplyQueue`, `_attrCache` ([`../Src/EditBox.lua#L30-L40`](../Src/EditBox.lua#L30-L40), [`../Src/EditBox.lua#L41`](../Src/EditBox.lua#L41)).
  - History pointers: `HistoryIndex` [`../Src/EditBox.lua#L38`](../Src/EditBox.lua#L38)
  - History pointers: `HistoryCache` [`../Src/EditBox.lua#L39`](../Src/EditBox.lua#L39)
  - History pointers: `HistoryDraft` [`../Src/EditBox.lua#L40`](../Src/EditBox.lua#L40) — stashed in-progress text, restored when navigating back past the newest entry
  - `_lockdown` *private by convention; do not rely on* ([`../Src/EditBox.lua#L44-L56`](../Src/EditBox.lua#L44-L56)).
  - Internal constants/closures exported for submodules (`_UserBypassingYapper`, `_SetUserBypassingYapper`, `_BypassEditBox`, `_SetBypassEditBox`, `_SLASH_MAP`, `_TAB_CYCLE`, `_LABEL_PREFIXES`, `_GROUP_CHAT_TYPES`, `_CHATTYPE_TO_OVERRIDE_KEY`, `_REPLY_QUEUE_MAX`) *private by convention; do not rely on* ([`../Src/EditBox.lua#L329-L338`](../Src/EditBox.lua#L329-L338)).
  - Internal helper exports: `IsWhisperSlashPrefill` [`../Src/EditBox.lua#L607`](../Src/EditBox.lua#L607)
  - Internal helper exports: `ExtractRegionalWhisperTarget` — port of Blizzard's `ExtractTellTarget` for `RegionalUniqueNamesEnabled()` clients (WoW: Forever); resolves "First Last"/"First-Last" targets by longest autocomplete-matching prefix and returns nil while the surname is still being typed [`../Src/EditBox.lua#L280`](../Src/EditBox.lua#L280)
  - Internal helper exports: `ParseWhisperSlash` — one-token target on retail; delegates to `ExtractRegionalWhisperTarget` when regional unique names are enabled [`../Src/EditBox.lua#L608`](../Src/EditBox.lua#L608)
  - Internal helper exports: `GetLastTellTargetInfo` — returns chatType and name of the last person who whispered *you* [`../Src/EditBox.lua#L611`](../Src/EditBox.lua#L611)
  - Internal helper exports: `GetLastToldTargetInfo` — returns chatType and name of the last person *you* whispered (outgoing). Uses `ChatFrameUtil.GetLastToldTarget`; stays in sync with both Yapper and Blizzard sends. [`../Src/EditBox.lua#L391`](../Src/EditBox.lua#L391)
  - Internal helper exports: `SetFrameFillColour` [`../Src/EditBox.lua#L613`](../Src/EditBox.lua#L613)
- Methods:
  - `ClearLockdownState` ([`../Src/EditBox.lua#L80`](../Src/EditBox.lua#L80))
  - `AddReplyTarget` ([`../Src/EditBox.lua#L154`](../Src/EditBox.lua#L154))
  - `NextReplyTarget` ([`../Src/EditBox.lua#L179`](../Src/EditBox.lua#L179))
  - `OpenBlizzardChat` ([`../Src/EditBox.lua#L619`](../Src/EditBox.lua#L619))
  - `SetOnSend` ([`../Src/EditBox.lua#L862`](../Src/EditBox.lua#L862))
  - `EditBox:SyncLanguageFromNative(blizzEditBox) → boolean`: Reconcile languageID changes made directly by Blizzard or another addon with Yapper's active and persisted language state. ([`../Src/EditBox.lua#L870`](../Src/EditBox.lua#L870))
  - `SetPreShowCheck` ([`../Src/EditBox.lua#L924`](../Src/EditBox.lua#L924))
- Invariants:
  - Overlay behaviour valid only after `HookAllChatFrames()` has run.
- Known external issue (Retail 12.1+, dedicated whisper windows): when
  `whisperMode` is `popout`/`popout_and_inline`, Blizzard creates temporary
  whisper windows (`ChatFrameN`) inside whichever execution context opened
  them. A window created inside our tainted send chain writes
  `dedicatedWindows`/`windowList`/tab-alerting state tainted; later
  `MessageEventHandler` dispatches that read that state run tainted and
  then hard-fail on secret whisper args (`gsub`/`strlower` on `msg`,
  `chatTarget`, `chanSender`) and `DisallowTaintedAccess` tables
  (`alertingTabs`). Symptom: whispers drop silently, `/r` breaks, tab
  flashes error — for every chat addon, not just Yapper. Inline whisper
  mode avoids the whole surface. `EditBoxCompat.lua` ends with a
  once-per-session `YAPPER_WHISPER_MODE_WARNING` popup gated on
  `YapperDB.WhisperModeWarningDismissed`.

## EditBox.SkinProxy

Attached during overlay show lifecycle.

- Description: Keeps Blizzard's native editbox skin visible underneath the Yapper overlay.
- Methods:
  - `EditBox:EnsureProxyHeaderHidden() → nil`: Re-hide Blizzard header/prompt elements after native header updates. ([`../Src/EditBox/SkinProxy.lua#L24`](../Src/EditBox/SkinProxy.lua#L24))
  - `EditBox:ApplyProxyMode() → nil`: Activate proxy mode and preserve the original editbox state. ([`../Src/EditBox/SkinProxy.lua#L42`](../Src/EditBox/SkinProxy.lua#L42))
  - `EditBox:RestoreProxyMode() → nil`: Restore the original editbox to the state found before proxy mode. ([`../Src/EditBox/SkinProxy.lua#L115`](../Src/EditBox/SkinProxy.lua#L115))

## EditBox.Overlay

Used by `EditBox:Show` to create and refresh frame contents.

- Description: Overlay frame creation and label/font rendering helpers.
- Fields:
  - `_RefreshOverlayVisuals`, `_ApplyShadowTint`, `_ResolveChannelName`, `_BuildLabelText`, `_GetLabelUsableWidth`, `_ResetLabelToBaseFont`, `_TruncateLabelToWidth`, `_FitLabelFontToWidth`, `_UpdateLabelBackgroundForText` *private by convention; do not rely on* ([`../Src/EditBox/Overlay.lua#L801-L809`](../Src/EditBox/Overlay.lua#L801-L809)).
- Methods:
  - `EditBox:ShowRecoverHint() → nil`: One-shot session hint shown when a draft is discarded on ESC while `RecoverOnEscape` is off; shares the hint frame via `_PresentHint` ([`../Src/EditBox/Overlay.lua#L557`](../Src/EditBox/Overlay.lua#L557))
  - `EditBox:ShowMultilineHint() → nil`: Show the onboarding hint once during the current session and let it fade ([`../Src/EditBox/Overlay.lua#L542`](../Src/EditBox/Overlay.lua#L542))
  - `EditBox:CreateMultilineHint() → nil`: Create the non-interactive hint frame lazily, using UIParent as its parent ([`../Src/EditBox/Overlay.lua#L509`](../Src/EditBox/Overlay.lua#L509))
  - `EditBox:HideMultilineHint() → nil`: Cancel and hide the session-only multiline onboarding hint. ([`../Src/EditBox/Overlay.lua#L493`](../Src/EditBox/Overlay.lua#L493))
  - `EditBox:CreateOverlay() → nil` ([`../Src/EditBox/Overlay.lua#L698`](../Src/EditBox/Overlay.lua#L698)).

## EditBox.Handlers

Bound by `SetupOverlayScripts` when overlay is created.

- Description: Input handlers for Enter/Tab/history/channel switching.
- Methods:
  - `SetupOverlayScripts` ([`../Src/EditBox/Handlers.lua#L44`](../Src/EditBox/Handlers.lua#L44)).
  - `ResetLockdownIdleTimer` ([`../Src/EditBox/Handlers.lua#L1261`](../Src/EditBox/Handlers.lua#L1261)).
- Callbacks fired:
  - `EDITBOX_CHANNEL_CHANGED` (via downstream hooks).

## Hooks.Hub

Shared locals hub for all EditBox hook modules.

- Description: Centralizes shared locals pattern via `YapperTable.EditBoxHooksCore`.
- File: [`../Src/Hooks/Hub.lua`](../Src/Hooks/Hub.lua)

## Hooks.ShowHide

Show/hide lifecycle and overlay management.

- Description: Show(), Hide(), HandoffToBlizzard(), ApplyConfigToLiveOverlay().
- File: [`../Src/Hooks/ShowHide.lua`](../Src/Hooks/ShowHide.lua)
- Methods:
  - `EditBox:RecordFallbackSend(editBox) → nil`: Record a message sent through Blizzard's native editbox during lockdown, bypass, or handoff fallback into persistent history. ([`../Src/Hooks/ShowHide.lua#L1144`](../Src/Hooks/ShowHide.lua#L1144))
  - `EditBox:RetargetOpenWhisper(target, blizzBox, chatType) → boolean`: Retarget the already-open overlay onto an external transient whisper; supports character names and numeric Battle.net account IDs. ([`../Src/Hooks/ShowHide.lua#L1095`](../Src/Hooks/ShowHide.lua#L1095))
  - `EditBox:IsNativeChatEditBox(eb) → boolean`: True only for Blizzard's native ChatFrameN editboxes (never our overlay). ([`../Src/Hooks/ShowHide.lua#L1082`](../Src/Hooks/ShowHide.lua#L1082))
  - `EditBox:Show(origEditBox)` - Present overlay in place of Blizzard editbox.
  - `EditBox:Hide(isHandoff)` - Close overlay, save state.
  - `EditBox:HandoffToBlizzard(silent?, bypassOpen?, isMultiline?)` - Lockdown handoff.
  - `EditBox:ApplyConfigToLiveOverlay(force?)` - Re-apply config to visible overlay.

## Hooks.Label

Channel label and tab cycling.

- Description: RefreshLabel(), CycleChatType(), RecordTabChannel(), PersistLastUsed(), OnTabPressed().
- File: [`../Src/Hooks/Label.lua`](../Src/Hooks/Label.lua)
- Methods:
  - `EditBox:ResyncFromBlizzardAfterLockdown() → boolean`: Pull safe native channel state (chatType, tellTarget, channelTarget, language) back into Yapper from Blizzard's editbox attributes after lockdown recovery. Bails early while a Yapper editor is visible — native attributes lag whisper state by design, so pulling them would retarget a live composition onto the pre-combat channel. Returns false when attributes are missing or secret-tainted. Called from the lockdown-recovery path in Handlers. ([`../Src/Hooks/Label.lua#L437`](../Src/Hooks/Label.lua#L437))
  - `EditBox:ResetSyncedAttributes() → nil`: Inverse of SyncAttributesToBlizzard: restore the Blizzard editbox to a neutral state and clear cached native attributes. ([`../Src/Hooks/Label.lua#L380`](../Src/Hooks/Label.lua#L380))
  - `EditBox:SyncAttributesToBlizzard(allowLockdown) → nil`: Push Yapper's current chatType, target, channel and language into Blizzard's native editbox when safe. Whisper attributes remain owned by Blizzard to avoid taint. ([`../Src/Hooks/Label.lua#L279`](../Src/Hooks/Label.lua#L279))
  - `EditBox:GetAvailableChatTypes() → table`: Return the subset of TAB_CYCLE entries currently available to the player. ([`../Src/Hooks/Label.lua#L492`](../Src/Hooks/Label.lua#L492))
  - `EditBox:RefreshLabel()` - Update channel label text/color.
  - `EditBox:CycleChatType(direction)` - Cycle through available chat types.
  - `EditBox:RecordTabChannel(entry?)` - Store per-tab channel memory.
  - `EditBox:PersistLastUsed()` - Save current chat selection (type, target, language) for stickiness across show/hide operations and record per-tab channel memory.
  - `EditBox:OnTabPressed()` - Handle Tab key (cycle or autocomplete).

## Hooks.History

Up/down arrow history navigation.

- Description: NavigateHistory() for overlay text history.
- File: [`../Src/Hooks/History.lua`](../Src/Hooks/History.lua)
- Methods:
  - `EditBox:NavigateHistory(direction)` - Navigate command history (-1=up, 1=down). Leaving the bottom (draft) slot stashes the current text into `HistoryDraft`; returning to it restores the draft and puts the caret at the end.

## Hooks.Slash

Slash command forwarding.

- Description: ForwardSlashCommand() to pass unknown slash commands to Blizzard.
- File: [`../Src/Hooks/Slash.lua`](../Src/Hooks/Slash.lua)
- Methods:
  - `EditBox:ForwardSlashCommand(text)` - Forward slash command to Blizzard editbox.
  - `EditBox:ForwardJoinChannel(text)` - Emulate `/join` via `JoinPermanentChannel` so Blizzard's slash handler never writes Yapper-tainted values into `channelList`/`zoneChannelList` (iterated by `MessageEventHandler` for every channel event; tainted entries re-taint the dispatch and error on secret compares under restrictions).

## Hooks.Blizzard

Blizzard editbox hooks (taint-free).

- Description: HookBlizzardEditBox(), HookAllChatFrames(), all secure hooks.
- File: [`../Src/Hooks/BlizzardHookCtl/10_ProxyBackground.lua`](../Src/Hooks/BlizzardHookCtl/10_ProxyBackground.lua), [`../Src/Hooks/BlizzardHookCtl/20_EditBoxHooks.lua`](../Src/Hooks/BlizzardHookCtl/20_EditBoxHooks.lua), [`../Src/Hooks/BlizzardHookCtl/30_ChatFrameHooks.lua`](../Src/Hooks/BlizzardHookCtl/30_ChatFrameHooks.lua), [`../Src/Hooks/BlizzardHookCtl/40_IMWindowMemory.lua`](../Src/Hooks/BlizzardHookCtl/40_IMWindowMemory.lua)
- Methods:
  - `EditBox:SetupDispatchCallbackGating() → nil`: Installs a watcher that unregisters our `ChatFrame.OnEditBoxPreSendText`/`ChatFrame.OnHyperlinkClick` `EventRegistry` callbacks while any addon restriction or combat/M+ lockdown is active (a tainted callback inside Blizzard's shared dispatch contaminates the remainder and hard-fails on `DisallowTaintedAccess` tables), and re-registers them via a poll only after every restriction reports clear. ([`../Src/Hooks/BlizzardHookCtl/30_ChatFrameHooks.lua#L1288`](../Src/Hooks/BlizzardHookCtl/30_ChatFrameHooks.lua#L1288))
  - `EditBox:EnsureProxyBackgroundShown() → nil`: In proxy mode the native editbox is the visible background; re-show it after deferred Blizzard activation and keep its visual text empty while Yapper is open. ([`../Src/Hooks/BlizzardHookCtl/10_ProxyBackground.lua#L8`](../Src/Hooks/BlizzardHookCtl/10_ProxyBackground.lua#L8))
  - `EditBox:HookBlizzardEditBox(blizzEditBox)` - Hook a single Blizzard editbox.
  - `EditBox:HookAllChatFrames()` - Hook all NUM_CHAT_WINDOWS editboxes.
- Filters run:
  - `PRE_EDITBOX_SHOW`.
- Callbacks fired:
  - `EDITBOX_SHOW`, `EDITBOX_HIDE`, `EDITBOX_CHANNEL_CHANGED`.
- Invariants:
  - `_inBlizzShowHook` and deferred focus handoff guard reentrancy (issue #21 fix).
  - The `InsertLink` post-hook (`OnInsertLink`, [`../Src/Hooks/BlizzardHookCtl/30_ChatFrameHooks.lua#L779`](../Src/Hooks/BlizzardHookCtl/30_ChatFrameHooks.lua#L779)) re-focuses the routed Yapper editor only when keyboard focus is free or already ours -- Blizzard's `InsertLink` can return true through special targets (macro editor, professions search, communities box) before ever touching a chat window, so an unconditional `SetFocus` would yank focus out of that editor mid-edit. When a link routed nowhere while the overlay is hidden but holds `CHAT_FOCUS_OVERRIDE`, the post-hook re-opens the overlay so the link lands somewhere.
  - `WaypointChatLinkHandler` ([`../Src/Hooks/BlizzardHookCtl/30_ChatFrameHooks.lua#L1034`](../Src/Hooks/BlizzardHookCtl/30_ChatFrameHooks.lua#L1034)) intercepts waypoint-pin CHATLINK clicks via `WorldMapFrame:AddGlobalPinMouseActionHandler` -- MapCanvas's purpose-built taint-aware registry (handlers run under `securecallfunction` isolation in `Blizzard_MapCanvasSecureUtil`). A truthy return consumes the click before `OnMouseClickAction`, so 12.1's protected `CopyToClipboard` after `InsertLink` is skipped; the handler performs the InsertLink + share sound itself and shows `YapperWaypointCopyFrame` with the `/way` command for manual Ctrl+C (chat print fallback under combat lockdown/pet battles). Consumption requires the waypoint pin to be the actual click target (`GetMouseFocus`) -- `IsMouseOver` alone can be true for a waypoint under an overlapping pin, which would steal that pin's click. Registered at priority -1000 so every other handler (debug 100, the provider's placement logic at 90, third-party observers) sees the click first and we only consume what nobody claimed; `ADDON_LOADED` retry covers late `WorldMapFrame`. An earlier iteration wrote `WaypointLocationPinMixin.CopySlashCommandToClipboard` + pooled pin fields -- that write got blamed for combat-protected `SetPassThroughButtons` during pin refresh (even on plain map open in combat), which is why interception now goes through the registry instead.

## Taint surface

Taint spreads two ways, and both matter when auditing a change:

- **Binding write -> read-side reintroduction.** Any Blizzard-owned binding written by addon code is marked tainted. Any stack that *reads* that binding becomes insecure at the read -- before whatever the value points to even runs. If a protected call sits downstream of that read, it is denied and the original writer is blamed (the journal reports each blamed binding roughly once per taint introduction, so "first click only" is throttling, not flaky repro).
- **Execution tail.** Once addon Lua runs inside a stack, everything after it executes insecure. `hooksecurefunc` post-hooks are trampoline-isolated and do not do this; `SetScript`/`HookScript` handlers and replaced function fields do.

Load-bearing writes we make into Blizzard-owned state (each is a potential reintroduction point -- enumerate its readers and confirm no protected call can sit downstream):

- `ACTIVE_CHAT_EDIT_BOX` -- claimed via `_SyncActiveChatWindow` so `ChatFrameUtil.GetActiveWindow()` returns the visible Yapper editor (required by bag `InsertLink` return semantics, TRP3's active-editbox check, and the map-pin link path). This taint infected the waypoint click via `InsertLink` -> `GetActiveWindow` -> `CopyToClipboard` in 12.1; the `AddGlobalPinMouseActionHandler` interception consumes the click before the protected call is reached rather than touching the ownership. Claim/release are plain global writes: `_SyncActiveChatWindow` runs inside foreign stacks (OnShow/OnHide dispatches, `hooksecurefunc` post-hooks), and running `DeactivateChat` there lets its `Deactivate` -> `Hide`/`OnHide`/`SetLastActiveWindow`/`Show`/`ActivateChat` cascade -- plus every third-party hook on that chain -- funnel back through our Show/OnShow handlers and re-enter the sync; unbounded nesting is a C stack overflow surfacing at unrelated leaf lines. Only `DeactivateChat` on a displaced *foreign* holder still runs, deferred to a coalesced next-frame pass on a fresh timer stack; our own editors never go through it (their `Deactivate` is a stub, so the call only invited foreign post-hooks).
- `LAST_ACTIVE_CHAT_EDIT_BOX` -- NEVER allowed to hold a Yapper editor. `ActivateChat`/`SetLastActiveWindow` would write it and (im `chatStyle`) every later `SetLastActiveWindow` calls `previousValue:Hide()` -- hiding the input widget while the overlay frame stays up; hidden editboxes still take `SetFocus` and fire `OnEnterPressed`, so users typed blind while sends kept working. `InstallCompatMethods` sets `disableActivate` so both paths early-return on our boxes, `_SyncActiveChatWindow` hands a polluted global back to the default box, and a `Hide` post-hook re-shows the widget as a backstop.
- `CHAT_FOCUS_OVERRIDE` -- pointed at the overlay so `OpenChat` routes to Yapper; cleared during lockdown handoff and on every overlay-hide path. `OnHide` routes through `UpdateFocusOverride` rather than `_SyncActiveChatWindow` alone, so external hides (bridges, multiline entry) can't strand the override pointed at a hidden frame -- that eats Enter presses via `OpenChat`.
- `WaypointLocationPinMixin.CopySlashCommandToClipboard` -- NO LONGER WRITTEN; writing it (and patching pooled pin frames) made pin frames carry a tainted field, which got blamed for the combat-protected `SetPassThroughButtons` inside `AcquirePin`/`CheckMouseButtonPassthrough` on any pin refresh in combat. Interception moved to `AddGlobalPinMouseActionHandler`, the taint-aware registry Blizzard built for exactly this.
- `UISpecialFrames` -- `CloseSpecialWindows` is explicitly written for tainted values and invoked via `securecall`; safe by design.
- Named frames under `_G` and chat-buffer writes (`AddMessage`) -- same designed-for category.

Rules of thumb for new code: never write a Blizzard-owned binding unless the value-flow audit above has been done; never call `ActivateChat`/`DeactivateChat`/`CopyToClipboard` or other protected-adjacent Blizzard functions from addon context (writes inside them execute under our context); prefer `hooksecurefunc` over field replacement unless the point is to *remove* a protected call.

## GopherBridge

Self-initialising on `ADDON_LOADED`. Deprecation notifier only: LibGopher/CrossRP
send delegation was intentionally removed ("Gopher deletion prep", `1a28302`).
The former send-path surface (`active`, `_gopher`, `Send`, `NeedsHardwareEvent`,
`IsActive`, `IsBusy`) is gone with it.

- Description: Detects LibGopher, identifies the addon that likely owns it,
  warns the user about breakage, and offers to disable that addon (with reload).
- Fields:
  - `present: boolean` ([`../Src/Bridges/GopherBridge.lua#L22`](../Src/Bridges/GopherBridge.lua#L22))
  - `ownerAddon: string|nil` ([`../Src/Bridges/GopherBridge.lua#L23`](../Src/Bridges/GopherBridge.lua#L23))
- Methods:
  - `GopherBridge:IsPresent() → boolean`: True when LibGopher was detected this session. ([`../Src/Bridges/GopherBridge.lua#L168`](../Src/Bridges/GopherBridge.lua#L168))
  - `GopherBridge:GetOwnerAddon() → string|nil`: Best guess at the addon embedding LibGopher. ([`../Src/Bridges/GopherBridge.lua#L172`](../Src/Bridges/GopherBridge.lua#L172))

## TypingTrackerBridge

Initialised by `Chat:Init` (state refresh), then driven by overlay callbacks.

- Description: Signals external typing tracker addon.  Correctly snapshots/restores configuration from the active profile root (global or per-character) during activation/deactivation.
- Methods:
  - `TypingTrackerBridge:IsExternallyOwned() → boolean`: Return whether an external integration currently owns the typing-tracker signal. ([`../Src/Bridges/TypingTrackerBridge.lua#L89`](../Src/Bridges/TypingTrackerBridge.lua#L89))
  - `TypingTrackerBridge:SetExternalOwner(owner) → nil`: Let an integration own the tracker signal while it is active; passing nil resumes Yapper ownership. ([`../Src/Bridges/TypingTrackerBridge.lua#L81`](../Src/Bridges/TypingTrackerBridge.lua#L81))
  - `UpdateState` [`../Src/Bridges/TypingTrackerBridge.lua#L120`](../Src/Bridges/TypingTrackerBridge.lua#L120)
  - `OnOverlayFocusGained` [`../Src/Bridges/TypingTrackerBridge.lua#L156`](../Src/Bridges/TypingTrackerBridge.lua#L156)
  - `OnOverlayFocusLost` [`../Src/Bridges/TypingTrackerBridge.lua#L160`](../Src/Bridges/TypingTrackerBridge.lua#L160)
  - `OnChannelChanged` [`../Src/Bridges/TypingTrackerBridge.lua#L164`](../Src/Bridges/TypingTrackerBridge.lua#L164)

## RPPrefixBridge

Initialised by `Chat:Init`.

- Description: Prefixes outgoing RP marker text.
- Methods:
  - `Init` [`../Src/Bridges/RPPrefixBridge.lua#L61`](../Src/Bridges/RPPrefixBridge.lua#L61)
  - `IsActive` [`../Src/Bridges/RPPrefixBridge.lua#L127`](../Src/Bridges/RPPrefixBridge.lua#L127)
  - `ApplyPrefix` [`../Src/Bridges/RPPrefixBridge.lua#L148`](../Src/Bridges/RPPrefixBridge.lua#L148)

## WIMBridge

Initialised by `Chat:Init`.

- Description: Cooperates with WIM focus ownership.
- Methods:
  - `IsFocusActive` [`../Src/Bridges/WIMBridge.lua#L26`](../Src/Bridges/WIMBridge.lua#L26)
  - `IsLoaded` [`../Src/Bridges/WIMBridge.lua#L46`](../Src/Bridges/WIMBridge.lua#L46)
  - `Init` [`../Src/Bridges/WIMBridge.lua#L51`](../Src/Bridges/WIMBridge.lua#L51)

## Policies

Passive rule modules loaded from `Src/Policies/` and invoked by owner modules.

- Description: Policy objects expose decision methods but do not perform startup work or register runtime hooks.
- Modules:
  - `LockdownPolicy:IsChatLockdown() → boolean`: Returns true when chat messaging lockdown is active. ([`../Src/Policies/LockdownPolicy.lua#L117`](../Src/Policies/LockdownPolicy.lua#L117))
  - `LockdownPolicy:IsChatMessagingLockdown() → boolean`: Authoritative send-time verdict: returns true only when `C_ChatInfo.InChatMessagingLockdown()` reads true right now. Draft and handoff decisions verify this directly instead of trusting the broader regime probes, whose memoised/event-driven state can transiently disagree with the live condition; live read by contract, never memoised. ([`../Src/Policies/LockdownPolicy.lua#L135`](../Src/Policies/LockdownPolicy.lua#L135))
  - `LockdownPolicy:DescribeLockdown() → string`: One-line diagnostic of every signal feeding the lockdown belief — the messaging verdict plus each `Enum.AddOnRestrictionType`'s live state. Consumed by DEBUG-gated decision points (draft gates, keybind dead-key, Show refuse) so a reproduction logs which signal flipped. Live reads throughout; never memoised. ([`../Src/Policies/LockdownPolicy.lua#L145`](../Src/Policies/LockdownPolicy.lua#L145))
  - `LockdownPolicy:IsCombatLockdown() → boolean`: Returns true when protected-frame combat lockdown is active. ([`../Src/Policies/LockdownPolicy.lua#L162`](../Src/Policies/LockdownPolicy.lua#L162))
  - `LockdownPolicy:IsChatOrCombatLockdown() → boolean`: Returns true when either chat or combat lockdown is active. ([`../Src/Policies/LockdownPolicy.lua#L167`](../Src/Policies/LockdownPolicy.lua#L167))
  - `LockdownPolicy:IsProtectedSlashCommand(command) → boolean`: Returns true when a slash command token (e.g. "/m") resolves to an action insecure code cannot run during combat lockdown — secure registry commands via `IsSecureCmd` plus curated non-secure commands that call protected APIs. ([`../Src/Policies/LockdownPolicy.lua#L239`](../Src/Policies/LockdownPolicy.lua#L239))
  - `LockdownPolicy:IsAlwaysForbiddenSlashCommand(command) → boolean`: Returns true for targeting and focus slash commands whose protected Blizzard handlers must never be dispatched through Yapper's tainted forwarding path. ([`../Src/Policies/LockdownPolicy.lua#L256`](../Src/Policies/LockdownPolicy.lua#L256))
  - `LockdownPolicy:IsEmulatedSlashCommand(command) → boolean`: Returns true for slash commands (e.g. "/join") Yapper emulates locally instead of forwarding through Blizzard's `SendText` dispatch, because the Blizzard handler would write tainted values into persistent chat-frame state (`channelList`) that re-taints later chat-event dispatches. ([`../Src/Policies/LockdownPolicy.lua#L268`](../Src/Policies/LockdownPolicy.lua#L268))
  - `LockdownPolicy:HasAddOnRestrictionAPI() → boolean`: Returns true when the client exposes the WoW 12.x `C_RestrictedActions` / `Enum.AddOnRestrictionType` surface. ([`../Src/Policies/LockdownPolicy.lua#L23`](../Src/Policies/LockdownPolicy.lua#L23))
  - `LockdownPolicy:IsAddOnRestrictionActive(restrictionType) → boolean`: Returns true when a single `Enum.AddOnRestrictionType` is enforced. ([`../Src/Policies/LockdownPolicy.lua#L34`](../Src/Policies/LockdownPolicy.lua#L34))
  - `LockdownPolicy:IsAnyAddOnRestrictionActive() → boolean`: Returns true while any addon restriction type is enforced; non-chat restrictions leave messaging usable but poison Blizzard-produced data with secret values, so tainted calls into Blizzard handlers can error on secret comparisons. ([`../Src/Policies/LockdownPolicy.lua#L70`](../Src/Policies/LockdownPolicy.lua#L70))
  - `LockdownPolicy:IsAnyAddOnRestrictionExceptCombatActive() → boolean`: Returns true while any addon restriction type other than Combat is enforced. The 12.x Combat type is active through every plain fight, where chat stays fully usable; handback decisions (keybind suppression, slash-command drafting) gate on this so a fight does not dead-key Yapper. Memoised with the same TTL + `ADDON_RESTRICTION_STATE_CHANGED` invalidation as the broad probe. ([`../Src/Policies/LockdownPolicy.lua#L95`](../Src/Policies/LockdownPolicy.lua#L95))
  - `ChannelPolicy:BuildPersistedLastUsed(...) → table|nil`: Produces the sticky persisted last-used payload while preserving current selection semantics. ([`../Src/Policies/ChannelPolicy.lua#L113`](../Src/Policies/ChannelPolicy.lua#L113))
  - `ChannelPolicy:ResolveOpenSelection(context) → table`: Resolves the open channel selection from the current show/handoff context. ([`../Src/Policies/ChannelPolicy.lua#L195`](../Src/Policies/ChannelPolicy.lua#L195))
  - `ChannelPolicy:IsSendableChatType(chatType) → boolean`: Returns true when a chat type is a valid compose target; excludes Blizzard pseudo-types that leak through attribute caches, frame context, or sticky state (VOICE_TEXT transcription output, PET_BATTLE_COMBAT_LOG). Enforced in `BuildSelection`, `BuildPersistedLastUsed`, and the `Show` safety net. ([`../Src/Policies/ChannelPolicy.lua#L33`](../Src/Policies/ChannelPolicy.lua#L33))

## Router

Initialised by `Chat:Init`.

- Description: Resolves concrete WoW send API for chat target.
- Fields:
  - `SendChatMessage`, `BNSendWhisper`, `ClubSendMessage` cached function refs ([`../Src/Router.lua#L26-L28`](../Src/Router.lua#L26-L28)).
- Methods:
  - `ChannelPolicy:SanitizeCommittedSelection(current) → table|nil`: Normalize a runtime channel selection before persistence or commit, removing unusable secret or unavailable targets. ([`../Src/Policies/ChannelPolicy.lua#L178`](../Src/Policies/ChannelPolicy.lua#L178))
  - `ResolveBnetTarget` [`../Src/Router.lua#L63`](../Src/Router.lua#L63)
  - `_ResolveBnetTargetUncached` [`../Src/Router.lua#L84`](../Src/Router.lua#L84)
  - `ResolveBnetDisplay` [`../Src/Router.lua#L117`](../Src/Router.lua#L117)
  - `FlushBnetCache` [`../Src/Router.lua#L176`](../Src/Router.lua#L176)
  - `Init` [`../Src/Router.lua#L180`](../Src/Router.lua#L180)
  - `DetectCommunityChannel` [`../Src/Router.lua#L197`](../Src/Router.lua#L197)
  - `Send` [`../Src/Router.lua#L215`](../Src/Router.lua#L215)
- Side effects:
  - May delegate to `GopherBridge:Send`.

## Chunking

Called from `Chat:SendPosts` for every post, oversized or not, so that `PRE_CHUNK` fires uniformly.

- Description: UTF-8 aware message splitting.
- Methods:
  - `Chunking:Split(text, limit, opts?) → string[]|nil` ([`../Src/Chunking.lua#L414`](../Src/Chunking.lua#L414))
    - `opts`: `{ ignoreParagraphMerging?, useDelineators?, delineator?, chatType?, language? }`
    - Fires the `PRE_CHUNK` filter once per contiguous text unit (after paragraph isolation). Returns `nil` when a filter cancels the send.
    - Honours `payload.continuationPrefix` set by a `PRE_CHUNK` filter, charging it against the byte budget of every chunk after the first.
    - Continuation chunks are assembled as `<delineator><continuationPrefix><text>`, or `<continuationPrefix><delineator><text>` when the filter sets `payload.continuationPrefixFirst`.
  - `Chunking:Measure(text) → number, number` ([`../Src/Chunking.lua#L752`](../Src/Chunking.lua#L752)) — returns visible bytes (counted toward `CHARACTER_LIMIT`) and invisible markup bytes (counted toward `INVISIBLE_LIMIT`), matching WoW's `visibleBytes`/`invisibleBytes` editbox budgets.
  - `Chunking:PreviewSplit(rawText, limit?) → number, number, number, table` ([`../Src/Chunking.lua#L701`](../Src/Chunking.lua#L701)) — dry-run split of a whole multiline composition for the split-preview pane. Collapses paragraphs like the send path, then splits with `opts.dryRun`, which suppresses `PRE_CHUNK` entirely (filters must never run per keystroke). Returns chunk count, fullest-chunk visible bytes, total characters across all chunks as sent, and a scratch chunk array (reused; do not retain).
- Invariants:
  - `limit` is a *visible*-byte budget: pipe escapes (`|c`, `|r`, `|T`, `|A`, `|h`/`|H` wrappers) cost nothing; a hyperlink costs only its `[display]` text. Markup is separately capped at `INVISIBLE_LIMIT` (1023) per chunk, mirroring `ChatFrameEditBoxTemplate`'s `bytes="1280" visibleBytes="255" invisibleBytes="1023"`.

## Queue

Initialised by `Chat:Init`; registers many chat confirm events.

- Description: Ordered chunk delivery with ack/stall policy.
- Fields:
  - Queue state: `Entries` [`../Src/Queue.lua#L207`](../Src/Queue.lua#L207)

  - Queue state: `PlayerGUID` [`../Src/Queue.lua#L208`](../Src/Queue.lua#L208)
  - Queue state: `NeedsContinue` [`../Src/Queue.lua#L212`](../Src/Queue.lua#L212)
  - Queue state: `StallTimer` [`../Src/Queue.lua#L213`](../Src/Queue.lua#L213)
  - Queue state: `StallTimeout` [`../Src/Queue.lua#L214`](../Src/Queue.lua#L214)
  - Queue state: `PendingEntry` [`../Src/Queue.lua#L216`](../Src/Queue.lua#L216)
  - Queue state: `PendingAckEntry` [`../Src/Queue.lua#L217`](../Src/Queue.lua#L217)
  - Queue state: `PendingAckText` [`../Src/Queue.lua#L218`](../Src/Queue.lua#L218)
  - Queue state: `PendingAckEvent` [`../Src/Queue.lua#L219`](../Src/Queue.lua#L219)
  - Queue state: `PendingAckPolicyClass` [`../Src/Queue.lua#L220`](../Src/Queue.lua#L220)
  - Queue state: `StrictAckMatching` [`../Src/Queue.lua#L222`](../Src/Queue.lua#L222)
  - Queue state: `_lastEscTime` [`../Src/Queue.lua#L223`](../Src/Queue.lua#L223)
  - Queue state: `ContinueFrame` [`../Src/Queue.lua#L231`](../Src/Queue.lua#L231)
- Methods:
  - `Queue:IsAcceptableAck() → nil`: Check if a received chat event is an acceptable acknowledgement for an expected event. ([`../Src/Queue.lua#L604`](../Src/Queue.lua#L604))
  - `Init` ([`../Src/Queue.lua#L238`](../Src/Queue.lua#L238))
  - `Reset` ([`../Src/Queue.lua#L257`](../Src/Queue.lua#L257))
  - `IsOpenWorld` ([`../Src/Queue.lua#L274`](../Src/Queue.lua#L274))
  - `IsCommunityChannelEntry` ([`../Src/Queue.lua#L282`](../Src/Queue.lua#L282))
  - `ClassifyEntry` ([`../Src/Queue.lua#L296`](../Src/Queue.lua#L296))
  - `GetPolicy` ([`../Src/Queue.lua#L350`](../Src/Queue.lua#L350))
  - `GetConfirmEventForEntry` ([`../Src/Queue.lua#L365`](../Src/Queue.lua#L365))
  - `TrackPendingAck` ([`../Src/Queue.lua#L380`](../Src/Queue.lua#L380))
  - `GetActivePolicySnapshot` ([`../Src/Queue.lua#L388`](../Src/Queue.lua#L388))
  - `IsActive` ([`../Src/Queue.lua#L403`](../Src/Queue.lua#L403))
  - `ClearPendingAck` ([`../Src/Queue.lua#L409`](../Src/Queue.lua#L409))
  - `Enqueue` ([`../Src/Queue.lua#L420`](../Src/Queue.lua#L420))
  - `Flush` ([`../Src/Queue.lua#L432`](../Src/Queue.lua#L432))
  - `RequiresHardwareEvent` ([`../Src/Queue.lua#L454`](../Src/Queue.lua#L454))
  - `SendNext` ([`../Src/Queue.lua#L459`](../Src/Queue.lua#L459))
  - `BeginEntry` ([`../Src/Queue.lua#L507`](../Src/Queue.lua#L507))
  - `HandleAck` ([`../Src/Queue.lua#L547`](../Src/Queue.lua#L547))
  - `AssumeAck` ([`../Src/Queue.lua#L556`](../Src/Queue.lua#L556))
  - `RawSend` ([`../Src/Queue.lua#L566`](../Src/Queue.lua#L566))
  - `Complete` ([`../Src/Queue.lua#L587`](../Src/Queue.lua#L587))
  - `AckPayloadMatches` ([`../Src/Queue.lua#L624`](../Src/Queue.lua#L624))
  - `OnChatEvent` ([`../Src/Queue.lua#L683`](../Src/Queue.lua#L683))
  - `TryConsumeLateAck` ([`../Src/Queue.lua#L704`](../Src/Queue.lua#L704))
  - `OnOpenChat` ([`../Src/Queue.lua#L733`](../Src/Queue.lua#L733))
  - `TryContinue` ([`../Src/Queue.lua#L743`](../Src/Queue.lua#L743))
  - `ResetStallTimer` ([`../Src/Queue.lua#L761`](../Src/Queue.lua#L761))
  - `CancelStallTimer` ([`../Src/Queue.lua#L778`](../Src/Queue.lua#L778))
  - `OnStallTimeout` ([`../Src/Queue.lua#L785`](../Src/Queue.lua#L785))
  - `CreateContinueFrame` ([`../Src/Queue.lua#L806`](../Src/Queue.lua#L806))
  - `ShowContinuePrompt` ([`../Src/Queue.lua#L862`](../Src/Queue.lua#L862))
  - `HideContinuePrompt` ([`../Src/Queue.lua#L894`](../Src/Queue.lua#L894))
  - `EnableEscapeCancel` ([`../Src/Queue.lua#L905`](../Src/Queue.lua#L905))
  - `DisableEscapeCancel` ([`../Src/Queue.lua#L937`](../Src/Queue.lua#L937))
  - `Cancel` ([`../Src/Queue.lua#L944`](../Src/Queue.lua#L944))
- Events registered:
  - `CHAT_MSG_SAY`, `CHAT_MSG_YELL`, `CHAT_MSG_EMOTE`, `CHAT_MSG_WHISPER_INFORM`, `CHAT_MSG_BN_WHISPER_INFORM`, `CHAT_MSG_CHANNEL`, `CHAT_MSG_COMMUNITIES_CHANNEL`, `CHAT_MSG_PARTY`, `CHAT_MSG_PARTY_LEADER`, `CHAT_MSG_RAID`, `CHAT_MSG_RAID_LEADER`, `CHAT_MSG_RAID_WARNING`, `CHAT_MSG_INSTANCE_CHAT`, `CHAT_MSG_INSTANCE_CHAT_LEADER`, `CHAT_MSG_GUILD`, `CHAT_MSG_OFFICER`, `CHAT_MSG_GUILD_DISCORD` (registered from `ALL_CONFIRM_EVENTS`) ([`../Src/Queue.lua#L178-L205`](../Src/Queue.lua#L178-L205), [`../Src/Queue.lua#L242-L246`](../Src/Queue.lua#L242-L246)).
  - Hook to `ChatFrameUtil.OpenChat` for continue flow.
- Callbacks fired:
  - `QUEUE_STALL`, `QUEUE_COMPLETE`.
- Invariants:
  - `TryContinue()` only meaningful when `NeedsContinue == true`.
  - `OnStallTimeout` marks the requeued head with `_stalledAt`; a matching late ack consumes it via `TryConsumeLateAck` instead of letting the resume post it twice, and a resume older than `STALE_RESEND_WINDOW` (20s) drops it for the same reason.

## Chat

Initialised on `PLAYER_ENTERING_WORLD` by `Yapper.lua`.

- Description: Send orchestrator (`EditBox -> Chunking -> Queue -> Router`).
- Methods:
  - `Chat:Init() → nil` ([`../Src/Chat.lua#L55`](../Src/Chat.lua#L55))
  - `Chat:SendPosts(posts, chatType, language, target) → boolean, string|nil, number|nil, string|nil` ([`../Src/Chat.lua#L144`](../Src/Chat.lua#L144))
  - `Chat:OnSend(text, chatType, language, target) → boolean` ([`../Src/Chat.lua#L263`](../Src/Chat.lua#L263))
  - `Chat:DirectSend(msg, chatType, language, target) → nil` ([`../Src/Chat.lua#L282`](../Src/Chat.lua#L282))
- Invariants:
  - `Chat:SendPosts` is the only send pipeline. `Chat:OnSend` (single-line overlay) and `Multiline:Submit` both funnel into it, so history, `PRE_SEND`, chunking, `PRE_CHUNK`, lockdown checks and stalled-queue recovery behave identically in both modes.
  - Every post is chunked, then the whole composition is enqueued as **one** ordered sequence so ack tracking cannot interleave.
  - History records the user's raw input *before* `PRE_SEND`, so recall returns what was typed and re-sending a recalled message cannot compound an addon's prefix.
- Filters run:
  - `PRE_SEND`, `PRE_DELIVER`. (`PRE_CHUNK` is fired by `Chunking:Split`.)
- Callbacks fired:
  - `POST_SEND`, `POST_CLAIMED`.

## Multiline

Lazy frame creation; active only when user enters multiline mode.

- Description: Expanded multiline editor that bypasses single-line overlay.
- Fields:
  - `Frame` [`../Src/Multiline.lua#L57`](../Src/Multiline.lua#L57)
  - `ScrollFrame` [`../Src/Multiline.lua#L58`](../Src/Multiline.lua#L58)
  - `EditBox` [`../Src/Multiline.lua#L59`](../Src/Multiline.lua#L59)
  - `LabelFS` [`../Src/Multiline.lua#L60`](../Src/Multiline.lua#L60)
  - `Active` [`../Src/Multiline.lua#L239`](../Src/Multiline.lua#L239)
  - `ChatType` [`../Src/Multiline.lua#L61`](../Src/Multiline.lua#L61)
  - `Language` [`../Src/Multiline.lua#L62`](../Src/Multiline.lua#L62)
  - `Target` [`../Src/Multiline.lua#L63`](../Src/Multiline.lua#L63)
- Methods:
  - `Multiline:OnLockdownEnd() → nil`: Called when combat ends (PLAYER_REGEN_ENABLED). ([`../Src/Multiline.lua#L1386`](../Src/Multiline.lua#L1386))
  - `Multiline:OnLockdownStart() → nil`: Called when combat starts (PLAYER_REGEN_DISABLED). ([`../Src/Multiline.lua#L1345`](../Src/Multiline.lua#L1345))
  - `UpdateLabelGap` [`../Src/Multiline.lua#L340`](../Src/Multiline.lua#L340)
  - `CreateFrame` [`../Src/Multiline.lua#L371`](../Src/Multiline.lua#L371)
  - `Enter` [`../Src/Multiline.lua#L909`](../Src/Multiline.lua#L909)
  - `Exit` [`../Src/Multiline.lua#L1058`](../Src/Multiline.lua#L1058)
  - `Submit` [`../Src/Multiline.lua#L1187`](../Src/Multiline.lua#L1187)
  - `Cancel` [`../Src/Multiline.lua#L1300`](../Src/Multiline.lua#L1300)
  - `ApplyTheme` [`../Src/Multiline.lua#L1405`](../Src/Multiline.lua#L1405)
- Split preview:
  - `Multiline:RefreshPreview() → nil` ([`../Src/Multiline.lua#L228`](../Src/Multiline.lua#L228)) — recomputes the dry-run split and refreshes the label-row counter (`N posts · maxVis/limit`) and the read-only side pane (total character count header, then the exact chunks with delineators). Gated by `EditBox.ShowSplitPreview`; the pane additionally hides when `EditBox.PreviewCollapsed` is set via the label-row toggle, which also returns focus to the editor. SetText is skipped when the rendered string is unchanged.
  - `Multiline:SchedulePreviewRefresh() → nil` ([`../Src/Multiline.lua#L320`](../Src/Multiline.lua#L320)) — 0.15s debounce from `OnTextChanged`; the timer nils itself on fire. `CancelPreviewTimer` runs on Exit/Submit/frame-Hide, which also clear the cached counter/body strings.
  - The pane is a sibling UIParent frame placed right of the editor when it fits on screen, else left; it mirrors the editor height and is hidden whenever the editor is hidden.
- Invariants:
  - While `Active`, single-line overlay show path should early-return.
  - Preview never fires `PRE_SEND`/`PRE_CHUNK`: bridge text transforms and continuation prefixes (e.g. Languages tags) are not reflected in the preview.

## Autocomplete

Binds to overlay (or multiline) editbox when available.

- Description: Ghost-text completion from YAS + known player names + dictionary. Candidates are ranked by prefix fit and length, then adjusted by YAS signals: personal `freq` bonus, `negBias` dismissal penalty, and a `bigram` context bonus (the completed word before the caret resolves the `bigram[prev]` bucket; text start uses `"<s>"`). Lookup tiers: YAS personal lexicon → user dictionary additions → session player names (`Names:FindByPrefix`) → dictionary (+ base-dictionary fallback).
- Fields:
  - `GhostFS` [`../Src/Autocomplete.lua#L59`](../Src/Autocomplete.lua#L59)
  - `CurrentSugg` [`../Src/Autocomplete.lua#L60`](../Src/Autocomplete.lua#L60)
  - `CurrentPrefix` [`../Src/Autocomplete.lua#L61`](../Src/Autocomplete.lua#L61)
  - `PrefixText` [`../Src/Autocomplete.lua#L62`](../Src/Autocomplete.lua#L62)
  - `Active` [`../Src/Autocomplete.lua#L63`](../Src/Autocomplete.lua#L63)
  - `Enabled` [`../Src/Autocomplete.lua#L80`](../Src/Autocomplete.lua#L80)
  - `_activeEditBox` [`../Src/Autocomplete.lua#L65`](../Src/Autocomplete.lua#L65)
  - `_isMultiline` [`../Src/Autocomplete.lua#L66`](../Src/Autocomplete.lua#L66)
- Methods:
  - `Autocomplete:SetOffset(x, y) → nil`: Set a manual pixel offset for the ghost-text positioning. ([`../Src/Autocomplete.lua#L687`](../Src/Autocomplete.lua#L687))
  - `Autocomplete:MarkPendingSnap(editBox, spacePos) → nil`: Mark an addon-inserted trailing space as snap-back eligible for the next keystroke. Shared by autocomplete acceptance and `IconGallery:Select`. ([`../Src/Autocomplete.lua`](../Src/Autocomplete.lua))
  - `IsEnabled`, `ExtractWordAtCursor`, `SearchDictionary`, `GetSuggestion`, `GetGhostFS`, `_InstallCursorHook`, `PositionGhost`, `ShowGhost`, `HideGhost`, `OnTextChanged`, `OnTabPressed`, `OnOverlayHide`, `SyncFont`, `SyncGhostFont`, `BindMultiline`, `UnbindMultiline` ([`../Src/Autocomplete.lua`](../Src/Autocomplete.lua)).
- Notes:
  - Accepting a completion only appends a space when the next byte is a word byte or end-of-text; when it does, the space position is remembered in `_pendingSnap`. If the very next keystroke *in that editbox* is a `"close"` boundary (see `Spellcheck:ClassifyBoundary`), the space hops after the punctuation (`"hello "` + `.` → `"hello. "`) — the mobile-keyboard behaviour. The marker self-invalidates by position match, so caret moves can't trigger a stray snap. `IconGallery:Select` marks its appended space the same way, and the snap check runs before the `IsEnabled` gate so it works even with autocomplete off. The marker is consumed only by the editbox that owns it; text changes in another box leave it intact.
  - Ghost text is suppressed while the caret sits mid-word (a word byte directly after the caret).

## Toast

Shared transient notification card (UIParent child, `TOOLTIP` strata — same pattern as the multiline onboarding hint). Used for the autocorrect Undo card and the YAS learned-word card. Initialised from `Chat:Init`, which subscribes it to `YAS_WORD_LEARNED`.

- Description: One card at a time; further shows queue (cap 3, oldest dropped). Hold duration pauses while hovered so action buttons stay reachable; dismiss fades out then pumps the queue.
- Methods:
  - `Toast:Show(opts)` [`../Src/Toast.lua#L276`](../Src/Toast.lua#L276) — `{ title, body, buttons = { {label, onClick} }, duration }`.
  - `Toast:ShowCorrection(corr)` [`../Src/Toast.lua#L359`](../Src/Toast.lua#L359) — the "Autocorrected" card; its Undo routes through `Autocorrect:UndoByToast` for stale-entry validation.
  - `Toast:ShowLearned(word, locale)` [`../Src/Toast.lua#L377`](../Src/Toast.lua#L377) — the learned-word card with Keep / Unlearn (`YAS:UnlearnWord`) / Ignore (`Spellcheck:IgnoreWord` + WAIVER pin).
  - `Toast:_PickPosition(w, h)` [`../Src/Toast.lua#L194`](../Src/Toast.lua#L194) — placement solver: collects the screen rects of the overlay, overlay editbox, multiline frame, split-preview pane, suggestion popup, hint frame and default chat frame, then walks candidate zones (beside/above the input, above/below the preview pane, above chat, then screen corners) until one overlaps nothing; always clamped to the screen.
- Fields:
  - `Toast.Frame` — lazily built card frame, registered via `Core:RegisterFrame`.
  - `Toast._queue` — pending toast opts.

## History

Initialised on `ADDON_LOADED`; hooks overlay on `PLAYER_ENTERING_WORLD`.

- Description: Persistent chat history, draft store, undo/redo snapshots.
- Methods:
  - `History:SaveDraft(editBox, isMultiline) → nil`: Save a draft from any EditBox (overlay or multiline). ([`../Src/History.lua#L194`](../Src/History.lua#L194))
  - `History:GetDraft() → string? text, string? chatType, string? target, boolean? multiline`: Return the saved draft if dirty. ([`../Src/History.lua#L246`](../Src/History.lua#L246))
  - `InitDB` [`../Src/History.lua#L73`](../Src/History.lua#L73)
  - `SaveDB` [`../Src/History.lua#L113`](../Src/History.lua#L113)
  - `AddChatHistory` [`../Src/History.lua#L134`](../Src/History.lua#L134)
  - `GetChatHistory` [`../Src/History.lua#L170`](../Src/History.lua#L170)
  - `GetDraftStore` [`../Src/History.lua#L181`](../Src/History.lua#L181)
  - `MarkDirty` [`../Src/History.lua#L255`](../Src/History.lua#L255)
  - `ClearDraft` [`../Src/History.lua#L260`](../Src/History.lua#L260)
  - `CancelPauseTimer` [`../Src/History.lua#L280`](../Src/History.lua#L280)
  - `AddSnapshot` [`../Src/History.lua#L310`](../Src/History.lua#L310)
  - `Undo` [`../Src/History.lua#L356`](../Src/History.lua#L356)
  - `Redo` [`../Src/History.lua#L382`](../Src/History.lua#L382)
  - `HookOverlayEditBox` [`../Src/History.lua#L412`](../Src/History.lua#L412)
- Global state touched:
  - `_G.YapperLocalHistory`.

## Theme

Loaded with defaults; active theme restored on `ADDON_LOADED`.

- Description: Theme registry, application, persistence, live sync.
- Fields:
  - `_registry`, `_current` *private by convention; do not rely on* ([`../Src/Theme.lua#L16-L17`](../Src/Theme.lua#L16-L17)).
- Methods:
  - `YapperTable:GetRegisteredThemes() → nil`: No description provided. ([`../Src/Theme.lua#L237`](../Src/Theme.lua#L237))
  - `RegisterTheme` [`../Src/Theme.lua#L26`](../Src/Theme.lua#L26)
  - `GetTheme` [`../Src/Theme.lua#L32`](../Src/Theme.lua#L32)
  - `GetRegisteredNames` [`../Src/Theme.lua#L37`](../Src/Theme.lua#L37)
  - `SetTheme` [`../Src/Theme.lua#L45`](../Src/Theme.lua#L45)
  - `ApplyToFrame` [`../Src/Theme.lua#L121`](../Src/Theme.lua#L121)
  - `GetCurrentName` [`../Src/Theme.lua#L176`](../Src/Theme.lua#L176)
  - `SetLiveTheme` [`../Src/Theme.lua#L187`](../Src/Theme.lua#L187)
  - `SetTheme` logic switches between `_G.YapperDB` and `_G.YapperLocalConf` as the root for `_appliedTheme` based on `UseGlobalProfile`.
  - Global wrappers on root table: `Yapper:RegisterTheme` [`../Src/Theme.lua#L26`](../Src/Theme.lua#L26)
  - Global wrappers on root table: `Yapper:SetTheme` [`../Src/Theme.lua#L45`](../Src/Theme.lua#L45)
  - Global wrappers on root table: `Yapper:GetRegisteredThemes` [`../Src/Theme.lua#L237`](../Src/Theme.lua#L237)
- Callbacks fired:
  - `THEME_CHANGED`.

## Interface

Created during `ADDON_LOADED` startup path and owns settings UI lifecycle.

- Description: Main settings shell, launcher integration, category navigation.
- Fields:
  - `MouseWheelStepRate` [`../Src/Interface.lua#L8`](../Src/Interface.lua#L8)
  - `IsVisible` [`../Src/Interface.lua#L9`](../Src/Interface.lua#L9)
  - `DICTIONARY_DOWNLOAD_URL` [`../Src/Interface.lua#L12`](../Src/Interface.lua#L12)
  - Helpers/constants exported as underscored fields (`_LAYOUT`, `_LayoutCursor`, `_UI_FONT_*`) *private by convention; do not rely on* ([`../Src/Interface.lua#L120-L124`](../Src/Interface.lua#L120-L124)).
- Methods:
  - `Interface:RenderSearchResults(frame) → nil`: Renders the "search" pseudo-category — live widgets for every schema item matching `_searchQuery` across friendly label, tooltip, path, category and `_SEARCH_KEYWORDS` ([`../Src/Interface.lua#L503`](../Src/Interface.lua#L503))
  - `LayoutCursor:Pad() → nil`: No description provided. ([`../Src/Interface.lua#L103`](../Src/Interface.lua#L103))
  - `LayoutCursor:Advance() → nil`: No description provided. ([`../Src/Interface.lua#L98`](../Src/Interface.lua#L98))
  - `LayoutCursor:Y() → nil`: No description provided. ([`../Src/Interface.lua#L94`](../Src/Interface.lua#L94))
  - `LayoutCursor:New(startY) → table`: No description provided. ([`../Src/Interface.lua#L90`](../Src/Interface.lua#L90))
  - `InitPopups` [`../Src/Interface.lua#L302`](../Src/Interface.lua#L302)
  - `BuildConfigUI` [`../Src/Interface.lua#L546`](../Src/Interface.lua#L546)
  - `ShowMainWindow` [`../Src/Interface.lua#L874`](../Src/Interface.lua#L874)
  - `OpenToCategory` [`../Src/Interface.lua#L899`](../Src/Interface.lua#L899)
  - `ToggleMainWindow` [`../Src/Interface.lua#L923`](../Src/Interface.lua#L923)
  - `HandleLauncherClick` [`../Src/Interface.lua#L955`](../Src/Interface.lua#L955)
  - `CloseFrame` [`../Src/Interface.lua#L990`](../Src/Interface.lua#L990)
  - `Init` [`../Src/Interface.lua#L1001`](../Src/Interface.lua#L1001)
  - `CreateLauncher` [`../Src/Interface.lua#L1035`](../Src/Interface.lua#L1035)
- Global function:
  - `Yapper_FromCompartment(...)` ([`../Src/Interface.lua#L845`](../Src/Interface.lua#L845)).

## Interface.Schema

Build-time render schema module used by window/UI builders.

- Description: Settings schema composition and category metadata.
- Fields:
  - `_COLOUR_KEYS`, `_CHANNEL_OVERRIDE_OPTIONS`, `_CREDITS_BUNDLED`, `_CREDITS_OPTIONAL`, `_FONT_OUTLINE_OPTIONS`, `_SETTING_TOOLTIPS`, `_FRIENDLY_LABELS`, `_CATEGORIES`, `_PATH_TO_CATEGORY` *private by convention; do not rely on* ([`../Src/Interface/Schema.lua#L519-L527`](../Src/Interface/Schema.lua#L512)).
- Methods:
  - `BuildRenderSchema` [`../Src/Interface/Schema.lua#L427`](../Src/Interface/Schema.lua#L427)
  - `GetRenderSchema` [`../Src/Interface/Schema.lua#L569`](../Src/Interface/Schema.lua#L569)
  - `RefreshRenderSchema` [`../Src/Interface/Schema.lua#L577`](../Src/Interface/Schema.lua#L577)
  - `OnWindowClosed` [`../Src/Interface/Schema.lua#L583`](../Src/Interface/Schema.lua#L583)

## Interface.Config

Handles config reads/writes and side-effect fan-out.

- Description: Config root/path helpers, sanitisation, minimap controls.
- Methods:
  - `Interface:FactoryReset() → nil`: TRUE clean slate: wipes all settings, learned dictionary data, and history. ([`../Src/Interface/Config.lua#L74`](../Src/Interface/Config.lua#L74))
  - `Interface:ResetAllSettings() → nil`: Reset all configuration settings to their default values. ([`../Src/Interface/Config.lua#L46`](../Src/Interface/Config.lua#L46))
  - `GetLocalConfigRoot` [`../Src/Interface/Config.lua#L30`](../Src/Interface/Config.lua#L30)
  - `GetDefaultsRoot` [`../Src/Interface/Config.lua#L37`](../Src/Interface/Config.lua#L37)
  - `GetRenderCacheContainer` [`../Src/Interface/Config.lua#L94`](../Src/Interface/Config.lua#L94)
  - `PurgeRenderCache` [`../Src/Interface/Config.lua#L105`](../Src/Interface/Config.lua#L105)
  - `SetDirty` [`../Src/Interface/Config.lua#L111`](../Src/Interface/Config.lua#L111)
  - `IsDirty` [`../Src/Interface/Config.lua#L116`](../Src/Interface/Config.lua#L116)
  - `SetSettingsChanged` [`../Src/Interface/Config.lua#L121`](../Src/Interface/Config.lua#L121)
  - `GetConfigPath` [`../Src/Interface/Config.lua#L129`](../Src/Interface/Config.lua#L129)
  - `GetDefaultPath` [`../Src/Interface/Config.lua#L137`](../Src/Interface/Config.lua#L137)
  - `UpdateOverrideTextColorCheckboxState` [`../Src/Interface/Config.lua#L141`](../Src/Interface/Config.lua#L141)
  - `SetLocalPath` [`../Src/Interface/Config.lua#L145`](../Src/Interface/Config.lua#L145)
  - `GetLauncherTooltipLines` [`../Src/Interface/Config.lua#L390`](../Src/Interface/Config.lua#L390)
  - `GetMinimapButtonSettings` [`../Src/Interface/Config.lua#L398`](../Src/Interface/Config.lua#L398)
  - `GetMinimapButtonOffset` [`../Src/Interface/Config.lua#L411`](../Src/Interface/Config.lua#L411)
  - `PositionMinimapButton` [`../Src/Interface/Config.lua#L415`](../Src/Interface/Config.lua#L415)
  - `UpdateMinimapButtonAngleFromCursor` [`../Src/Interface/Config.lua#L431`](../Src/Interface/Config.lua#L431)
  - `ApplyMinimapButtonVisibility` [`../Src/Interface/Config.lua#L448`](../Src/Interface/Config.lua#L448)
  - `IsPathDependencyDisabled` [`../Src/Interface/Config.lua#L490`](../Src/Interface/Config.lua#L490) — greys out settings whose prerequisites are off (autocorrect needs spellcheck + adaptive learning, its toast needs autocorrect, learn-toast needs adaptive learning)
  - `IsPathDisabledByTheme` [`../Src/Interface/Config.lua#L513`](../Src/Interface/Config.lua#L513)
  - `GetFriendlyLabel` [`../Src/Interface/Config.lua#L552`](../Src/Interface/Config.lua#L552)
  - `SanitizeLocalConfig` [`../Src/Interface/Config.lua#L591`](../Src/Interface/Config.lua#L591)
- Non-obvious rationale migrated from old docs:
  - `SetLocalPath` is the **single authoritative write source** for configuration; it handles profile-aware routing, theme-override marking, and automatic `PromoteCharacterToGlobal` triggers during profile toggles.
  - `SetLocalPath` enforces channel marker sync (`Chat.DELINEATOR` and `Chat.PREFIX`) as a single logical setting update.

## Interface.Window

Builds and controls top-level frames.

- Description: Main window, welcome/what's-new flows, UI font scaling.
- Fields:
  - `_activeCategory` *private by convention; do not rely on* ([`../Src/Interface/Window.lua#L175`](../Src/Interface/Window.lua#L175)).
- Methods:
  - `Interface:CreateFullscreenDimmer(alpha) → Frame`: Create a fullscreen modal dimmer shared by welcome and What's New popups. ([`../Src/Interface/Window.lua#L259`](../Src/Interface/Window.lua#L259))
  - `Interface:ForEachWhatsNewVersion(limitToOne, callback) → nil`: Iterate through changelog versions in display order, passing each version and note array to the callback. ([`../Src/Interface/Window.lua#L214`](../Src/Interface/Window.lua#L214))
  - `CompareVersions` — Compares semantic version strings. ([`../Src/Interface/Window.lua#L194`](../Src/Interface/Window.lua#L194))
  - `GetSortedVersions` — Returns WHATS_NEW entries sorted by version. ([`../Src/Interface/Window.lua#L205`](../Src/Interface/Window.lua#L205))
  - `CheckForChangelogUpdate` — Handshake that updates seen records and triggers popups. ([`../Src/Interface/Window.lua#L314`](../Src/Interface/Window.lua#L314))
  - `PopulateWhatsNewContent` — Renders changelog notes into a container. ([`../Src/Interface/Window.lua#L754`](../Src/Interface/Window.lua#L754))
  - `RefreshWhatsNewContent` — Wipes and re-renders the WhatsNew popup. ([`../Src/Interface/Window.lua#L796`](../Src/Interface/Window.lua#L796))
  - `UpdateWhatsNewButtonScale` — Scales the 'Got it' button text. ([`../Src/Interface/Window.lua#L813`](../Src/Interface/Window.lua#L813))
  - `Interface:GetWelcomeVersion() → number`: Returns the target version of the welcome screen content. ([`../Src/Interface/Window.lua#L225`](../Src/Interface/Window.lua#L225))
  - `GetMainWindowPositionStore` [`../Src/Interface/Window.lua#L28`](../Src/Interface/Window.lua#L28)
  - `SaveMainWindowPosition` [`../Src/Interface/Window.lua#L45`](../Src/Interface/Window.lua#L45)
  - `ApplyMainWindowPosition` [`../Src/Interface/Window.lua#L62`](../Src/Interface/Window.lua#L62)
  - `ShouldShowWelcomeChoice` [`../Src/Interface/Window.lua#L273`](../Src/Interface/Window.lua#L273)
  - `MarkWelcomeShown` [`../Src/Interface/Window.lua#L315`](../Src/Interface/Window.lua#L315)
  - `MarkVersionSeen` [`../Src/Interface/Window.lua#L319`](../Src/Interface/Window.lua#L319)
  - `CreateWelcomeChoiceFrame` [`../Src/Interface/Window.lua#L471`](../Src/Interface/Window.lua#L471)
  - `CreateWhatsNewFrame` [`../Src/Interface/Window.lua#L678`](../Src/Interface/Window.lua#L678)
  - `ShowSpellcheckLocalePrompt(parent, onDone)` [`../Src/Interface/Window.lua#L385`](../Src/Interface/Window.lua#L385) — language chooser shown when spellcheck is enabled from a popup; writes `Spellcheck.Locale` before `Spellcheck.Enabled` so `ApplyState` loads exactly the picked dictionary
  - `CreateMainWindow` [`../Src/Interface/Window.lua#L965`](../Src/Interface/Window.lua#L965)
  - `UpdateSidebarSelection` [`../Src/Interface/Window.lua#L1233`](../Src/Interface/Window.lua#L1233)
  - `GetUIFontOffset` [`../Src/Interface/Window.lua#L1252`](../Src/Interface/Window.lua#L1252)
  - `SetUIFontOffset` [`../Src/Interface/Window.lua#L1258`](../Src/Interface/Window.lua#L1258)
  - `ScaledRow` [`../Src/Interface/Window.lua#L1266`](../Src/Interface/Window.lua#L1266)
  - `ApplyUIFontScaleToFontString` [`../Src/Interface/Window.lua#L1271`](../Src/Interface/Window.lua#L1271)
  - `ApplyUIFontScale` [`../Src/Interface/Window.lua#L1286`](../Src/Interface/Window.lua#L1286)
  - `RefreshFontScaleLabel` [`../Src/Interface/Window.lua#L1305`](../Src/Interface/Window.lua#L1305)

## Interface.Widgets

Widget factory/pool and reusable setting controls.

- Description: UI control allocator with pooling, tooltip plumbing, common controls.
- Fields:
  - `WidgetPool: table` ([`../Src/Interface/Widgets.lua#L66`](../Src/Interface/Widgets.lua#L66)).
  - `_OpenColorPicker: function` *private by convention; do not rely on* ([`../Src/Interface/Widgets.lua#L884`](../Src/Interface/Widgets.lua#L884)).
- Methods:
  - `ClearConfigControls` [`../Src/Interface/Widgets.lua#L32`](../Src/Interface/Widgets.lua#L32)
  - `AddControl` [`../Src/Interface/Widgets.lua#L53`](../Src/Interface/Widgets.lua#L53)
  - `AcquireWidget` [`../Src/Interface/Widgets.lua#L74`](../Src/Interface/Widgets.lua#L74)
  - `ReleaseWidget` [`../Src/Interface/Widgets.lua#L109`](../Src/Interface/Widgets.lua#L109)
  - `GetTooltip` [`../Src/Interface/Widgets.lua#L184`](../Src/Interface/Widgets.lua#L184)
  - `AttachTooltip` [`../Src/Interface/Widgets.lua#L195`](../Src/Interface/Widgets.lua#L195)
  - `CreateResetButton` [`../Src/Interface/Widgets.lua#L300`](../Src/Interface/Widgets.lua#L300)
  - `CreateLabel` [`../Src/Interface/Widgets.lua#L313`](../Src/Interface/Widgets.lua#L313)
  - `CreateCheckBox` [`../Src/Interface/Widgets.lua#L510`](../Src/Interface/Widgets.lua#L510)
  - `CreateTextInput` [`../Src/Interface/Widgets.lua#L566`](../Src/Interface/Widgets.lua#L566)
  - `CreateColorPickerControl` [`../Src/Interface/Widgets.lua#L657`](../Src/Interface/Widgets.lua#L657)
  - `CreateFontSizeDropdown` [`../Src/Interface/Widgets.lua#L743`](../Src/Interface/Widgets.lua#L743)
  - `CreateFontOutlineDropdown` [`../Src/Interface/Widgets.lua#L842`](../Src/Interface/Widgets.lua#L842)
- Non-obvious rationale migrated from old docs:
  - `CreateResetButton` self-registers with control tracking; do not double-register via `AddControl`.

## Interface.Pages

Per-category page builders called by `BuildConfigUI`.

- Description: Concrete settings page construction routines.
- Methods:
  - `CreateChangelogPage` — Builds the scrollable version history settings tab. ([`../Src/Interface/Pages.lua#L908`](../Src/Interface/Pages.lua#L908))
  - `CreateChannelOverrideControls` [`../Src/Interface/Pages.lua#L36`](../Src/Interface/Pages.lua#L36)
  - `CreateGlobalSyncControls` [`../Src/Interface/Pages.lua#L334`](../Src/Interface/Pages.lua#L334)
  - `CreateYASLearningPage` [`../Src/Interface/Pages.lua#L393`](../Src/Interface/Pages.lua#L393)
  - `CreateQueueDiagnostics` [`../Src/Interface/Pages.lua#L741`](../Src/Interface/Pages.lua#L741)
  - `CreateTutorialPage` [`../Src/Interface/Pages.lua#L845`](../Src/Interface/Pages.lua#L845)
  - `CreateCreditsPage` [`../Src/Interface/Pages.lua#L943`](../Src/Interface/Pages.lua#L943)
  - `CreateSpellcheckLocaleDropdown` [`../Src/Interface/Pages.lua#L1055`](../Src/Interface/Pages.lua#L1055)
  - `CreateSpellcheckKeyboardLayoutDropdown` [`../Src/Interface/Pages.lua#L1155`](../Src/Interface/Pages.lua#L1155)
  - `CreateSpellcheckUserDictEditor` [`../Src/Interface/Pages.lua#L1220`](../Src/Interface/Pages.lua#L1220)
  - `CreateThemeDropdown` [`../Src/Interface/Pages.lua#L1406`](../Src/Interface/Pages.lua#L1406)
- Invariants:
  - Dropdown handlers assume config roots are initialised.

## Emotes

- Methods:
  - `Emotes:EnsureHintUI() → nil`: Ensures the emote hint UI is created. ([`../Src/Emotes.lua#L182`](../Src/Emotes.lua#L182))
  - `Emotes:EnsureMenuUI() → nil`: Ensures the emote menu UI is created. ([`../Src/Emotes.lua#L54`](../Src/Emotes.lua#L54))
  - `Emotes:InitEmoteList() → nil`: Populates the emote list. Only called when the menu is actually opened. ([`../Src/Emotes.lua#L28`](../Src/Emotes.lua#L28))
  - `Emotes:ApplySelection(index, isEnter) → nil`: Applies the selected emote to the edit box and hides the menu. If `autoSend` is enabled, immediately sends the emote to chat; otherwise, appends a space and refocuses the edit box (suppressing the Enter key if `isEnter` is true). ([`../Src/Emotes.lua#L414`](../Src/Emotes.lua#L414))
  - `Emotes:RefreshSelection() → nil`: Highlights the currently selected row in the emote menu. ([`../Src/Emotes.lua#L399`](../Src/Emotes.lua#L399))
  - `Emotes:FilterAndShow() → nil`: Re-renders the emote menu UI based on the current ActiveFilter. ([`../Src/Emotes.lua#L298`](../Src/Emotes.lua#L298))
  - `Emotes:FilterMenu(query) → nil`: Prepares the search filter state from a raw slash command query. ([`../Src/Emotes.lua#L288`](../Src/Emotes.lua#L288))
  - `Emotes:HideMenu() → nil`: Hides the emote menu. ([`../Src/Emotes.lua#L280`](../Src/Emotes.lua#L280))
  - `Emotes:OpenMenu() → nil`: Opens the emote menu. ([`../Src/Emotes.lua#L257`](../Src/Emotes.lua#L257))

## Utilities

- Methods:
  - `Utils:SafeWidgetBoolean(widget, method) → boolean|nil`: Secret-safe boolean read for widget methods (HasFocus, IsShown, IsVisible, ...) whose return may be a secret under enforced addon restrictions; call and truthiness coercion each run inside pcall, so secret/erroring/absent results return nil ("unknown") instead of raising or fabricating a state. ([`../Src/Utils.lua#L328`](../Src/Utils.lua#L328))
  - `Utils:SafeNumber(value, fallback) → number`: Return a sanitized number, or `fallback` when the value is nil/secret/non-numeric. Convenience wrapper around SanitizeNumber. ([`../Src/Utils.lua#L310`](../Src/Utils.lua#L310))
  - `Utils:SanitizeNumber(value) → number|nil`: Return a number only when it is usable from tainted code; secret numbers (which pass `or 0` then fail inside Blizzard arithmetic) return nil. ([`../Src/Utils.lua#L299`](../Src/Utils.lua#L299))
  - `Utils:SanitizeTarget(value) → string|number|nil`: Return a chat target only when it is usable from tainted code. Secret values (and non-string/number types) return nil so callers treat them as "no target" instead of erroring on comparisons. ([`../Src/Utils.lua#L283`](../Src/Utils.lua#L283))
  - `Utils:StripDisplayEscapes(text) → string`: Strip display-only WoW escape sequences from text while preserving complete hyperlinks. ([`../Src/Utils.lua#L462`](../Src/Utils.lua#L462))
  - `Utils:IsUnambiguousBnetTarget(target) → boolean`: Return true when target is an unambiguous Battle.net identifier, such as a numeric ID or BattleTag containing `#`. ([`../Src/Utils.lua#L617`](../Src/Utils.lua#L617))
  - `Utils:SetFontIfChanged(widget, face, size, flags) → boolean`: Set a widget's font only when the target differs from the current font; returns whether SetFont was called. ([`../Src/Utils.lua#L576`](../Src/Utils.lua#L576))
  - `Utils:IsForeverClient() → boolean`: True on the World of Warcraft: Forever client, detected via Forever-only API surfaces first, then flavour/product labels (camelot/forever/classicplus variants), then a 1.6x build-version heuristic. Cached after first call. ([`../Src/Utils.lua#L369`](../Src/Utils.lua#L369))
  - `Utils:HasRegionalUniqueNames() → boolean`: True when the current ruleset has surname-bearing regional-unique player names — Blizzard's own `RegionalUniqueNamesEnabled()` gate; intentionally independent of `IsForeverClient()`. ([`../Src/Utils.lua#L421`](../Src/Utils.lua#L421))
  - `Utils:NormaliseCharName(name) → string|nil`: Canonicalise a character name for comparison — strips the `-Realm` suffix on retail; on regional-unique-names clients (Forever) keeps the surname and canonicalises "First Last"/"First-Last" to a single lowercase space-separated form. ([`../Src/Utils.lua#L440`](../Src/Utils.lua#L440))
  - `Utils:SafeToString(value) → string`: Convert diagnostic values without stringifying secret values; returns `<secret>` for secret values and `<unavailable>` when conversion fails. ([`../Src/Utils.lua#L34`](../Src/Utils.lua#L34))
  - `Utils:IsChatOrCombatLockdown() → boolean`: Return true when either chat-messaging or combat lockdown is active. ([`../Src/Utils.lua#L177`](../Src/Utils.lua#L177))
  - `Utils:IsChatMessagingLockdown() → boolean`: Authoritative send-time verdict: return true only when `C_ChatInfo.InChatMessagingLockdown()` reads true right now. Draft and handoff decisions verify this directly instead of trusting the broader regime probes, whose memoised/event-driven state can transiently disagree with the live condition; live read by contract, never memoised. ([`../Src/Utils.lua#L100`](../Src/Utils.lua#L100))
  - `Utils:DebugLockdownSnapshot() → string`: DEBUG-gated one-line snapshot of every signal feeding the lockdown belief (messaging verdict + per-type restriction states) via `LockdownPolicy:DescribeLockdown`; returns "" while DEBUG is off so hot decision points can call it unconditionally. ([`../Src/Utils.lua#L113`](../Src/Utils.lua#L113))
  - `Utils:IsAnyAddOnRestriction() → boolean`: Return true while any addon restriction type is enforced — secret values may exist in Blizzard code paths, so tainted forwarding can hit illegal secret comparisons. ([`../Src/Utils.lua#L142`](../Src/Utils.lua#L142))
  - `Utils:IsAnyAddOnRestrictionExceptCombat() → boolean`: Return true while any addon restriction type other than Combat is enforced. The 12.x Combat type is active through every plain fight, where chat stays fully usable; handback decisions gate on this so a fight does not dead-key Yapper in the open world. ([`../Src/Utils.lua#L156`](../Src/Utils.lua#L156))
  - `Utils:IsChatHandbackRegime() → boolean`: Return true when Yapper must hand messaging back to Blizzard — chat messaging lockdown, or any enforced restriction type other than Combat. Gating handback decisions on the broad any-restriction probe made the 12.x Combat type (active through every plain fight) draft slash commands and suppress the chat keys in the open world until a later restriction lift restored them. ([`../Src/Utils.lua#L171`](../Src/Utils.lua#L171))
  - `Utils:IsChatOrAnyRestriction() → boolean`: Return true while chat lockdown or ANY addon restriction type (including the 12.x Combat type) is enforced — taint-guard use only: native-state touch points gate on this so tainted reads/writes never land while any type produces secrets. Messaging handback decisions must NOT gate on this; they use `IsChatHandbackRegime` instead. ([`../Src/Utils.lua#L192`](../Src/Utils.lua#L192))
  - `Utils:IsRestricted() → boolean`: Return true while chat/combat lockdown or ANY addon restriction type is enforced — the gate for paths that already treated combat lockdown as a no-touch regime (attribute sync, proxy writes, active-window claims). ([`../Src/Utils.lua#L202`](../Src/Utils.lua#L202))
  - `Utils:IsCombatLockdown() → boolean`: Return true when protected-frame combat restrictions are active. ([`../Src/Utils.lua#L127`](../Src/Utils.lua#L127))
  - `Utils:AssertType(value, expectedType, default) → any`: Assert type matches expected, returning the original value or default. ([`../Src/Utils.lua#L239`](../Src/Utils.lua#L239))
  - `Utils:EnsureTablePath(root, ...) → table`: Ensure a table path exists, creating intermediate tables as needed, and return the deepest table. ([`../Src/Utils.lua#L223`](../Src/Utils.lua#L223))
  - `Utils:EnsureTable(t) → table`: Ensure a value is a table, returning it or a new empty table. ([`../Src/Utils.lua#L215`](../Src/Utils.lua#L215))
  - `Utils:Deleet(word) → string`: Convert leetspeak characters back to their base alphabet equivalents. ([`../Src/Utils.lua#L632`](../Src/Utils.lua#L632))

## TotalRP3Bridge

- Methods:
  - `TotalRP3Bridge:GetPlayerDisplayName() → string`: Return the best available RP display name for the player when TRP3 is loaded, falling back to UnitName("player"). ([`../Src/Bridges/TotalRP3Bridge.lua#L88`](../Src/Bridges/TotalRP3Bridge.lua#L88))
  - `TotalRP3Bridge:GetUnitDisplayName(unit) → string`: Return the best available RP display name for a unit, falling back to the unit's Blizzard name or "You". ([`../Src/Bridges/TotalRP3Bridge.lua#L72`](../Src/Bridges/TotalRP3Bridge.lua#L72))

## Hooks.UnitPopup

- Methods:
  - `EditBox:InstallUnitPopupWhisperOverride() → boolean`: Install the Menu.ModifyMenu registrations for character and Battle.net unit-popup Whisper actions. Idempotent; returns false when the Menu API is unavailable. ([`../Src/Hooks/UnitPopup.lua#L237`](../Src/Hooks/UnitPopup.lua#L237))

## Bridges\WhisperMessengerBridge

- Methods:
  - `WhisperMessengerBridge:HookSecureButtonCreation() → nil`: Hook Keybinds.CreateSecureButtons so the bridge re-wraps whenever the secure buttons are recreated. ([`../Src/Bridges/WhisperMessengerBridge.lua#L141`](../Src/Bridges/WhisperMessengerBridge.lua#L141))
  - `WhisperMessengerBridge:WrapReplyKeybind() → nil`: Wrap the REPLYTELL2 secure button's PostClick so the reply/re-whisper keybind is delegated when WhisperMessenger owns its window. ([`../Src/Bridges/WhisperMessengerBridge.lua#L88`](../Src/Bridges/WhisperMessengerBridge.lua#L88))
  - `WhisperMessengerBridge:IsWindowVisible() → boolean`: Check whether the WhisperMessenger window is currently visible. ([`../Src/Bridges/WhisperMessengerBridge.lua#L50`](../Src/Bridges/WhisperMessengerBridge.lua#L50))

## LanguagesBridge

Self-bootstrapping (own `ADDON_LOADED` / `PLAYER_LOGIN` frame); not initialised by core.

- Description: Reproduces Languages' outgoing dialect substitution and `[Language]` tag from `LanguagesAPI` alone. Registers no LibChatFilter mutator and captures none.
- Methods:
  - `LanguagesBridge:Init() → nil`: Register the PRE_SEND and PRE_CHUNK filters at priority 20. Idempotent; a no-op until both LanguagesAPI and YapperAPI exist. ([`../Src/Bridges/LanguagesBridge.lua#L193`](../Src/Bridges/LanguagesBridge.lua#L193))
  - `LanguagesBridge:Shutdown() → nil`: Unregister the filters and go dormant. ([`../Src/Bridges/LanguagesBridge.lua#L234`](../Src/Bridges/LanguagesBridge.lua#L234))
  - `LanguagesBridge:IsActive() → boolean`: Return whether the language filters are currently registered. ([`../Src/Bridges/LanguagesBridge.lua#L247`](../Src/Bridges/LanguagesBridge.lua#L247))
- Invariants:
  - `PRE_SEND` mutates `payload.text` only; `PRE_CHUNK` sets `payload.continuationPrefix` only. Both derive from one resolver, so the head chunk and continuation chunks can never disagree.
  - The dialect gate and the tag gate are independent, matching upstream: a faction-suppressed tag does not suppress the dialect.
- Diagnostics: `/lyb`.

## Migrations

- Methods:
  - `Migrations:MigrateMisspellingColour(configTable, configType) → nil`: Migrate removed underline-style spellcheck rendering settings to the single MisspellingColour key used by the recolour engine. ([`../Src/Migrations.lua#L178`](../Src/Migrations.lua#L178))



## Interface.HelpContent

- Methods:
  - `HelpContent.ForEachItem(callback) → nil`: Iterate the read-only help items through a safe callback-based iterator because Lua 5.1's ipairs bypasses __index proxies. ([`../Src/Interface/HelpContent.lua#L162`](../Src/Interface/HelpContent.lua#L162))

## EditBoxCompat

- Methods:
  - `EditBox:_SyncActiveChatWindow() → nil`: Align Blizzard's `ACTIVE_CHAT_EDIT_BOX` global with the visible Yapper editor (overlay or multiline), claiming and releasing by writing the global directly. The function is leaf-only by design: it runs inside foreign stacks (OnShow/OnHide dispatches, `hooksecurefunc` post-hooks, keybind clicks), and any Blizzard bookkeeping invoked from there -- `DeactivateChat` above all -- cascades back through `Show`/`Hide`/`ActivateChat` handlers and third-party hooks into this sync; unbounded nesting is a C stack overflow. A displaced foreign holder's `DeactivateChat` is deferred to a coalesced next-frame pass (skipped if the box was legitimately re-activated in the meantime), and a pending re-check re-evaluates on that same pass. `GetActiveWindow`/`FocusActiveWindow` are never wrapped -- an addon function in those slots taints secure call chains (e.g. `InsertLink` -> `GetActiveWindow` inside a map-pin click, which since 12.1 is followed by the protected `CopyToClipboard` and fails with ADDON_ACTION_FORBIDDEN). ([`../Src/EditBoxCompat.lua#L233`](../Src/EditBoxCompat.lua#L233))
  - `EditBox:SetChatCompatibilityEnabled(enabled) → nil`: Gate `_SyncActiveChatWindow` during lockdown handoff and recovery so a visible-but-handing-off editor can never claim `ACTIVE_CHAT_EDIT_BOX`. ([`../Src/EditBoxCompat.lua#L346`](../Src/EditBoxCompat.lua#L346))
  - `EditBox:RegisterFocusHandler(editBox, onGained, onLost) → nil`: Register an editbox for focus-edge callbacks delivered by `_NotifyFocus` signals from post-hooks on the calls that move focus (`SetFocus`/`ClearFocus` installed here; `ActivateChat`/`DeactivateChat`/container signals wired in the hook modules) -- never from `OnEditFocusGained`/`OnEditFocusLost` scripts and never from a `HasFocus` poll ticker. Frame scripts run inside whatever stack drove the focus change -- e.g. `InsertLink` -> `SetFocus` inside a map-pin CHATLINK click -- and addon Lua there taints the remainder of the stack (12.1's protected `CopyToClipboard` then fails `ADDON_ACTION_FORBIDDEN` on the click that moves focus); the old 0.05s poll both errored on secret `HasFocus` returns under restrictions and let subscriber callbacks cascade back through our own hooks. `hooksecurefunc` post-hooks are trampoline-isolated and stay safe; script handlers are not. ([`../Src/EditBoxCompat.lua#L414`](../Src/EditBoxCompat.lua#L414))
  - `EditBox:_NotifyFocus(editBox, focused) → nil`: Deliver a focus edge for a registered box, deduplicated against its cached state; each subscriber is `pcall`'d so a callback that touches secret state cannot starve the rest. ([`../Src/EditBoxCompat.lua#L442`](../Src/EditBoxCompat.lua#L442))
  - `EditBox:_NotifyFocusStolen(exceptBox) → nil`: Notify every registered box except `exceptBox` that focus was lost -- keyboard focus is exclusive, so a signal that grants focus elsewhere is a lost edge for every other watched box. ([`../Src/EditBoxCompat.lua#L455`](../Src/EditBoxCompat.lua#L455))
  - `EditBox:IsEditorFocused(box) → boolean`: Last known focus state -- a fresh secret-safe `HasFocus` read when the engine will answer (cached on success), the signal-tracked cache when it will not. ([`../Src/EditBoxCompat.lua#L468`](../Src/EditBoxCompat.lua#L468))

## WhisperMessengerBridge

- Methods:
  - `WhisperMessengerBridge:HookSecureButtonCreation() → nil`: Hook Keybinds.CreateSecureButtons so the bridge re-wraps whenever the secure buttons are recreated. ([`../Src/Bridges/WhisperMessengerBridge.lua#L141`](../Src/Bridges/WhisperMessengerBridge.lua#L141))
  - `WhisperMessengerBridge:WrapReplyKeybind() → nil`: Wrap the REPLYTELL2 secure button's PostClick so the reply/re-whisper keybind is delegated when WhisperMessenger owns its window. ([`../Src/Bridges/WhisperMessengerBridge.lua#L88`](../Src/Bridges/WhisperMessengerBridge.lua#L88))
  - `WhisperMessengerBridge:IsWindowVisible() → boolean`: Check whether the WhisperMessenger window is currently visible. ([`../Src/Bridges/WhisperMessengerBridge.lua#L50`](../Src/Bridges/WhisperMessengerBridge.lua#L50))

## EditBox.Keybinds

- Methods:
  - `Keybinds:RestoreOverridesAfterRestrictions() → nil`: Re-apply Yapper's override bindings after every addon restriction has lifted. Restoration goes through `ApplyButtonOverrides` rather than raw `SetOverrideBindingClick` writes so keys yielded to active binding contexts (for example housing editor modes) stay yielded. No-op unless suppression actually happened. ([`../Src/EditBox/Keybinds.lua#L519`](../Src/EditBox/Keybinds.lua#L519))
  - `Keybinds:SuppressOverridesForRestrictions() → nil`: Drop all override bindings while restrictions are armed or enforced so Blizzard's native chat bindings receive Enter, slash, reply, and re-whisper keys in secure context. This prevents Yapper's tainted PostClick path from walking secret chat state through `OpenChat`/`ReplyTell`; override set/clear itself is not protected, so it remains safe during the restriction event's Activating window and under lockdown. ([`../Src/EditBox/Keybinds.lua#L499`](../Src/EditBox/Keybinds.lua#L499))
  - `Keybinds:SyncContextYields() → nil`: Re-apply override bindings so keys claimed by an active binding context (e.g. housing editor modes) stay yielded; unlike `RefreshOverrides` it intentionally runs during combat/chat lockdown since override set/clear is not a protected operation. Called by binding-context and housing-selection change triggers. ([`../Src/EditBox/Keybinds.lua#L558`](../Src/EditBox/Keybinds.lua#L558))

## Strings

Localisation resolver: canonical `enUS` table plus owner-captured sparse
locale overrides contributed by dictionary addons via
`YapperAPI:RegisterStrings`. Resolution follows the **client** UI locale
(never the spellcheck dictionary locale) → `enUS` fallback → the key itself.
UI resolves strings at render/show time; a `STRINGS_UPDATED` event fires
when registrations arrive so visible widgets can relabel.

- Methods:
  - `Strings:Get(key, ...) → string`: Resolve a key for the active client locale with enUS fallback; trailing args are `string.format` parameters. ([`../Src/Strings.lua#L111`](../Src/Strings.lua#L111))
  - `Strings:Register(locale, tbl, owner) → boolean ok`: Register a sparse locale string table; keys must already exist in the canonical enUS table, `enUS` cannot be overridden, values are length-bounded, and owner-captured re-registration replaces that owner's contribution. ([`../Src/Strings.lua#L136`](../Src/Strings.lua#L136))
  - `Strings:CanonicalKeys() → table`: Enumerate canonical keys — used by `tools/check_string_refs.py` and tests. ([`../Src/Strings.lua#L209`](../Src/Strings.lua#L209))
