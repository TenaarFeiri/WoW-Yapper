--[[
    WhatsNew.lua

    Contains the WHATS_NEW table with version-specific changelog entries
    displayed in the "What's New" popup when Yapper is updated.
]]

local _, YapperTable = ...

-- ---------------------------------------------------------------------------
-- What's New notes -- keyed by addon version.
-- Each entry is an array of { title, body } pairs shown in order.
-- ---------------------------------------------------------------------------
local function note(title, body)
    return { title = title, body = body }
end

local function release(...)
    return { ... }
end

YapperTable.WHATS_NEW = {
    -- New entries can use the helpers above to keep the data compact.
    ["2.4.12"] = release(
        note("Changes",
            "- TOC update."),
        note("Bug Fixes",
            "- Made handoff mode significantly more aggressive during restrictions.\n"
                .. "- Keybinds are handed back off to Blizzard when restrictions are in place, fixing responsiveness issues.\n"
                .. "- Whispering and /r should no longer break as easily after restricted content.\n"
                .. "- Secret attributes and vars should no longer cause error *messages* the way they used to, which will stop "
                .. "the spam and protect basic function. However, if you are affected by the secret cascade bug (no word on "
                .. "when it will be fixed), Yapper will look visually broken and will still require a /reload.\n"
                .. "- New cleanup routines before restrictions activate should fix issues with reading secrets inappropriately.\n"
                .. "- Zoning out of restricted content should no longer trap you in lockouts.\n"
                .. "- Fixed channel labeling drawing over typed text, and shrinking with every chat open.\n"
                .. "- Fixed channel colour settings (AGAIN) which were incorrectly applied with the global profile. "
                .. "If you were affected by this issue, you will likely either have to reset Yapper or go into settings and "
                .. "sort out colours yourself to benefit from the fix.\n"
                .. "- Fixed the minimap button visibility setting doing nothing.")
    ),
    ["2.4.10"] = release(
        note("Searchable settings",
            "The settings window now has a search box in the header. Type a word like "
                .. "\"sticky\", \"shadow\" or \"history\" and matching options from every category "
                .. "appear as live toggles you can change right there, tagged with the tab they "
                .. "belong to."),
        note("Split preview pane (storyteller)",
            "The storyteller editor now shows a read-only pane beside it with a live preview of "
                .. "how your post will split into chat-sized chunks, plus a total character count. "
                .. "It docks to whichever side has room, collapses with the « / » button in the "
                .. "label row, and can be disabled below or in General settings."),
        note("Bug fixes",
            "- Reverted to a stable build and re-implemented the fix for raid secret-value errors "
                .. "and watchdog recursions.\n\n"
                .. "- Toast cards (autocorrect undo, learned words) no longer overlap the new "
                .. "split preview pane.\n\n"
                .. "- \"Recover text after ESC\" and \"Remember whisper targets\" are now on by "
                .. "default for new installations.")
    ),
    ["2.4.7"] = release(
        note("Bug fixes",
            "- Fixed invisible typed text under \"IM Style\" chat: Blizzard's window bookkeeping could hide "
                .. "Yapper's input widget -- the box looked blank but still typed and sent.\n\n"
                .. "- Fixed a misdirected send when a message was started during combat but sent after combat ended -- "
                .. "a reply composed mid-fight could go out to /say or to the previous whisper partner.\n\n"
                .. "- Hardened editbox attribute reads against a fully-secret native editbox, "
                .. "which can occur when whispers are sent under addon restrictions (M+, delves).")
    ),
    ["2.4.6"] = release(
        note("Dictionaries control their own language",
            "Spellchecking logic is no longer hardcoded for English. Each dictionary addon now supplies its own "
                .. "language engine -- tokenisation, phonetics, affixes, casing rules, keyboard layouts, and "
                .. "blocked-word lists -- through a validated contract, so anyone can build a dictionary that "
                .. "teaches Yapper a new language. Faulting engines are safely purged rather than breaking "
                .. "your spellcheck."),
        note("YAS is actually adaptive now",
            "Adaptive Learning now notices the difference between a slip and a choice -- words you knowingly "
                .. "send unchanged (like an RP name) stop being flagged, while your habitual slip patterns and "
                .. "the words you tend to pair together shape future suggestions. Suggestion scoring also "
                .. "learns from your picks instead of using fixed weights, and dials itself back if its "
                .. "promotions keep getting re-corrected."),
        note("Autocorrect (opt-in)",
            "Yapper can now fix typos the moment you finish a word -- but only corrections Adaptive Learning "
                .. "is highly confident about, and only if you turn it on in Settings. Changed your mind? "
                .. "Tap Backspace right after a correction, hit Ctrl+Z, click Undo on the toast card, or pick "
                .. "\"Restore\" from the suggestion popup -- a correction you revert is never re-applied that session."),
        note("Toast notifications",
            "A small card now tells you when Yapper learns a word into your dictionary, with Keep / Unlearn / "
                .. "Ignore choices, and offers Undo after every autocorrection. It positions itself out of the "
                .. "way of your chat, the edit box, and the storyteller editor, and waits while you hover it."),
        note("Smarter autocomplete spacing",
            "Accepting a suggestion only adds a space when one belongs, and if you immediately type "
                .. "punctuation the space hops after it -- like a phone keyboard. Ghost text also no longer "
                .. "appears while you're editing mid-word."),
        note("YAS opt-out now actually opts out",
            "Disabling Adaptive Learning previously still scanned your outgoing chat, recorded misspellings, "
                .. "and could silently add words to your personal dictionary. The toggle now stops all "
                .. "observation and learning completely."),
        note("Localisable UI",
            "Yapper's interface text can now be translated. English ships built in; dictionary addons can "
                .. "provide translations for their language, which update the interface when they load."),
        note("Lost learned data recovered",
            "Older learned vocabulary and personal dictionary entries were being migrated into a storage "
                .. "partition nothing could read. That data is now recovered and merged into the correct "
                .. "language automatically."),
        note("More than two links per post",
            "A link now only spends its displayed name against the message limit, so several can share "
                .. "one post."),
        note("No more duplicate posts",
            "A late server echo -- a framerate hitch, a slow Discord-guild backend -- could make Yapper "
                .. "repost a chunk that had delivered. Late echoes are now recognised and stale resends "
                .. "dropped."),
        note("Map pin sharing",
            "Shift-clicking a map pin still drops the waypoint link into chat like always. Blizzard also "
                .. "tries to copy the /way command to your clipboard now, which never works when a chat "
                .. "addon is involved, so Yapper just shows a small card with the command preselected. "
                .. "Ctrl+C to copy it, Esc to dismiss."),
        note("Bug fixes",
            "- BNet whispers should now work correctly in tabs.\n\n",
            "- Autocorrect and toast toggles moved to the General tab.\n\n"
                .. "- Suggestion cache now refreshes when YAS learns, so rejected corrections stop immediately reappearing.\n\n"
                .. "- Learned-word sanity checks now respect the configured n-gram size instead of silently disabling themselves.\n\n"
                .. "- YAS phonetic learning and phonetic autocomplete now work -- the function they called never existed.\n\n"
                .. "- Phonetic suggestions in the regional English dictionaries (US/GB/AU) were dead -- their "
                .. "indices pointed past their own word lists. All three were regenerated and verified.\n\n"
                .. "- Blocked-word filtering now catches apostrophe, digit, and leetspeak variants "
                .. "that used to slip through.\n\n"
                .. "- Pressing Up to recall sent messages no longer loses text you had already typed. "
                .. "It comes back when you navigate past the newest entry.\n\n"
                .. "- Fixed 'secret value' chat errors in delves: /join and /channel now go through "
                .. "the client directly instead of Blizzard's slash handler.\n\n"
                .. "- Links from bags, TRP3, map pins and other addons insert into Yapper the same way "
                .. "they would into the default chat box.\n\n"
                .. "- Punctuating right after inserting an icon from the gallery snaps the space over "
                .. "correctly now, same as autocomplete.")
    ),
    ["2.4.5"] = release(
        note("World of Warcraft: Forever support",
            "Yapper now supports WoW: Forever (still in beta), including Firstname and Lastname whispers."),
        note("Drop shadow follows channel colour",
            "The drop shadow can now follow your selected channel's colour — respecting per-channel overrides — "
                .. "for both the overlay and the storyteller/multiline editor. On by default, with separate "
                .. "toggles under Appearance settings."),
        note("Bug fixes",
            "- Corrected text alignment on the Help page.\n\n"
                .. "- Fixed forwarded slash commands (like `/invite` with no name) erroring with \"secret string value\" while addon restrictions are active.\n\n"
                .. "- Unit-popup Whisper routing now stays untouched while addon restrictions are enforced.\n\n"
                .. "- Fixed lockdown flags occasionally sticking across teleports and loading screens.\n\n"
                .. "- Hardened editbox attribute reads so secret whisper/channel targets degrade gracefully during restrictions.")
    ),
    ["2.4.4"] = release(
        note("Bug fixes",
            "- Yapper no longer overrides keybindings in the housing editor, which could block input.\n\n"
                .. "- You can now initiate Battle.net whispers with the Send Message button in your Contacts list.")
    ),
    ["2.4.3"] = release(
        note("Settings window scales with font size",
            "The settings window now grows proportionally with the configured UI font size, up to 150% of the default dimensions, so everything stays readable at larger fonts."),
        note("Tooltips complete truncated labels",
            "When a settings label is truncated to fit its bounds, hovering it now shows the full text as a tooltip."),
        note("Settings buttons scale with font size",
            "Action buttons in the settings window now grow to the right (up to 35% wider) as the UI font size increases, so their text never overflows."),
        note(
            "Bug Fixes",
            "- Speculative fix for issue where sometimes the editbox values can be secret.\n\n"
                .. "- Resolved potential n-gram collisions in dictionaries.\n\n"
                .. "- Fixed a whole lot more secret problems propagating downstream from whispering while in challenge mode (M+).\n\n"
                .. "- Fixed many legal chat commands failing to work after the above changes.\n\n"
                .. "- Fixed issue where right-clicking a target while in an instance would produce a secret error.\n\n"
                .. "- Fixed regression in beta version where emotes didn't fire correctly and necessary compatibility shims were removed.\n\n"
                .. "- Patched a hole with language selection that would absolutely have caused a downstream bug.\n\n"
                .. "- Slash commands that trigger protected actions (like `/m` opening the macro window) now print an explanation during combat lockdown instead of \"Interface action blocked\".\n\n"
                .. "- Fixed issue where resizing font text in Settings caused text overlap."
        )
    ),
    ["2.4.2"] = release(
        note("Discord Integration", "Yapper now tentatively supports the new Discord integration."),
        note(
            "A clearer Help page",
            "The built-in Help page is now a user-focused quick reference for chat controls, channels, spellcheck, autocomplete, multiline editing, history, pickers, and Yapper commands."
        ),
        note(
            "ChatEditBoxExtender compatibility",
            "Improved some compatibility for ChatEditBoxExtender as recent changes interfered with their compatibility layer for Yapper."
        ),
        note(
            "Bug Fixes",
            "- Fixed lockdown issue when using multiline where non-lockdown combat could trick the system into thinking we are, indeed, locked down."
        )
    ),
    ["2.4.1"] = release(
        note(
            "Bug Fixes",
            "- Fixed issue where the new colour sanitiser was too aggressive and broke item links.\n\n"
                .. "- Fixed issue where links were unable to be added to the multiline editor."
        )
    ),
    ["2.4.0"] = {
        {
            title = "Spellcheck now colours misspelled words",
            body  = "Misspelled words are now coloured directly instead of being underlined or highlighted. "
                .. "The marking stays with the text when you scroll, resize the window, or wrap lines in multiline mode.",
        },
        {
            title = "Simpler spellcheck settings",
            body  = "The old underline-style setting and its two colour pickers have been replaced by one Misspelling Colour option. "
                .. "Your previous underline colour is migrated automatically.",
        },
        {
            title = "Multiline mode is easier to discover",
            body  = "A first-use hint now reminds you to press Shift-Enter to enter multiline mode. "
                .. "It appears once per session and does not interrupt future opens.",
        },
        {
            title = "Multiline and spellcheck fixes",
            body  = "The spellcheck suggestion list and hint now appear at the caret, even on wrapped lines. "
                .. "Multiline background colour changes also apply immediately while proxy mode is enabled.",
        },
        {
            title = "Colour codes are removed before sending",
            body  = "Colour codes pasted into chat, including spellcheck markings, are removed before sending. "
                .. "They can no longer leak into chat, history, or Blizzard's editbox during combat handoff.",
        },
        {
            title = "Bug fixes",
            body = "- Fixed issue where post duplication occurred when interrupting Yapper's sending state. "
                .. "This could most often be triggered by opening Yapper while emotes are in transit. "
                .. "You should no longer be able to open Yapper while it's multiposting.\n\n"
                .. "- Fixed multiline mode not updating its background colour immediately when proxy mode was enabled. Changes now apply without requiring a reload.",
        },
    },
    ["2.3.0"] = {
        {
            title = "Languages integration overhauled",
            body  = "Yapper now uses the Languages addon's public API for dialects and language tags. "
                .. "Multiline posts, combat/faction/TRP3 rules, and per-paragraph handling now match Languages' own behaviour. "
                .. "Recalling and re-sending a message no longer stacks a second [Language] tag.",
        },
        {
            title = "Multiline and history fixes",
            body  = "Multiline and single-line editors now share one send pipeline, so filters, stall recovery, "
                .. "split-post errors, and cancelled-send handling work the same in both. History now records what you typed, "
                .. "not the rewritten message, and multi-paragraph pastes create separate recallable entries.",
        },
    },
    ["2.2.6"] = {
        {
            title = "Combat lockdown channel fix",
            body  = "Entering combat lockdown no longer reverts your chat channel to Say, "
                .. "fixing channel desync in dungeons and other instanced content.",
        },
    },
    ["2.2.5"] = {
        {
            title = "Slash-open double input fixed",
            body  = "Pressing a slash key to open chat no longer produces duplicated input.",
        },
        {
            title = "WhisperMessenger support",
            body  = "Added compatibility for WhisperMessenger. "
                .. "Note: some reply keybinds may still briefly activate WM's window.",
        },
    },
    ["2.2.4"] = {
        {
            title = "Addon-driven editbox and sticky fixes",
            body  = "Addons that call ActivateChat to SetText, SendText, or Deactivate are now less likely to have "
                .. "their messages or commands silently dropped. Sticky whisper and label resizing are also more consistent.",
        },
        {
            title = "New sticky-whisper setting",
            body  = "You can now enable sticky whisper in non-whisper tabs via the settings.",
        },
    },
    ["2.2.3"] = {
        {
            title = "German dictionary and lockdown fixes",
            body  = "Fixed a German dictionary syntax error that could block loading, "
                .. "and reduced lag when opening the editbox after combat or zoning.",
        },
        {
            title = "Faster editbox open",
            body  = "Keybind handling and label rendering are now cached, so the chat window opens more quickly.",
        },
    },
    ["2.2.2"] = {
        {
            title = "Taint and whisper fixes",
            body  = "Right-click menu options like 'Copy Character Name' and 'Set Focus' no longer get blocked by Yapper. "
                .. "Battle.Net and normal whisper /r behaviour should be more consistent.",
        },
    },
    ["2.2.1"] = {
        {
            title = "Channel switching and whisper reliability",
            body  = "Clicking channel links now opens Yapper on the right channel. Slash channels like /1, /g, and /p "
                .. "switch cleanly without showing raw text. Whisper opens share a common retarget path, "
                .. "and chat falling back to Blizzard's native editbox is recorded in Yapper history.",
        },
        {
            title = "Proxy mode and live channel sync",
            body  = "Proxy-mode stability is improved, and changing channel via slash commands while Yapper is open "
                .. "now syncs to Blizzard's editbox in most cases. Yapper no longer delegates posting through LibGopher "
                .. "and warns when it is present.",
        },
    },
    ["2.2.0"] = {
        {
            title = "IM mode overhaul",
            body  = "Yapper now anchors to whichever docked or floating chat window you click, follows focus when "
                .. "switching tabs, minimizing, or closing, and restores the channel per window. "
                .. "ChatFrame1 is the final fallback when nothing else is open.",
        },
        {
            title = "Multiline and click-to-chat fixes",
            body  = "The expanded multiline editor anchors to the window you opened it from and avoids clipping off-screen. "
                .. "Clicking the chat message area in IM mode now opens Yapper instead of Blizzard's editbox.",
        },
    },
    ["2.1.29"] = {
        {
            title = "Whisper Integration Fix",
            body = "Fixed a bug where right-clicking a player's frame to whisper would open Blizzard's default editbox and ignore the first message sent."
        },
    },
    ["2.1.28"] = {
        {
            title = "IM Style compatibility",
            body = "Yapper now supports the IM Style setting for your chat boxes.",
        },
        {
            title = "New configuration option: Hide Blizzard editbox",
            body = "Added a new toggleable option to hide the default Blizzard editbox when using Yapper's appearance."
        },
        {
            title = "Bugfixes",
            body = "Fixed issue where Prat's frame sometimes didn't appear when in proxy mode.\n"
                .. "Fixed issue where cycling tabs in IM Style would automatically open and focus Yapper."
        },
    },
    ["2.1.17"] = {
        {
            title = "API Changes",
            body = [[- New API has been added to better support external plugins.
- With these changes, addons like CEBE can better support Yapper! :)
            ]],
        },
        {
            title = "Bugfixes",
            body = [[- Registered Yapper to Blizzard's system by recording ACTIVE_CHAT_EDIT_BOX. (as of 2.1.15)
- Due to this change, several issues bubbled up which resulted in Yapper becoming unresponsive under certain conditions. This is now fixed.
- Linking from other addons, like TRP3, should now work correctly.
            ]]
        }
    },
    ["2.1.12"] = {
        {
            title = "Emote Picker added!",
            body = "Added a new Emote Picker which can be opened by typing \"/\" "
                .. "in the chat overlay and hitting TAB! If you continue to type afterwards, "
                .. "it will narrow down the list of available emotes! "
                .. "You can also navigate the list using the UP and DOWN arrow keys, your scroll wheel "
                .. "or the scroll bar, and select your emote using ENTER or by clicking on it with your mouse. "
                .. "A new setting has been added to Yapper where you can optionally automatically "
                .. "send your emote when you select it. The default is to not immediately send the emote.",
        },
        {
            title = "Re-Whisper Added",
            body = "Yapper can now use your re-whisper keybind.",
        },
        {
            title = "Bad word filtering added",
            body = "Yapper will no longer suggest, or learn bad words and slurs. "
                .. "These are managed by the dictionaries, and you can add your own "
                .. "blocked words in the Advanced settings."
        },
        {
            title = "New Typing Tracker API",
            body = "Yapper now supports the new Typing Tracker API."
        }
    },
    ["2.1.10"] = {
        {
            title = "Adaptive Learning (YAS) Opt-Out",
            body  = "You can now suspend YAS's data collection and suggestion biasing "
                .. "while keeping the core spellchecker active. Toggle this in the "
                .. "Adaptive Learning settings or the initial setup popup.",
        },
        {
            title = "Factory Reset (Clean Slate)",
            body  = "Added a |cFFFF0000Factory Reset|r button in Advanced settings to wipe "
                .. "all data, history, and settings for a truly fresh start.",
        },
        {
            title = "Scrollable Changelog",
            body  = "This window is now scrollable! You can review the history of all "
                .. "major Yapper updates directly from this popup.",
        },
        {
            title = "Stability Fixes",
            body  = "Fixed a rare bug where closing the chat window too quickly could "
                .. "lose a message mid-send, and smoother transitions between chat modes.",
        },
    },
    ["2.1.0"] = {
        {
            title = "Global Settings Profiles",
            body  = "You can now sync your settings across all characters! Enable "
                .. "|cFF33FF99Use Global Profile|r in General settings to save your "
                .. "preferences and appearance to the account-wide |cFF33FF99YapperDB|r.",
        },
        {
            title = "Memory Optimizations",
            body  = "Dictionaries are now separate Load-on-Demand addons. This "
                .. "significantly reduces memory usage for players who only use "
                .. "one language or prefer to disable spellchecking entirely.",
        },
        {
            title = "Focus Stability",
            body  = "Completely refactored the editbox focus engine to resolve "
                .. "recursive crashes during chat transitions. Typing and "
                .. "switching channels is now more robust than ever.",
        },
    },
    ["2.0.3"] = {
        {
            title = "Spellchecking",
            body  = "Yapper now has a built-in spellchecker with per-locale dictionaries, "
                .. "underline styles, and adaptive learning (YAS) that picks up your "
                .. "vocabulary over time.",
        },
        {
            title = "Autocomplete / Ghost Text",
            body  = "As you type, a muted ghost-text prediction appears based on your "
                .. "personal vocabulary and the spellcheck dictionary. Press Tab to accept. "
                .. "Requires spellcheck to be enabled.",
        },
        {
            title = "Public API",
            body  = "Third-party addons can now register filters and callbacks through "
                .. "|cFF33FF99YapperAPI|r. Filters can modify or cancel messages before they "
                .. "are sent; callbacks fire after the fact.",
        },
        {
            title = "WIM Bridge",
            body  = "WoW Instant Messenger compatibility is now handled by a dedicated "
                .. "bridge module. If WIM is not installed the bridge is a no-op.",
        },
    },
}
