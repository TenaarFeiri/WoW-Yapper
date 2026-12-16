# 2.4.13

### Bug Fixes
- Time-sliced the suggestion candidate pipeline. The cold `GetSuggestions` build ran as one monolithic pass — 26-55 ms for short words (the largest candidate pools), a dropped frame whether it ran inside the Shift+Tab key handler or in the pre-warm's background timer. The evaluation is now a resumable job (`_BeginSuggestionBuild` → `_SuggestionBuildStep` slices of 200 candidates → `_FinishSuggestionBuild`): the synchronous path drives it to completion inline with byte-identical results, and the pre-warm drives the same job across timer ticks so no frame carries more than a few ms of suggestion work. Pool order, per-candidate logic, dedup, the shared check cap, abort conditions, sorting, and the cache key are exactly the original's — golden parity tests cover sync-vs-chunked equality across early returns, multi-slice pools, and the `#out>=100` abort. Also reordered the candidate shape filter ahead of the blocklist hash chain (result-identical: shape-failing candidates were hashed and then skipped anyway), cutting `HashWord`/`Deleet` work on the pool's long tail.
- Fast-pathed the canonical text/cursor reads. `Recolour.CanonicalText`/`CanonicalCursor`/`CanonicalTextAndCursor` re-stripped the full text (and re-walked it for the cursor) on every call — 3-6 readers per keystroke measured `StripDisplayEscapes` at 1688 calls / 59 ms self per 30 s of typing, the single largest self-time block. A per-widget snapshot keyed on the raw text now shares one strip and one cursor walk per text state; secret fallbacks (`_yapperLastCanonical`) and escape-clamping behaviour are unchanged.
- Pre-warms the suggestion cache off the input path. The cold `GetSuggestions` build ran synchronously inside the Shift+Tab key handler and measured 26 ms — a dropped frame. `UpdateActiveWord` now schedules an idle-debounced (0.35 s) background build for the misspelled word under the cursor, populating the identical cache key the keypress hits; results are unchanged, only the timing. A burst of keystrokes never runs the pipeline per keystroke (rescheduling cancels the pending build).
- Memoised `Spellcheck:IsWordCorrect` verdicts. The scan window re-asks unchanged neighbour words every keystroke, dragging ~24k helper calls per 30 s of typing (HashWord, Deleet, engine lookups, name checks). Verdicts are cached per word in a bounded map invalidated on user-dictionary mutation (`TouchUserDict`), dictionary/engine lifecycle, the session name registry epoch, and locale changes — including the affix `(true, true)` pair.
- Moved YAS cap maintenance off the send path and wired up the dead background job. `RecordUsage` ran full-table prunes inline once the learning tables reached cap (~25 ms combined per send: 11 ms freq + 14 ms bigrams, full sorts with per-comparison date arithmetic). The prunes now precompute scores (identical eviction order), the record path defers cap sweeps to the chunked background consolidation job — which existed but was never scheduled, so count decay and stale-intent eviction had never run — and the job bounds both tables to ~90% of cap. Tables may briefly overshoot cap between sends.
- Fast-pathed the user-dictionary and YAS learning getters. `Spellcheck:GetUserDictStore`/`GetUserDict` re-ran their `EnsureTable` structure blocks and migration scan on every call, and `YAS:GetLocaleDB` re-ran its seven-table retrofit block — all on the per-keystroke spellcheck word-check and autocomplete ghost-text paths. A 5-chunk emote post measured 2430 `EnsureTable` calls (~0.87 ms); the structure is now ensured once and the steady state pays zero, with the legacy-flat migrations and stranded-partition folds still running exactly as before (the folds are what consume parked data, so they stay on the hot path deliberately).
- Fixed extended (multi-chunk) emotes in the open world stalling after the first chunk. The queue's EMOTE policy allowed chunk delivery without a hardware event, but open-world `SendChatMessage` requires one — chunk 1 (sent inside your Enter press) went out and every later chunk was silently blocked, wedging the queue behind a "Press [Enter] to continue" prompt and, because the overlay refuses to open while a queue is active, taking Yapper's unlimited-text editor with it until a /reload. Open-world EMOTE posts now ride the same hardware-gated, prompt-per-chunk policy as SAY/YELL (instance EMOTE keeps auto-delivery).
- Fixed sends being forced into a draft ("Draft saved. Press Enter after combat ends to resume.") with no combat happening. The send-time draft gates now verify `C_ChatInfo.InChatMessagingLockdown()` itself instead of the broader restriction probes, whose memoised/event-driven state can transiently read locked while messaging is still usable.
- Fixed the 12.x Combat restriction type (active through every plain fight) dead-keying Yapper in the open world: slash commands no longer draft with "Draft saved" during ordinary combat, and the chat keybind overrides are no longer suppressed on `PLAYER_REGEN_DISABLED` — the handback regime is now chat messaging lockdown plus the instanced restriction types (Encounter/ChallengeMode/PvPMatch/Map), matching what the handoff comments always claimed. Taint guards on native-state touch points still cover every restriction type including Combat.
- The lockdown FSM's 0.25 s poll now requires a start edge to hold across two consecutive polls, and both the overlay and multiline idle handoff timers re-verify the lockdown before drafting — a lockdown that lifted (or a transient probe flap) during the 1.5 s idle wait keeps your editor open instead of saving a draft.
- Fixed issue where Yapper was doing excessive, unnecessary work during certain BN friend events, which could cause stuttering.
- Fixed the name-harvest pipeline scaling with social-graph size. `GUILD_ROSTER_UPDATE` fires for presence churn (members logging in/out) that never changes the member list, and each update triggered a full re-harvest of the guild roster through the debounced dirty-sweep path. On a roster-heavy realm (loaded RP guild, slow CPU) this measured 8.8 ms/frame of constant load, a 54 ms combat-exit flush, and 1873 `Names.Add` calls per 18 s window. The guild source is now count-gated — an unchanged `GetNumGuildMembers()` within a 5-minute window skips the harvest, with a slow periodic refresh as the safety net for same-count changes — large rosters are harvested in 40-member per-frame chunks (first chunk synchronous, so small rosters and the test harness stay deterministic), and `Names:Clear()` resets the gate state and cancels in-flight chunk jobs so post-purge rebuilds still happen.
- Memoised the restriction-state gates. `LockdownPolicy:HasAddOnRestrictionAPI` is a static capability probe that was re-evaluated ~13.2k times per combat engagement; it now computes once and caches. `LockdownPolicy:IsAnyAddOnRestrictionActive` looped every `Enum.AddOnRestrictionType` through pcall'd C calls on each invocation; it now memoises its answer with a 0.1 s TTL and invalidates on `ADDON_RESTRICTION_STATE_CHANGED` via a lazily-registered watcher. The TTL bounds the one window event invalidation cannot cover — the Activating dispatch precedes enforcement, so a read at that moment can cache a stale "clean" — and the per-value `IsSecret` gates keep that brief window safe. Combined with the harvest fix, the gate chain collapsed from ~27k calls / ~49 ms per engagement to double digits.
- Memoised `Spellcheck:GetLocale` (the resolution body moved to `Spellcheck:ResolveLocale`), invalidated on `ApplyState`, `RegisterDictionary`, `_PurgeEngine`, and `UnloadAllDictionaries` — the only lifecycle events that can change the answer. Previously every spellcheck rebuild, suggestion lookup and send re-ran the full config fan-out (`GetConfig`: 9343 → 167 calls in a 14 s typing window; memory churn +355 KB/s → +15 KB/s).
- Removed the unconditional YAS prune pair from `Spellcheck:HideSuggestions`. It fired twice per suggestion show/hide cycle — i.e. on every word transition while typing — building full key arrays and sorting at-capacity tables, measuring 38% of spellcheck self time. Learning tables are pruned lazily at insert time by the record paths' capacity gates.
- `Spellcheck:EnsureLocale` now checks availability before touching `LoadDictionary`, and `Spellcheck:GetDictionary` respects `_failedLocaleLoads` for its retry: a locale that failed to come up (dictionary addon missing or disabled on disk, purged engine) no longer re-runs the dictionary builder — which copies the full word/phonetic tables — on every lookup.
- Measured impact on the roster-heavy profile: Yapper CPU share 8.83 ms/frame (29%) → 0.22 ms (1.0%), slowest call 54 ms → 0.17 ms, efficiency grade F → D; typing profile CPU 0.15 ms/frame → 0.038 ms, grade C → A.

