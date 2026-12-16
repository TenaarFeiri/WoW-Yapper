# Yapper — agent/contributor notes

WoW retail chat addon. Lua 5.1 semantics (WoW's runtime). Entry point
`Yapper.toc` defines the load order — file order matters; modules
re-localise `YapperTable.*` upvalues at load time.

## Verification

```
tools/run_tests.sh                      # gating tests + syntax + doc refs (what CI runs)
python tools/run_tests.py               # Windows-friendly port of the above
tools/run_tests.sh --syntax             # luac -p over every shipped .lua only
python3 tools/check_doc_refs.py         # verify Documentation/ #L line references
python3 tools/check_doc_refs.py --fix   # auto-relocate drifted references
```

- Tests live in `tools/2.0testsuites/`; see the README there for the
  gating / diagnostic / quarantined classification and house style.
- CI: `.github/workflows/tests.yml` runs the same script on push/PR.
- Always syntax-check generated dictionaries (`Dictionaries/**/*.lua`);
  they are produced by `tools/generate_phonetic_dict.py` and a malformed
  one fails silently in-game.
- Documentation uses `file.lua#L<n>` links next to backticked signatures;
  `check_doc_refs.py` verifies them and can relocate drifted ones. Lines
  annotated `[MISSING]`/`[NEW]` come from release.sh and require agent
  confirmation — the checker treats those as warnings, not failures.

## Release documentation protocol

When `tools/release.sh` or `tools/sync.sh` reports documentation entries marked `[MISSING]` or `[NEW]`, do not blindly accept the generated diff or remove the marker automatically.

### `[MISSING]`

For every missing entry:

1. Search the current source for the exact symbol and plausible renamed or replacement implementations.
2. Trace callers, public API exposure, bridge consumers, and load-order references before deciding it is dead.
3. If the symbol is confirmed removed, delete the entire stale documentation bullet and its `[MISSING]` marker. Remove related prose only when it is also obsolete.
4. If the symbol still exists, restore or correct its documentation link and remove the marker.
5. If it is intentionally undocumented, add or update an explicit entry in the synchronizer's `IGNORED_FUNCTIONS` with a rationale rather than leaving a permanent marker.

### `[NEW]`

For every new entry:

1. Inspect the implementation, its callers, and whether it is public, user-facing, or internal.
2. Document it in the correct API or Internals section with an accurate description, signature, and source link.
3. For public or integration-facing methods, document behavior and lifecycle expectations rather than only copying the generated summary.
4. Remove `[NEW]` only after the documentation has been reviewed and the link checker passes.
5. If it is intentionally undocumented, add or update an explicit `IGNORED_FUNCTIONS` entry with a rationale instead of suppressing it ad hoc.

After resolving all markers, run `python3 tools/check_doc_refs.py`, inspect the complete documentation diff, and rerun the relevant tests. Never use `--fix` as a substitute for investigating a missing or newly detected symbol.

## Gotchas

- Two lockdown-check layers with different jobs — do not interchange them:
  - `IsChatMessagingLockdown` (live `C_ChatInfo.InChatMessagingLockdown()`)
    is the authoritative SEND-TIME verdict. Draft/handoff/stall gates
    (OnEnterPressed, Chat:OnSend/DirectSend/SendPosts, Multiline:Submit,
    Queue:SendNext/BeginEntry) verify against it; the memoised regime probes
    can transiently read locked while messaging is still usable, and
    drafting on such a transient produced "Draft saved" with no combat.
    Live read by contract — never memoise it (same contract as
    `Utils:HasRegionalUniqueNames`).
  - `IsChatHandbackRegime` (messaging lockdown + non-Combat restrictions)
    decides when Yapper hands keys/messaging BACK to Blizzard (keybind
    suppression, slash-command drafting). The 12.x `Combat` restriction
    type is active through every plain fight, so the broad
    `IsChatOrAnyRestriction` probe reads true in the open world — gating
    handback on it dead-keyed Yapper until a later restriction lift.
    `IsChatOrAnyRestriction`/`IsRestricted` remain the TAINT guards for
    native-state touch points (all types, Combat included).
- The lockdown FSM's 0.25 s poll and both idle handoff timers must
  re-verify the regime before drafting: start edges need two consecutive
  poll reads, and a timer that fires after the lockdown lifted keeps the
  editor open. Do not "simplify" these into single reads.
- State-machine style: several modules gate behavior on write-once flags
  (e.g. `EditBox._lockdown.*`). After refactors, grep that every consumed
  flag still has a producer (`rg 'flagName = true'`) — a write-never flag
  regression here caused a long-lived user-facing bug.
- Secure/keybind code: the keybind buttons fire on key DOWN
  (`RegisterForClicks("AnyDown")`) to match Blizzard's OPENCHAT timing.
  Do not remove; on-release firing reintroduces action-bar bleed-through.
- `CHAT_FOCUS_OVERRIDE` (via `ChatFrameUtil.SetChatFocusOverride`) is kept
  pointed at the overlay edit while Yapper is active; it MUST be cleared
  during lockdown handoff or Blizzard's `OpenChat` focuses a hidden frame
  and Enter presses are silently eaten.
- Bypass flag (`UserBypassingYapper`, set by `EditBox:OpenBlizzardChat`) is a
  timed window, not a simple toggle. Focus edges are signal-driven
  (`_NotifyFocus`/`_NotifyFocusStolen`), not polled: `ActivateChat` delivers
  synthetic loss edges to every watched box, and its `DeactivateChat`
  bookkeeping edge can clear the flag on the bypassed box itself. Defenses:
  our own `OpenChat`/`ActivateChat` calls are wrapped in `_suppress*` flags,
  the clear-poll only fires for the bypassed box outside `_bypassOpening`,
  and deferred intercepts gate on `EditBox._bypassUntil` — a timestamp
  nothing else clears. Do not "simplify" the timestamp check into a flag
  read; that reintroduces the IM-style focus steal.
- Do NOT nil-guard required Blizzard APIs (`ChatFrameUtil.X`, `C_*` calls,
  `BNet_GetBNetIDAccount`, `hooksecurefunc`, `issecretvalue`/`canaccessvalue`,
  `C_Timer`, `DEFAULT_CHAT_FRAME`, `UIParent`, `ChatTypeInfo`, `Enum`, ...).
  If Blizzard renames or removes one, the code must error loudly — a silent
  `X and X.Y` fallback hides the incompatibility. Keep `pcall` where it
  guards documented *runtime* faults (secret/taint comparisons, protected
  internals, send errors) and keep presence checks for genuinely optional
  surfaces: third-party addon APIs/bridges, load-on-demand objects, widget
  duck-typing, input validation, and deliberate capability probes
  (`LockdownPolicy:HasAddOnRestrictionAPI`, `Utils:HasRegionalUniqueNames`,
  the `IsForeverClient` detection block).
- Name harvesting (`Names.lua`) scales with social-graph size (guild
  roster, friends, Battle.net): `GUILD_ROSTER_UPDATE` fires for presence
  churn that never changes the member list, and a full re-harvest per
  update measured 8.8 ms/frame plus a 54 ms combat-exit flush on a
  roster-heavy RP realm (loaded guild + slow CPU). Keep the gates ahead of
  every string op, the guild source count-gated with a slow periodic
  refresh, large rosters chunked per frame, and the exit flush free of
  whole-roster synchronous work. Profiles on dev machines with cold
  rosters look innocent — the cost only shows at roster scale.
- `Utils:HasRegionalUniqueNames` is a live probe by contract: the test
  suite toggles the global between calls and asserts fresh reads, so it
  must never be memoised (a session cache broke `test_forever_names`).

## Design notes

- Language judgement (normalisation, phonetics, tokenisation byte-sets,
  casing, affixes, keyboard layouts, word-shape sanity, blocklist hashes)
  lives in dictionary-engine addons (`Dictionaries/*/Engine.lua`), not in
  `Src/Spellcheck*`. Core owns mechanics only: edit distance, ranking,
  caches, YAS feedback, dictionary lifecycle. Engines must satisfy the
  contract in `Documentation/Dictionaries.md`; registration validates and
  probes everything, and a runtime engine error purges the engine plus all
  dictionaries bound to its family. Never reintroduce language-specific
  fallbacks in core — delegate via `Spellcheck:_SafeEngineCall` and the
  `Spellcheck.*` engine delegates instead.
- The single-line multiline onboarding hint is runtime-only and is owned by the
  overlay lifecycle. It is created lazily as a non-interactive UIParent child so
  screen-space positioning remains correct across scaled or undocked chat
  frames; its session flag is not persisted because it should reappear after a
  reload. The overlay hide hook cancels its timer because multiline entry hides
  the overlay directly rather than going through `EditBox:Hide()`.