# 2.4.12

### Changes
- TOC update.

### Bug Fixes
- Made handoff mode significantly more aggressive during restrictions.
- Keybinds are handed back off to Blizzard when restrictions are in place, fixing responsiveness issues.
- Whispering and /r should no longer break as easily after restricted content.
- Secret attributes and vars should no longer cause error *messages* the way they used to, which will stop
  the spam and protect basic function. However, if you are affected by the secret cascade bug (no word on
  when it will be fixed), Yapper will look visually broken and will still require a /reload.
- New cleanup routines before restrictions activate should fix issues with reading secrets inappropriately.
- Zoning out of restricted content should no longer trap you in lockouts.
- Fixed channel labeling drawing over typed text, and shrinking with every chat open.
- Fixed channel colour settings (AGAIN) which were incorrectly applied with the global profile.
  If you were affected by this issue, you will likely either have to reset Yapper or go into settings and
  sort out colours yourself to benefit from the fix.
- Fixed the minimap button visibility setting doing nothing.

# 2.4.11

### Bug Fixes
- Fixed issue where sometimes you could whisper the wrong target accidentally.
- Added warning frame for workaround for secrets issues in keystones with whispering.

# 2.4.10

### New Features
- Search feature in settings.
- Preview pane in multiline mode lets you see how your posts are broken up.

### Bug Fixes
- Reverted to an old, stable build of Yapper and re-implemented a new fix to raid secrets and watchdown recursions.

# 2.4.9_1

### Bug Fixes
- fix recursion issue with new watchdog.

# 2.4.9

### Bug Fixes
- Fix BNet breaking AGAIN (secret fix unfixed bnet whispers)

# 2.4.8

### Bug Fixes
- Fix secret issues in raids.

# 2.4.7_2

TOC update.

# 2.4.7_1

### Bug Fixes
- Fixed Prat being very violent with Yapper. It should work now.

# 2.4.7

### Bug Fixes
- Fixed invisible typed text: under "IM Style" chat (`chatStyle=im`), Blizzard's active-window bookkeeping could hide Yapper's input widget while its frame stayed visible.
- Fixed a misdirected send when a message was started during combat and sent after combat ended: the post-combat channel resync was pulling the native editbox's stale attributes over the open composition, so a whisper composed mid-fight could go out to /say or to the previous whisper partner. The resync now leaves a visible Yapper editor's channel alone.
- Hardened native editbox attribute reads against a whole-secret editbox.

# 2.4.6

### New Features
- Dictionaries are now isolated from the core spellchecking engine, and control their own logic! This means anyone can make a dictionary to add to Yapper's language support! :D
- Dictionary addons now own everything language-specific: word tokenisation, normalisation, phonetics, affixes/morphology, casing rules, variant spellings, keyboard layouts, and blocked-word lists -- all through a validated `RegisterLanguageEngine` contract.
- Language families are owner-locked: only the addon that registered a language engine may replace it, and dictionaries can only bind to a valid engine.
- A faulting language engine is automatically purged along with its dependent dictionaries instead of corrupting spellcheck state.
- Full dictionary-authoring documentation added in `Documentation/Dictionaries.md`. (GitHub)
- UI strings are now localisable.
- YAS is now genuinely adaptive rather than a fixed lookup table:
- YAS learns to tell accidental typos from intentional spellings (like your RP name) by watching whether you see suggestions and still send the word unchanged, whether you always spell it the same way, and whether you correct it -- consistently-misspelled-but-deliberate words stop being flagged.
- YAS now has basic context-awareness and learns which words you actually write after other words and favours candidates that fit your habits.
- YAS now has error-profile learning; your habitual slip pattern (such as transposing letters, dropping doubles, specific letter confusions) now generalises and learned corrections help beyond the exact typo you made.
- YAS now implements learned scoring. The suggestion weights adapt to how *you* pick corrections, with a self-evaluation circuit breaker that regresses the model if YAS-surfaced picks keep getting re-corrected.
- Autocorrect (opt-in): fixes obvious mechanical typos (transposed, missing, or extra letters -- like "tihs") the moment you finish a word, plus anything YAS has learned to be confident about. Undo instantly with Backspace, Ctrl+Z, the Undo toast, or "Restore" in the suggestion popup. A reverted correction is not re-applied automatically, but if you make the same correction yourself YAS takes the hint and it can autocorrect again.
- New toast notifications: a small card appears when YAS learns a word into your dictionary (Keep / Unlearn / Ignore) and after each autocorrection (Undo). It positions itself clear of the chat frame, edit box, multiline editor, and suggestion popup, and pauses its timer while hovered.
- Autocomplete quality-of-life: accepting a suggestion only adds a trailing space when the next character can start a word; if you immediately type `.`, `,`, `!`, `?`, `;`, `:` or a closing `"`, the space snaps after the punctuation like on a phone keyboard. Ghost text no longer appears mid-word.
- Autocomplete now weighs context: YAS remembers which words you usually type after a given word, so the completion for "the quick br" prefers your habits over raw frequency.
- The What's New and welcome popups now offer spellcheck, autocomplete, adaptive learning, and autocorrect toggles. Enabling spellcheck asks which dictionary language to load first. Autocorrect stays greyed out until spellcheck and adaptive learning are both on, in settings too.
- Player names are recognised for free: Yapper keeps a session-only list of character names it sees (party, raid, friends, guild, Battle.net, and people chatting around you) and treats them as vocabulary -- party member names are no longer flagged as typos or rewritten by autocorrect, and autocomplete can finish a name you've seen this session. Nothing is saved to disk, name handling is Forever-aware (Firstname Lastname counts, realm suffixes don't), and all harvesting stops completely during combat and addon restrictions.
- You may now post more than two links in a single post.
- Map pin sharing workaround: shift-clicking a waypoint pin still posts the waypoint link into chat like always, and since 12.1's clipboard copy can't run while a chat addon is installed, Yapper shows a small card with the /way command preselected instead -- Ctrl+C to copy, Esc to dismiss. It never appears during combat or a pet battle.
- Links from bags, TRP3, map pins, and other addons now insert into Yapper exactly as they would into the default chat box -- while the editor is open, Yapper claims Blizzard's active-editbox slot so the standard link-routing code finds it.

### Technical Changes
- Removed the built-in English fallback engine. All language behaviour now flows through the registered engine contract, and dictionaries ship their own engine which controls spellchecking logic.
- YAS phonetic-bias learning and phonetic autocomplete now actually work. `Spellcheck:GetPhoneticHash` never existed, so those paths were silently dead until the engine delegate exposed them.
- All YAS learned data is strictly bounded and periodically consolidated in small per-tick chunks, so it can't grow memory unbounded or stall frames.
- Autocorrect scaffolding from earlier betas is now live: confidence tiers, vetoes, a bounded shadow decision log, and an undo ring, plus the `Autocorrect` block in the engine contract (dictionaries can supply compound splitting, confusion-pair seeds, vetoes, and confidence ceilings). The English engine ships a confusion-pair seed and a `ClassifyBoundary` implementation that exercises the contract while deferring to core defaults.
- Dictionary bundles are now contract-validated at registration: phonetic postings must be 1-based indices into the bundle's own word list, and malformed data rejects the dictionary loudly instead of silently degrading suggestions.
- `Src/Names.lua`: a bounded (256-entry) session-only ring of observed player names. Every ingress is gated through `Utils:IsSecret`, no collection runs while `InCombatLockdown()` or any `Enum.AddOnRestrictionType` is active, and entering a restricted state purges the buffer. `Spellcheck:IsWordCorrect` treats a known name as correct, which also makes it untouchable to autocorrect's split/join fixes.
- Message splitting now follows WoW's real two-axis budget: `ChatFrameEditBoxTemplate` budgets 255 *visible* bytes plus 1023 *invisible* (markup) bytes, so a hyperlink only spends its displayed `[name]` against the limit and colour/link markup is charged separately. `Chunking:Measure` reports both axes and `Chat:SendPosts` validates against them.
- Queue hardening for delayed chat confirmations: stalled-and-requeued entries are timestamped (`_stalledAt`), a matching late echo consumes the requeued copy instead of resending it, and a requeued head older than 20 seconds is dropped as presumed-delivered. `CHAT_MSG_GUILD` and `CHAT_MSG_GUILD_DISCORD` now satisfy each other's acknowledgements (Discord-integrated guilds can echo either event), guild sends use a 3x stall window matching the slower community backend, and a readable sender-GUID mismatch now rejects an event before the secret-payload shortcut can consume it.
- Chat compatibility rework: instead of wrapping `GetActiveWindow`/`FocusActiveWindow` -- addon functions in those slots taint every stack that reads them, which is what 12.1's protected `CopyToClipboard` blamed on the map-pin click -- Yapper now claims `ACTIVE_CHAT_EDIT_BOX` directly while visible and clears `CHAT_FOCUS_OVERRIDE` on every hide path. Focus transitions are polled rather than script-handled, so addon Lua never runs inside a foreign protected stack. The waypoint intercept goes through the map canvas's `AddGlobalPinMouseActionHandler` registry, the taint-aware extension point Blizzard built for this -- no Blizzard mixin or pin-frame fields are written. The full taint model and the write inventory are documented in `Documentation/Internals.md`.

### Bug Fixes
- BNet whispers should now work correctly in tabs.
- Notification toasts no longer jump to the bottom-right corner when the chat window sits near the top of the screen; the placement solver can now also settle below or beside the chat frame.
- Mechanical-typo candidates (transposed or dropped letters) were starved by the suggestion budget on large dictionaries -- "doign" never produced "doing" until you had already taught YAS the correction. Autocorrect also weighs keyboard distance now, so a far-apart letter swap like "deign" no longer wins on confidence alone.
- Phonetic matches now keep their score boost no matter which suggestion path surfaced them, so "tihs" ranks "this" first instead of behind looser sound-alikes like "thus".
- Autocorrect could never fire on a fresh profile: it classified candidates against a learned-data partition that did not exist yet, so every check silently bailed.
- Reverting an autocorrection once could lock that word out of autocorrect permanently, and fixing it yourself dug the hole deeper instead of clearing it.
- Autocorrect now evaluates the top few suggestions and applies the most confident one instead of trusting dictionary rank alone.
- Ghost text no longer follows the caret: moving the cursor with arrow keys, clicks, or Home/End now dismisses the suggestion instead of re-rendering it inside an already-typed word.
- Autocorrect now fixes misplaced spaces: two non-word fragments joined by a stray space merge when the result is unambiguous ("whe nthere" -> "when there"), and a run-together word splits when exactly one two-word decomposition exists ("helloworld" -> "hello world"). It stays conservative: if you demonstrably write a token it would break apart (a name like "BobbySue"), the fix only applies once you've taught it that correction yourself.
- Disabling YAS now actually disables it. Previously, sending a chat line still scanned your misspellings, recorded them, and could silently auto-promote words into your personal dictionary. The setting toggle now stops all observation, learning, and dictionary writes.
- Restored lost learned data: legacy learned vocabulary and personal dictionaries were being migrated into an orphaned `enBASE` partition that nothing ever read; existing users' migrated data is recovered and merged into the correct language partition.
- "alive" was missing from the English dictionaries (it existed only in the Australian delta); it is now part of the shared base wordlist, along with "performative" and "preformative".
- Fixed a whole class of false misspellings: the upstream Hunspell wordlists derive "-ive" words via affix flags ("ale" -> "alive") rather than listing them, and dozens had never made it into the shared dictionary ("conducive", "innovative", "coercive", "immersive", "reclusive" and friends existed only in the Australian wordlist, invisible to enUS/enGB users). The English engine now understands the -ive suffix, plus the "-ier"/"-iest" comparative fold ("cozier" -> "cozy", "cosier" -> "cosy"), so these forms resolve correctly on every locale. The same upstream audit added the "-able" suffix ("blame" -> "blamable", "agree" -> "agreeable"), completing parity with the productive suffixes the source wordlists derive via flags. A new gating smoke suite (`test_dict_smoke`) now loads every shipped dictionary and engine through the real registration path and asserts high-frequency word presence, affix-resolved forms, and known typo->correction pairs per locale -- so an upstream source hole or a malformed regeneration fails CI instead of shipping silently.
- Fixed learned suggestions that still flagged after you picked them: YAS stores corrections punctuation-stripped, so a learned "i'm" could resurface as "im", and stale learned entries could even re-offer the misspelled word itself underneath the split suggestion. Learned candidates are now only suggested if they'd actually count as a correct word; the learning itself still boosts the real dictionary match.
- Suggestion cache now correctly refreshes when YAS learns (frequency, rejections, and clears now invalidate cached scores); previously a candidate you rejected could immediately reappear.
- YAS word-sanity checks now respect the configured n-gram size instead of silently disabling themselves.
- Learned words are now keyed through the same normaliser as everything else, and word-count caps stay accurate when entries are promoted or cleared.
- Regional phonetic suggestions were completely broken: the English locale dictionaries (enUS/enGB/enAU) shipped phonetic indices pointing past their own word lists, so phonetic candidate gathering found nothing (or the wrong word).
- Phonetic matches that existed in both the base and a regional dictionary only ever showed the regional ones, and a shared phonetic key shadowed the base list. Candidate gathering now walks the whole inheritance chain and unions both.
- Fixed phonetic divergences between the shipped engines and the dictionary generators: repeated-letter runs collapsed differently (zzz -> S, not SS), and non-ASCII characters could be dropped entirely because Lua's `string.upper` is ASCII-only.
- The blocklist generator only hashed one word form. Anything with apostrophes, digits, or non-ASCII characters hashed differently at runtime and slipped through. It now emits every surface the engine checks, including leetspeak-folded variants.
- A merge-ordering bug in personal-dictionary migration could silently discard stranded migrated words instead of folding them in.
- Forwarded `/join`, `/channel`, and `/chan` no longer run Blizzard's slash handler, which writes the channel name into the chat frame's channel list -- doing that write inside Yapper's tainted execution caused "secret value" chat errors in delves and other restricted content. Yapper now joins via the client API directly; joining works the same, and a freshly-joined custom channel may not display messages until the chat config next refreshes (reload or zone change).
- Arrow-key history recall no longer eats your draft: pressing Up with text already in the box stashes it, and pressing Down past the newest entry restores it -- text, cursor, and the channel or whisper target it was being written in.
- Moved Autocorrect and Toast toggles to the General tab.
- Fixed duplicate chat posts when a server echo is delayed, caused by things like a framerate hitch or a slow Discord-integrated guild backend.
- Clicking an item link while editing a macro, searching a profession recipe, or typing in the Communities chat box no longer yanks focus into chat -- those editors handled the link themselves and keep it.
- Closing the editor through the multiline view or an external addon no longer leaves Blizzard's chat-focus override pointed at a hidden editbox, which could silently eat Enter presses.
- Punctuating right after inserting an icon from the gallery now snaps the trailing space correctly, and typing in another editbox no longer cancels a pending snap on the first one.

# 2.4.5

### New Features
- Support World of Warcraft: Forever! Still in beta.
- Now supports Firstname and Lastname whispers in WoWF.
- The drop shadow can now follow your selected channel's colour (respecting your per-channel overrides) for both the overlay and the storyteller/multiline editor — on by default, with separate toggles under Appearance settings.

### Technical Changes
- Cleaned up a bunch of dead code.
- Cleaned out the use of deprecated functions and replaced them with modern API.

### Bug Fixes
- Corrected some text alignment in the Help page.
- Fixed forwarded slash commands (like `/invite` with no name) erroring with "secret string value" while addon restrictions are active. Yapper now reacts to `ADDON_RESTRICTION_STATE_CHANGED` and cleans up before enforcement; commands that trip a secret check fall back to a saved draft instead of an error.
- Unit-popup Whisper routing now stays untouched while addon restrictions are enforced, so secret unit context never reaches tainted code.
- Fixed lockdown flags occasionally sticking across teleports/loading screens by resyncing cleanup on `PLAYER_ENTERING_WORLD`.
- Hardened editbox attribute reads so secret whisper/channel targets degrade to no-target instead of erroring during non-chat restrictions.

# 2.4.4

### Bug Fixes
- Yapper should no longer override keybindings in housing editor, causing blockage.
- You should now be able to initiate bnet whispers with the Send Message button in your Contacts list.

# 2.4.3

### New Features
- Yapper's settings window now scales with font size for easier viewing.
- Tooltips complete truncated labels.
- Settings buttons now scale (to a reasonable point) with font and window size.

### Bug Fixes
- Speculative fix for issue where sometimes the editbox values can be secret.
- Resolved potential n-gram collisions in dictionaries.
- Fixed a whole lot more secret problems propagating downstream from whispering while in challenge mode (M+).
- Fixed many legal chat commands failing to work after the above changes.
- Fixed issue where right-clicking a target while in an instance would produce a secret error.
- Fixed regression in beta version where emotes didn't fire correctly and necessary compatibility shims were removed.
- Patched a hole with language selection that would absolutely have caused a downstream bug.
- Slash commands that trigger protected actions (like `/m` opening the macro window) now print an explanation during combat lockdown instead of "Interface action blocked".
- Fixed issue where resizing font text in Settings caused text overlap.

# 2.4.2

### New Features
- Yapper now tentatively supports the new Discord integration.

### Bug Fixes
- Fixed lockdown issue when using multiline where non-lockdown combat could trick the system into thinking we are, indeed, locked down.

### Improvements
- Reworked the built-in Help page into a feature-focused quick reference covering chat controls, channels, spellcheck, autocomplete, multiline editing, history, pickers, and Yapper commands.
- Improved compatibility with ChatEditBoxExtender (CEBE) across the current Yapper editor lifecycle, including native editbox suppression and typing-indicator ownership.

### Technical Changes
- Centralized the active N-gram tuning defaults in Core and removed unused N-gram key-cap configuration.
- Removed the obsolete link-protocol registration API; custom atomic text patterns remain supported.
- Removed the deprecated texture-cloning skin-proxy path in favor of the native Blizzard editbox proxy.
- Routed the Verbose setting through Core's profile-aware settings path.

# 2.4.1

### Bug Fixes
- Fixed issue where the new colour sanitiser was too aggressive and broke item links.
- Fixed issue where links were unable to be added to the multiline editor.

# 2.4.0

### New Features

- Misspelled words are now coloured directly instead of being underlined or highlighted.
- Added a first-use hint for multiline mode. It appears once per session and reminds you to press Shift-Enter.

### Improvements

- Spellcheck markings now stay with the text when scrolling, resizing the window, or wrapping lines in multiline mode.
- Replaced the underline-style setting and its two colour pickers with a single Misspelling Colour option. Existing underline colours are carried over automatically.
- Fixed the spellcheck suggestion list and hint appearing in the wrong place when the caret is on a wrapped line in the multiline editor.
- Colour codes pasted into chat, including spellcheck markings, are now removed before sending. They will no longer appear in chat, history, or Blizzard’s editbox during combat handoff.
- Improved opening blurb by shortening it and making clear the difference between OPENING chat with Shift-Enter, and pressing Shift-Enter WHILE Yapper is already open.

### Bug Fixes

- Fixed multiline mode not updating its background colour immediately when proxy mode was enabled. Changes now apply without requiring a reload.
- Fixed issue where post duplication occurred when interrupting Yapper's sending state. This could most often be triggered by opening Yapper while emotes are in transit. You should no longer be able to open Yapper while it's multiposting.

### Technical Changes

- Removed the old underline-rendering system, including its texture pooling, font measurements, scroll-offset calculations, and multiline wrapping logic.
- Added a common canonical-text layer so internal code consistently works with plain text while colour markings remain display-only.
- Simplified outgoing message sanitisation so colour codes are removed in one place before sending.
- Renamed `Spellcheck.UnderlineColor` to `Spellcheck.MisspellingColour`. Existing settings are migrated automatically, and addons using the old API key receive a deprecation warning.

# 2.3.0

### New Feature
- Languages support rewritten. Yapper now applies Languages' dialect substitution and its `[Language]` tag to your posts, built entirely on Languages' public API -- Yapper no longer hooks, wraps, or borrows anything from LibChatFilter.
 - Multi-paragraph posts get the dialect and tag applied per paragraph, since each paragraph is its own chat message.
 - Combat, faction, in-character (TRP3) and non-default-language rules all match Languages' own behaviour.
 - A message recalled from history and re-sent no longer stacks a second tag.

### Bug Fixes
- Fixed the multiline composer taking a completely separate send path from the single-line editbox. Both now use one pipeline, which fixes several inconsistencies at once:
 - Filters registered by other addons (and by Yapper's own bridges) now run for multiline posts too.
 - A stalled send queue is now recovered from when you submit from multiline, instead of the post sitting there.
 - Posts too long for a channel that cannot be split are now rejected with the proper error in multiline, rather than being sent malformed.
- Fixed a send that was cancelled -- by combat lockdown, or by an addon filter -- still being treated as successful, which cleared your editbox and lost the message.
- Fixed chat history recording the *rewritten* message rather than what you actually typed. Pressing Up now returns your own words, and re-sending a recalled message no longer compounds prefixes added by other addons.
- Fixed pasting several paragraphs recording only one history entry; each paragraph is now recalled separately.
- Removed a dead whisper-truncation path that could never fire. Whispers were already being split correctly.

### Under the hood
- `PRE_CHUNK` now fires from the chunker itself, once per post, instead of from the send orchestrator only for oversized messages. Filters that adjust chunking now see every post.
- `PRE_CHUNK` filters can set a `continuationPrefix` that Yapper prepends to every chunk after the first, with the byte cost accounted for automatically.
- `Chunking:Split` now takes an options table instead of six positional arguments.
- Bridges now self-bootstrap rather than rely on Yapper's Chat:Init.

# 2.2.6

### Bug Fixes:
- Fixed channel desync in dungeons (and combat lockdown generally): entering combat lockdown no longer reverts the chat channel to Say.

# 2.2.5

### Bug Fixes:
- No more double input when doing slash open.

### New Feature
- WhisperMessenger support added.
 - KNOWN ISSUE: Some reply keybinds bleed through to WM's window and wipes written text. This occurs with Yapper disabled too, but if I can fix it in my bridge for Yapper users, I will.

# 2.2.4-a

### Bug Fixes
- Tightened up an earlier fix for the posting pipeline addons like Paste use. This should also fix issues with similar addons.

# 2.2.4

### Bug Fixes
- Fix for issue where addons calling ActivateChat to SetText, SendText and DeactiveChat fail with Yapper active.
- - This does not guarantee compatibility but fixes some known issues.
- - Fixes addons that open the chat editbox and drive it directly (e.g. PasteNG's "Default" target) having their message/commands silently dropped while Yapper is loaded.
- Fix inconsistent whisper stickiness... again.
- Fix inconsistent label resizing under certain circumstances.

### Features
- New setting added to enable sticky whisper in non-whisper tabs. Disabled by default.

# 2.2.3

### Bug Fixes
- Fixed a bug where Yapper sometimes required multiple Enter presses to open the editbox after lockdown events (combat, zoning, etc.)
- Fixed German dictionary syntax error that could cause loading failures
 
### Performance
- Editbox now opens faster: reduced input lag from keybind handling and optimized font/label rendering
- Added caching for label fitting and truncation operations to avoid redundant calculations

# 2.2.2

## Bugfixes
- Fixed taint issue where Yapper would block `Copy Character Name` and `Set Focus` from the rightclick menu.
- Attempted fix for a bug which caused `/r` to behave somewhat inconsistently between Battle.Net and Normal Whispers.

# NEW IN 2.2.1
## Channel switching improvements

Clicking channel links ([Guild], [General], etc.) now opens Yapper on that channel instead of Blizzard's editbox. Channel slash commands like `/1`, `/g`, `/p` correctly switch channels in Yapper without showing raw slash text. The speech bubble menu also updates Yapper's channel when it's already open.

## Whisper reliability improvements

Whisper opens now route through a shared retarget path, so right-click whispers and direct whisper actions behave the same way when Yapper is already open. This reduces cases where whisper opens could drift between different code paths or fail silently.

## Better fallback history

If chat falls back to Blizzard's native editbox (lockdown/bypass/handoff), sent messages are now captured into Yapper history and can be navigated with Up/Down in Yapper.

## TRP3 emote labels (when available)

When Total RP 3 is installed, EMOTE labels can use RP display names through Yapper's filter pipeline.

## Proxy mode stability

Stability fixes for proxy mode to make behaviour more consistent between tabs and windows.

## Live channel sync

When you change channels via slash commands (like `/e `) while Yapper is open, this channel is now properly synchronised to the Blizzard editbox, in most cases. Exceptions include lockdown events, among some fringe cases where it can't and for no given reason. \*shrug\*

## Bugfixes
- Fixed issue where text could be wiped by clicking on channels in the chat while writing.
- Fixed stall that occurred when opening Yapper from the speech bubble menu.
- Fixed BNet colour being overridden by legacy code.
- Fixed issue where text could vertically offset on large monitor (technically implemented earlier but documented here, go figure)
- Fixed defect in deferred focus logic which would trigger an error when using self: too late in the lifecycle.
- Fixed edge case where stale whisper/channel metadata could carry over into the next open.

## Compatibility and safety notes
- Yapper no longer delegates posting through LibGopher.
- If LibGopher is detected, Yapper now warns you, identifies the likely owning addon, and offers to disable it with a reload.

**Known issues:**
- Battle.net whisper routing intentionally stays on Blizzard's native path and can still feel different from normal whisper flows.
- If you keep LibGopher-enabled addons active, posting can break while using Yapper; use the new disable prompt if you hit this.

# NEW IN 2.2.0
## IM mode got a serious overhaul

If you use the IM chat style with undocked windows, Yapper should now feel much more natural to use. Clicking on any chat window — docked or floating — opens Yapper anchored to that window. Switching tabs, minimizing, restoring, or closing windows all behave as you'd expect: Yapper follows your focus, remembers which window you were on, and restores the channel you had selected (so if you were typing emotes on a party window, it'll still be emotes when you come back to it).

Minimizing a window now falls back gracefully to whichever window you were using before, and fully closing a window does the same. ChatFrame1 is always the final fallback since it can't be closed.

## Multiline editor positions itself properly

The expanded multiline editor now anchors to whichever chat window you actually opened it from, rather than always treating ChatFrame1 as the reference point. It also won't clip off the top or bottom of your screen regardless of where your chat window lives.

## Clicking the chat area opens Yapper

Previously, clicking the message area of a chat window in IM mode would open Blizzard's default editbox instead of Yapper. That's fixed.

# Patch notes

## 2.2.0
  - **Added bridge for Languages addon**
    - Yapper can now integrate with the Languages addon to provide dialect and language transformation features.
  - **IM mode overhaul**:
    - Clicking the message area of any chat window now opens Yapper on that window instead of Blizzard's default editbox.
    - Undocked windows are now properly tracked. Yapper opens anchored to whichever window you last interacted with, including windows you've dragged out of the dock.
    - Minimizing a window now falls back to the previously active window automatically. Closing a window does the same, always ending at ChatFrame1 if nothing else is available.
    - Maximizing a minimized window restores both focus and the channel you had selected on it (e.g. emote, party, a specific channel number).
    - Closing Yapper in IM mode now properly deactivates Blizzard's editbox behind it, so it fades out and clears as expected.
  - **Multiline editor**:
    - The multiline editor now anchors to the chat window it was actually opened from, rather than always using ChatFrame1 as a reference. Undocked windows position it correctly.
    - Fixed an edge case where the multiline editor could clip off the top or bottom of the screen depending on where your chat window was positioned.
  - **Bugfixes**:
    - Fixed API callbacks not firing on channel changes.
    - Fixed a method name mismatch that caused errors when sending messages in certain configurations.
    - Fixed right-click whispers from the UI not opening Yapper in non-IM mode.
    - Fixed per-tab channel memory not applying correctly when switching between windows/tabs while Yapper is open. Channels are now immediately persisted when cycled, and the outgoing frame's state is saved before the frame swap occurs.
    - Hopefully fixed issue where under some circumstances, Yapper could swallow posts silently, and prevent recovery.
  - **Internal**:
    - Removed roughly 100 lines of redundant guard code and defensive boilerplate that accumulated over time, and split up a file to make maintenance more manageable.


## 2.1.29
  - **Bugfixes**:
    - Fixed a bug where right-clicking a player's frame to whisper would open Blizzard's default editbox and ignore the first message sent.

## 2.1.28
  - **New Feature**:
    - Added support for IM Style chat boxes.
    - Added a new configuration option to hide the default Blizzard editbox when using Yapper's appearance.
  - **Bugfixes**:
    - Fixed issue where Prat's frame sometimes didn't appear when in proxy mode.
    - Fixed issue where cycling tabs in IM Style would automatically open and focus Yapper.
    - Fixed issue where extremely rapid keystrokes could leak through to action bars when Yapper was opening. (this is still a hack and leakage can still occur, just less now)
  - **Compatibility Improvement**:
    - Added a bridge to better support CEBE's integration due to changes in pipeline.
  - **API**:
    - Added API to integrate plugins into Yapper's settings window.
    - Updated Yapper to utilise public API to create and manage settings window.

## 2.1.27
  - **New Feature**:
    - Added support for per-tab channel memory. When you switch tabs, Yapper now remembers the channel you were on and restores it when you return. (May not work with some Chat-altering addons like Chattynator)
    - Opening a whisper tab will now automatically select the whisper target.
  - **Bugfixes**:
    - Fixed issue where long emotes would stall if they managed to hit Blizzard's chat queue, becoming unable to advance.
    - Fixed issue where the tooltip hint for the emote picker did not scale with font size.
    - Fixed issue where addons using Gopher would cause post queue to stall due to the new chat opening pipeline.
    - Fixed issue where the chat editbox would not properly handle tab clicks when Yapper was closed.
    - Fixed issue where Yapper wouldn't adopt the DM target of a whisper tab.

## 2.1.26
  - **Proxy Mode now uses the native editbox frame**
    - This should hopefully improve compatibility, but I can't test it against everything.
  
  - Removed dead code.

## 2.1.25
  - **Proxy skin fixes**:
    - Fixed texture repeat artifacts at the edges of the Blizzard chat editbox in vanilla UI.
    - Fixed darker middle section appearing in the Blizzard chat editbox in vanilla UI.
    - Fixed gray rectangle appearing when using reskinners like Chattynator in proxy mode.
    - Improved handling of addon-modified editboxes to prevent incorrect texture overlays (best efforts).
  - **Lockdown focus fix**:
    - Fixed focus loss in the single-line overlay when entering combat lockdown while typing.
  - **Post queue fix**:
    - Fixed post queue progression with the new keybind system — Enter now correctly progresses stalled queues instead of opening Yapper.
  - Added lockdown logic to multiline mode.
  - Fix multiline not syncing across Yapper and Blizzard.

## 2.1.24
  - Added TRP3 language tracking
    - Hooked into TRP3's API to track when they do language swaps to ensure parity with Yapper.
  - Fixed issue where Yapper would sometimes not correctly open the Blizzard editbox under lockdown.
  - Fixed issue where Yapper would sometimes be unable to pick up on the selected character language.
  - Fixed issue where Yapper would lock up when linking TRP3 items (and presumably other custom links) while using Chattynator.
  - Improved language caching.
  - Update language cache when user learns a new language.
  - Fixed issue where whispering from the friends list no longer worked.
  - Fixed issue where certain colour choices did not propagate up through to the global profile.
  
  - **New Yapper pipeline**
    - Yapper now uses keybind overrides to open and is no longer dependent entirely on the editbox.
    - This change may have regressed some old bug fixes but it's being worked on.

## 2.1.19a
  - **FIXED LOCKDOWN TAINT ISSUE**
  - **Yapper is now a citizen of Blizzard's UI!**
    - So basically Yapper used to work kinda like a parasiting ghost, but it's now properly integrated into the UI.
      In practice, this means snappier performance, better compatibility and you no longer have to see the Blizz editbox flicker.
  - **Bugfixes:**
    - Fixed issue where Yapper wasn't correctly opening the Blizzard editbox under lockdown.

## 2.1.17
  - Fixed an issue where Yapper would freeze under focus change circumstances and become unresponsive.
  - New API:
    - Retrieve and set states via API;
    - Retrieve complete list of registered frames;
    - New callbacks: EDITBOX_TEXT_CHANGED, EDITBOX_LABEL_UPDATED
  - Updated Yapper's internals to consume public API.
  - Fixed bug where Spellchecking tooltips could sometimes break under certain conditions.
  - Added spellchecking callbacks for plugin compatibility.
  - Added new panic condition:
    - If you press your OpenChat keybind (default ENTER) while Yapper is open and it is unable to
      reclaim focus, it enters panic mode. Repeated OpenChat within 1 second without reclaiming focus
      will trigger a recovery attempt that resets the editbox's attributes and tries to aggressively
      wrestle focus back from whatever is keeping it.

## 2.1.15
  - Fixed issue where TRP3 Extended links didn't insert correctly into Yapper. (Thanks Heeni, for the report!)
  - Added new bridge for TRP3.
  - Updated Yapper's Blizzard compatibility layer to be compliant with the expectations of Blizzard's API. (Thanks Solanya for the guidance)
  - Fixed issue where the chunker would split custom link protocols.

## 2.1.14
  - Added new locale-aware affix stripping for English dictionaries (resolves issues with "using", "ing", "ed" suffixes etc).
  - YAS will now intelligently learn missing words that were identified as valid post affix-processing.
  - Added "dog", "dogs" and several other common words back to enBase.
  - **Dictionary Audit**: Pruned the blocked hash list to unblock legitimate words (bog, yellow, zebra, brownie, etc.) that were over-zealously flagged.
  - Fixed "dog" being treated as a misspelling due to a blocklist hash collision.

## 2.1.13
  - Fixed issue causing multipost whispers to stall and be unresolvable.

## 2.1.12c
  - Added support for new Typing Tracker API.

## 2.1.12b
  - Fixed the following text fields being uninteractable after version change: Added words; Ignored words; Blocked words.
  - Stripped even more slurs out of the dictionaries and added them to the blocking hash lists.

## 2.1.12a
  - Fixed memory issue from bloated N-gram compute.
  - Fixed hangs during load due to dict changes.

## 2.1.12
  - *Word Filtering*
    - **Bad word filtering added:** Yapper will no longer suggest, or learn bad words and slurs. These are managed by the dictionaries, and you can add your own blocked words in Advanced settings.

## 2.1.11
  - *NEW FEATURE: Emote Picker*
    - Added a new emote picker which you can open by typing `/` and hitting TAB. This will allow you to browse emotes and search for them by typing them out.
  - *What's New & Better:*
    - **Fresh "What's New" Experience:** Overhauled how we show update notes. You'll only see the notification popup when there's actually something new to read for your current version, and it now includes a dedicated font-size slider so you can make it as readable as you like.
    - **Full Version History:** Ever wondered what you missed? You can now find the complete, scrollable history of every major feature addition, right inside the Yapper settings under the new "Changelog" tab.
    - **Adaptive Learning Protection:** Yapper is now smart enough to ignore slash commands (like `/s` or `/p`) so they don't accidentally get learned as part of your vocabulary and clutter your suggestions.
    - **Re-Whisper Support:** Yapper now supports the Re-Whisper keybind.
  - *Bug Fixes & Stability:*
    - **BNet Transition Fix In Lockdown:** Resolved an issue where the Yapper overlay would occasionally re-open on its own when you were switching from a BNet whisper to a regular chat channel while under lockdown.

-- 2.1.10
  - *New Features & Improvements:*
    - **YAS Opt-out:** Added a toggle to opt out of YAS (Yapper Adaptive Learning Language Model). This stops Yapper from recording your vocabulary and preferences.
    - **Factory Reset:** Added a button in Advanced Settings for a total "clean slate"—wipes all settings, learned data, and history.
    - **Improved Reset:** The standard "Reset to Defaults" is now more thorough, correctly clearing minimap and window positions.
    - **Scrollable Changelog:** The "What's New" popup is now scrollable, allowing you to review the full history of Yapper updates.
  - *Bug Fixes & Stability:*
    - Fixed a rare bug where closing the chat window too quickly could cause a message to be "lost" mid-send.
    - Resolved several "confused" UI states when switching between single-line and multiline modes.
    - Added "UI Guards" to prevent the chat box from resetting while it's busy processing long messages.
  - *Technical Changes (For Developers):*
    - Implemented a background logging system to help squash bugs faster.
    - Exposed new state-logging APIs and fully synchronised the technical documentation.

-- 2.1.9
  - *Bugfix*
    - Fix rare stall case where in some circumstances we get stuck waiting for a pending queue that can never complete.

-- 2.1.8
  - *Bugfix*
    - Fix for issue #34 where languages sometimes fail to resolve correctly for whispers.
    - Blizzard skin proxy is now off by default, in case of a reset.
    - Fix for issue #33 where the new Global Profile would sometimes reset on a version change.

-- 2.1.7
  - *Chat Fixes*
    - Language should now persist correctly when selected, in all of Yapper's modes.

-- 2.1.6
  - *Bug Fixes:*
    - Spellcheck: fixed English variant dictionaries (enUS/enGB/enAU) reporting every word as misspelled when the base dictionary was not pre-loaded or was purged during a locale switch.
    - Spellcheck: `PurgeOtherDictionaries` now protects any dictionary currently serving as a base for another loaded dictionary, preventing destruction of the `enBase` chain during variant switches.
    - Fixed issue where Yapper could not remember config between global and local profiles.
    - Fixed issues where languages did not (re)load properly when changing profiles (in cases where you had a different language active for different profiles)

  - *Tweaking*
    - Tweaked YAS's numbers.

-- 2.1.5
  - *Bug Fixes:*
    - **BNet whispers:** Fixed target resolution when Gopher is active so name-based BN targets are resolved before bridge handoff.
    - **WIM compatibility:** Tightened overlay suppression to require actual WIM editbox focus, preventing non-whisper opens from being suppressed when a WIM window is only open in the background.
    - Tightened up the whisper pipeline a little to try and squash a stall.

-- 2.1.4
  - *Bug Fixes:*
    - **Overlay language stickiness:** Fixed editbox reopen language selection so sticky `LastUsed.language` is no longer overridden by Blizzard's auto-reseeded default language on non-target opens.
    - **Slash chat mode language retention:** Fixed `/s`-family chat mode switches (`/s`, `/y`, `/p`, `/ra`, `/g`, `/i`, `/o`, `/rw`, `/e`, `/em`, `/me`, `/emote`) no longer clearing the selected language.

-- 2.1.3a
  - *Bug Fixes:*
    - **Dictionary Loading:** Fixed TOC load order issues which was preventing dictionaries from showing up under Yapper.

-- 2.1.3
  - *API & Architecture:*
    - **Internal Dogfooding:** Re-wired the message chunking module to consume the public `GetDelineator` API. This ensures that any architectural changes to configuration paths are immediately validated by the core splitting engine.
    - **Documentation:** Backfilled `GetDelineator` into the API documentation and updated all method anchors to reflect recent code shifts.

-- 2.1.2
  - *Bug Fixes:*
    - **Global Profile inheritance fixed end-to-end:** Enabling "Use Global Profile" now correctly clears character-local overrides for syncable categories so account-wide values are immediately applied (including appearance/theme colours) without requiring a reload.
    - **Push to Global now includes sync-safe System settings and deep-copies values:** Theme choice and other global-safe system options now migrate correctly, with local-only values like `FrameSettings.MainWindowPosition` staying character-specific.

-- 2.1.1
  - *Performance:*
    - **Faster autocomplete on every keystroke:** Rebuilt the personal-vocabulary (YAS) lookup used for ghost-text predictions. Yapper previously scanned your entire learned vocabulary (up to 2,000 words) on every character typed. It now binary-searches a sorted index, so autocomplete stays smooth even when your YAS is full and you're a fast typist.
  - *Bug Fixes:*
    - **"Maximum chat history lines" setting now actually works.** The slider in the Advanced settings page was wired to a default constant rather than the configured value, so adjusting it did nothing — Yapper always kept 50 lines. It now respects your setting.
    - **API error reporting (developers only):** Fixed two latent error paths in `_G.YapperAPI` that would have thrown "attempt to call nil" if a third-party addon ever registered more than 50 filters or callbacks on the same hook. The cap has never been hit in practice, but the error handler itself is no longer broken.
    - **Multiline Autoscroll:** Fixed an issue where the multiline editor would not automatically scroll down when you breached the bottom of the view.

-- 2.1.0
  - *Major Features:*
    - **Global Settings Profiles:** Added support for account-wide settings. Enable "Use Global Profile" in General settings to sync your preferences across all characters via the account-wide `YapperDB`.
    - **Global Sync Tool:** Added a "Push to Global" button to easily migrate your current character's setup to the new account default.
  - *Structural & Memory Optimizations:*
    - **LOD Dictionaries:** Dictionary locales have been moved to their own Load-on-Demand (LOD) addons. This significantly reduces the base memory footprint of Yapper for users who don't use the spellchecker or only use specific locales.
  - *Stability & Bug Fixes:*
    - **Focus Stability (Issue #21):** Refactored the EditBox focus engine with a triple-layered defense (deferred focus, re-entry guards, and multiline parity) to resolve C stack overflow crashes during chat transitions.
    - **Spellcheck UI:** Added an in-game warning and helpful CurseForge link when enabling spellcheck without any dictionaries installed.

-- 2.0.4a
  - *Bridge Fixes*
    - Fixed an issue where the TypingTrackerBridge would not send signals to the correct channels.

-- 2.0.4
  - *Bugfixes:*
    - Fixed an issue where Blizzard skin proxy mode made the multiline editor render transparently.
    - Fixed an issue where spellcheck highlighting desynced from the text in the multiline editor when the text wrapped across multiple lines.

-- 2.0.3
  - *Bugfixes:*
    - Fixed issue where the post queue would get stuck if you posted to Party, Instance or Raid Chat while you were a leader in one or more of these.
    - Fixed a bug where YAS didn't correctly boost words to the autocompleter.
    - Fixed numerous visual bugs in the overlay, ghost text and the multiline editor.
    - Fixed minor alignment bugs in the settings dialog.

-- 2.0.2
  - *Bugfixes:*
    - **Multiline Underline Alignment:** Spellcheck highlight underlines in multiline mode were drawn 1 px too far right. Fixed.
    - **`math_min` crash fix:** Fixed a `nil value` error in `Autocomplete.lua` when the dismissal penalty code ran — `math_min` was used but not localised.

-- 2.0.1
  - *Structural Cleanup:*
    - **Monolith Split:** The three largest files — Interface.lua (4 100+ lines), Spellcheck.lua (3 300+ lines), and EditBox.lua (2 900+ lines) — have each been broken into focused sub-modules. Spellcheck now loads as 6 files, EditBox as 5, and Interface settings as several panel files.
    - **Spring Cleaning:** Purged a lot of legacy "orphaned" code and redundant N-gram relics that were just taking up space. The engine is leaner and faster.
    - **Hardened Initialisation:** Added better sanity checks during boot. If something critical (like the UI cache) fails to load, Yapper will now tell you exactly what went wrong instead of failing silently.
  - *Stability & Bug Fixes:*
    - **Memory Management:** Killed off several memory leaks and ensured dictionaries don't duplicate on reload.
    - **Dictionary Base Protection:** Fixed a bug where switching locale could unload the base dictionary that a delta locale (e.g. enGB) depends on, causing the spellchecker to go partially blind.
    - **Fixed "Confused" Suggestions:** Resolved a bug where the spellchecker would occasionally point at the wrong words in a sentence.
    - **UI Polish:** Fixed alignment issues in the settings menu where buttons and input boxes were getting cut off.
    - **Visual Fixes:** Suggestions no longer "travel to Narnia" on long, sideways-scrolling messages.

-- 1.2.5
  - *Major Spellcheck Overhaul:*
    - **Better Word Recognition:** Fixed cases where obvious misspellings were being ignored or given poor suggestions.
    - **Apostrophe Fix:** Fixed a bug where words with apostrophes weren't being recognized correctly.
    - **Search Logic Fix:** Repaired a hidden bug that was making the engine work way harder than it needed to, resulting in much faster and more accurate suggestions.
    - **Speed Improvements:** Removed some slow background processes that were causing the game to hang when loading large dictionaries.
    - **More Accurate Suggestions:** Increased how many words the engine looks at, ensuring high-quality suggestions for common words.
    - **Improved Accuracy:** The spellchecker is now significantly smarter, frequently guessing the right word first in our internal stress tests.

-- 1.2.4
  - *Overlay improvements:*
    - **Unfocused Persistence:** The overlay can now stay open while allowing keyboard input to propagate back to the game (WASD, abilities) when unfocused.
    - **Graceful Handoff:** Added a "wait-to-close" mechanism for combat lockdowns; Yapper now waits for you to stop typing (1.5s idle) before handing over to Blizzard's secure editbox.
    - **Keystroke Handling:** Updated focus transitions to prevent "leaking" final keystrokes (like Enter or ESC) to the game world menu systems.
    - **AutoFocus Fix:** Resolved an issue where the overlay would aggressively steal focus when attempting to click into the game world.
  - *Interface & Settings:*
    - **ESC Support:** The main Settings window can now be dismissed with the ESC key.
    - **Focus Trapping:** Text inputs in the interface now trap Enter/ESC to defocus rather than closing the entire panel.
    - **Theme Overrides:** Added `allowRoundedCorners` and `allowDropShadow` theme flags. 
    - **Live Proxy Sync:** Toggling the "Blizzard skin proxy" now applies immediately to the live overlay.
    - Visual settings are now dynamically disabled and labeled when restricted by a theme or the Blizzard skin proxy.
  - *Bug Fixes:*
    - Fixed a critical widget pool corruption bug involving `ResetButton` double-registration.
    - Resolved an issue where dropdown menus would fail to update their state after a reset.
  - *Advanced Visuals:* Added new theme customisation options for the chat overlay!
    - Added **Rounded Corners** toggle (utilises Blizzard's native tooltip toolkit).
    - Added a new, toggleable **Drop Shadow** visual to the overlay.
    - Shadows are fully configurable: adjustable thickness, colour, and opacity.
  - *Spellcheck Customisation:*
    - Added new colour pickers for the spellchecker. You can now customise the colours for both the standard underline and the highlight style, individually.
  - *Rendering Improvements:*
    - Isolated spellcheck texture rendering and font measurement to prevent layout invalidation loops.
  - *Internal Cleanup:*
    - Switched `OnCursorChanged` handling to `HookScript` for better interoperability with other UI modifications.

-- 1.2.3a
  - Fixed an issue with the fallback minimap button being misshapen.

-- 1.2.3
  - *Massive feature update:* Integrated a real-time spellchecker into the edit box!
    - Includes English (US) and English (UK) dictionaries by default.
    - Extensive customization options added to Settings (underlines, minimum word length, suggestion counts, etc.).
  - *Major backend overhaul:* The entire chat routing and queueing pipeline has been refactored to an event-based system.
    - Resolves multi-link chunking breaking and failing silently.
    - Fixes persistent stalls when posting to community channels (C_Club).
    - Removed manual batching and throttle settings as the new pipeline handles this automatically and reliably.
  - Fixes critical chunking issues with WoW's item quality colour codes, which were causing problems with item linkage.
  - Added new Editbox background theme colours specific to BNet Whispers, Channels, and Communities to match Blizzard defaults.
  - Added a new 'Recover on Escape' setting - allowing you to choose whether pressing Escape saves your text as a draft or discards it. (This was backported to 1.1.4)
  - Various performance optimizations and persistence bug fixes.
  - Fixed issue where attempting to link a transmog set from the transmog window caused a conflict.
  - Fixed issue where the Blizzard EditBox was able to open above Yapper on a second open.

-- 1.1.4a
    - Attempted to fix an issue causing text to get stuck in the Blizzard editbox, which resulted in unintended prefilling behaviour when Yapper takes over.

-- 1.1.4
  - Fixed issue where whispers initiated from UI (unit frames, friend lists, etc.) got stuck in sticky mode.

-- 1.1.3
  - Fixed a bug where character language wasn't being set correctly.
  - Started work on a frame refactor to optimise how frames are created and managed.
    (currently does not impact user)

-- 1.1.2b
  - Fixed a bug which caused the truncation of channel chatter to still engage the chunker.
  - Removed single quotes from being counted by continuation persistence.

-- 1.1.2
  - Fixed visual problems with Yapper's frame; it now resembles Blizzard's more closely.
  - Fixed issue where community names were not correctly applied to the label.
  - Fixed limited target channels (whispers, namely) from creating a weird freeze condition by simply...
    not allowing whispers to exceed 255 characters in the first place.
  - Added feature to the chunker where if you are using TotalRP 3, it will attempt to preserve
    its colouring of things like dialogue and emotes in the event of there being a post split.
  - Fixed a problem where being in Housing Editor would cause Yapper to fail to open, thus preventing
    chatting.
  - Fixed issue where the Continue frame would not show while in Housing Editor, in the event of a split
    post.
  
  a.
    - Fixed issue wherein you were unable to chat to party while in a raid. Trust Blizz to know where
      you can chat.

-- 1.1.1
  - Fixed missing colon from labels.

-- 1.1.0
  - Added experimental styling to Yapper.
  - Added experimental Blizzard skin to Yapper's overlay.
  - Fixed issue where some /-commands caused nil errors (hopefully).
  - Added ability to bypass Yapper via keybind & access normal chatbox direct (default: Shift-Enter)
  - When the user presses just /, Yapper should open with the / pre-filled.
  - Redesigned the Settings interface. It's now a lot cleaner.
  - Fixed bug where switching chat tabs opened Yapper.

-- 1.0.7
  - Fixed a bug where the unstick option ironically got stuck on the channel you were last on when unsticking.
  - Fixed a bug where the Chat Reply keybind would not open Yapper and set the whisper at all.
  - Fixed a bug where toggling the sticky channel options did not immediately update.

-- 1.0.6
  - Fixed a bug where the color picker opacity would toggle between visible and invisible or default to 0 due to inverted alpha handling.
  - Fixed a bug where the Typing Tracker Bridge toggle would not persist its enabled state or correctly initialize on startup.
  - Added experimental support for Simply Typing - Typing Tracker.
  - Improved Typing Tracker Bridge robustness: added dynamic channel detection to ensure typing indicators accurately follow slash-command channel switches (e.g., `/p` or `/w`).
  - Added support for Shift+Click quest and specialised link insertion into the overlay editbox.
  - Resolved link duplication bug caused by overlapping hooks.
  - Relaxed link-splitting restriction in Chat.lua: long messages with links can now be split safely, but you cannot send more than two links.
  - Refined chat history uniqueness: identical messages on different channels are now preserved as separate entries.
  - Added toggleable settings for enabling/disabling bridges in Advanced view.

-- 1.0.5
  - Yapper's editbox should no longer be able to be opened while UI is hidden, and will close automatically if it is open when hiding the UI.

  - Hitting Enter to chat in the event editbox is still open after a lockdown has begun, will now save it as a draft and close with a warning, instead of allowing it to trigger a reserved action error.

-- 1.0.4
  - Added channel memory to chat history. Yapper remembers which channels you sent posts to and will target those channels when you recall them with alt+up/down.
  - Fixed a bug where system chat commands (like /reload) were not added to the chat history.
  - Tightened up the use of delineators in the posting system to make it a little easier to integrate with.

-- 1.0.3
  - Reverted bugfix from 1.0.2 that unhooked LibGopher, breaking addons like CrossRP.
  - Added new bridge module that detects if LibGopher is present, and forwards our processed messages to it for queueing.

-- 1.0.2
  - Bugfix: Due to the way we now operate, the regular patch for Gopher no longer worked. Since Yapper does
            basically everything Gopher does, functionally, we just unhook it from everything when it's present.
            This had caused issued with CrossRP before, and may cause issues with other addons that implement Gopher.
            Needless to say, UCM and EmoteSplitter will not be compatible with Yapper due to this.

-- 1.0.1
  - In-game UI to change settings. See addon compartment, minimap button (if supported) or type '/yapper' in chat.

  - New accessibility options!
    - Better text styling controls, can set font size, outline mode, and per-channel colour customization!
    - Background styling for the edit box, set to any colour combination and opacity!

  - Improved chat label behavior and sticky-channel handling, including reduced BNet handoff issues.
  - Improved message-splitting marker handling and spacing behavior. Now customisable!
  - Better undo/redo reliability and local SavedVariables migration safety.

  Known Issues:
    - Rare BNet editbox contention can still occur in some whisper transition sequences.
    - Workaround: type `/s` or `/say` (without trailing whitespace) and press Enter to recover cleanly.

-- 1.0.0
    - FULL REFACTOR
    - DOES NOT TAINT BLIZZARD'S EDITBOX!
    - Improved post splitting.
    - Allows chatter to continue during lockdowns.
    - Now creates a custom chat frame while out of chat lockdown, and uses Blizzard's otherwise.
    - Near parity with Blizzard's EditBox.
    - Much-needed cleanup.
    - API compatibility system REMOVED (pending rework)
    - Began work on customisability options like font sizes and types. (Not Yet Implemented)
    - Draft system that saves your messages as you type them, and lets you recover them
      in the event you disconnect or reload, or otherwise have your editbox closed on you.
    - Per-character persistent post history (up to 50 posts saved, use alt+up/down to navigate)
    - Saves your post as a draft if you enter an encounter while typing, allowing you to recover it
      after it's over.

-- 0.9
    - New post queue system with confirmation-based ordering for EMOTE/GUILD.
    - SAY/YELL now send in batches of 3 per Enter press (avoids WoW throttle drops).
    - TRP3 integration: RP names now work correctly with message confirmation.
    - Added Escape key to cancel in-progress posts.
    - Item links now pause batching (they require hardware events).
    - Configurable throttle settings (BATCH_SIZE, BATCH_THROTTLE, STALL_TIMEOUT).
    - Code cleanup: removed unused legacy functions.

-- 0.8.2
    - Changed versioning system.
    - Implemented visual segmentation when splitting (use of >>).
    - Fixed an issue causing whispers to be erroneously attempted split.
    - Fixed a bug causing edit box to become unresponsive after an erroneous whisper split.

-- 0.8c
    - Created an early (currently clunky) framework for adding compatibility patches,
      including API exposure so developers can add their own patches. This is currently undocumented and
      extremely limited, I do not recommend using it yourselves yet.
    - Implemented compatibility patch for Gopher. *Should* preserve Gopher's own features while using
      Yapper's own chat implementations. This should allow Yapper to be used in conjunction with addons
      using Gopher, like CrossRP.
    - Implemented a fix for Prat's sticky channels.

-- 0.8b
    * Added some cleanup functions for extra memory management.
    * Patched a memory leak. You will see memory rise during active usage, but it should peak at a reasonable level and
      go back down again on its own.

-- 0.8
    * Completely refactored the entire codebase.
    * Streamlined multiple event and hooking methods.
    * Improved chat handling.
    * Error handling is better.
    * Fixed issue causing Yapper to block macros (but /target, /petattack and other protected commands don't work in the chat window)
    * Reduced throttling to 0.5s when multiposting.
    * Multiple performance optimisations; Yapper should be even faster now and able to keep up with even the most enthusiastic typist!

-- 0.7
    * Added message throttling. If post produces more than 3 messages, require enter presses at 1s intervals (enforced) to clear queue.
      Posts 2 messages at a time until queue cleared.
    * Removed RecolourEmote() function as it didn't work anyway and TRP handles that.

-- 0.6b
    * Yapper confirmed to work in Midnight Beta.

-- 0.6
	* Minor polish and practice getting metadata. The greeting looks better, I guess?
    * Removed some unused variables, cleaned out some commented-out features.
    * Added details and usage terms to yapper.lua.
    * Updated TOC.

-- 0.5
    * Added word-wrapping in an effort to stop the add-on splitting the text in the middle of a word.

-- 0.4
    * Fixed issue causing split messages to fail to display target markers like {square} etc.
