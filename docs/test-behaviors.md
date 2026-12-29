# What the tests hold

This is the list the app's tests are written from. Each line is a behavior a user could notice breaking. When a behavior changes, change its line and the test that names it; when a bug is fixed, add its line under Regressions first.

A behavior is held in the cheapest place that can see it break:

| tier   | where                                     | what it can see                                                            | cost per claim            |
| ------ | ----------------------------------------- | -------------------------------------------------------------------------- | ------------------------- |
| tables | package tests, and the small table suites | pure decisions: gestures, joins, codecs, names                             | under 1 ms                |
| store  | `Desk` and `Bench` in `MiniWhisperTests`  | what the app does to the world, with every edge of it faked                | 1 to 50 ms                |
| window | `WindowTests`, driven by `SceneWindow`    | the real views: what they say, where keys and focus go, how they lay out   | 0.1 to 1 s                |
| real   | `RealWindowUITests`                       | what only macOS can show: the menu bar, the pointer, the clipboard, pixels | 5 to 17 s, and the screen |

## Dictating (`DictationTests`, `CleanupTests`)

- A hold records, transcribes, and pastes, joined to the text around the insertion point.
- A dictation lands where it was started, wherever the user went; dictations to one pane land in order, and another pane does not wait.
- A double tap latches one continuous recording, cued once; a lone tap vanishes without a word.
- Escape keeps the words in History and delivers nothing. Over a recording with nothing in it, Escape is quiet.
- Return submits the dictation at its target and is untouched anywhere else.
- Silence says so. A recording too short says nothing.
- A failed transcription keeps its audio; a failed delivery keeps its words. The cue for an engine failure plays once.
- A new press replaces a dictation with no words yet, and leaves alone one still being archived.
- The cleaned text is what lands, and History keeps both. A cleanup that fails, or cannot run, delivers the words as heard.
- While the endpoint thinks, a tap pastes as heard once, a hold detaches and records the next, Return submits, and Escape at the target cancels.
- Paste Last prefers this session's words, then History's newest, and waits out a dictation.

## The microphone (`RecordingTests`)

- A stop hands over the recording even if no sound ever arrived; a cancel throws it away.
- A stop or a cancel that arrives while the microphone opens is honored when it does, and a cancel wins.
- A second press keeps a capture still opening, and records afresh after one already stopping.
- A refused microphone is remembered as refused. A capture that is over cannot touch the one that is live.

## Launching and models (`LaunchTests`, `ModelsTests`)

- A finished user's launch listens at once. A first launch waits for consent before it downloads.
- A lost listener is a failure the repair fixes; one macOS merely paused is not.
- A missing model is installed in place, once. An interrupted download resumes only if it was consented to.
- A narrow Models pane lists, under each model, the profiles that run on it.
- Deleting a model unloads its engine first, asks only if the active profile needs it, and is refused while an engine loads it.
- A download that outlives its profile never speaks for the new one.
- Failures are listed worst first, and progress is not a failure.
- A key is proven before it is stored, then shown only by its prefix.

## Keeping (`ArchiveTests`, `HistoryTests`, `DictionaryTests`)

- A kept dictation and its audio survive on disk; what retention no longer keeps goes at the next maintenance, which waits for a dictation in flight.
- Search matches the text shown. A copy takes the row shown, or its transcript while ⌥ is held.
- A re-run is a dictation without the delivery, and keeps the original.
- Keeping longer applies at once; keeping less asks first.
- The dictionary tidies, never duplicates, and corrects in place. The sheet saves nothing blank.
- A metrics line leaks neither an app's role names nor a custom host.

## Choosing (`SettingsTests`, `ProfilesTests`, `OnboardingTests`)

- One cursor walks every row and its controls, shared by the keyboard and the pointer.
- A missing microphone stays chosen and takes over again when it returns.
- The login toggle shows what macOS says, not what was asked.
- A profile's Save writes only what the endpoint has answered for. A refusal is one sentence under the field it blames.
- A retired model is kept in Custom or replaced in place, and either way the rest of the setup stays.
- Setup asks for the first thing missing, and any page can be revisited without claiming it is done.
- The try-it page is practised with the shortcut itself; its keycap only shows what the shortcut is doing.
- Keys can be left for later, but nothing can be tried without them.

## Windows (`WindowTests`)

- Every page and pane says exactly what it holds: each named element, its label, value, and whether it is enabled.
- Tab, Return, Escape, arrows, and h j k l do what each surface says they do, and nothing else.
- Focus goes where the next key is needed, and comes back after a trip through the sidebar or the rail.

## The real desktop (`RealWindowUITests`)

- The menu bar opens, Quick Add hovers to its edges, submits, and forgets what was abandoned.
- The dictionary's sheet puts the keyboard in the right field as ⌘1 and ⌘2 change the entry's kind.
- Settings opened from the menu bar take the keyboard from whichever app had it.
- History's tips each teach once; a held ⌥, a click, and the context menu reach the real clipboard.
- The focus ring is painted where focus is and nowhere else.

## Regressions

Each of these was a real bug.

| bug                                                                     | held by                                                         |
| ----------------------------------------------------------------------- | --------------------------------------------------------------- |
| The first rows of History and the Dictionary were squashed on insertion | `first rows keep their height`, both panes                      |
| Escape went unhandled on the storage popover, and beeped                | `the storage popover sets both limits, and Escape dismisses it` |
| “h” type-selected History in the sidebar                                | `grammar keys never reach the sidebar's type-select`            |
| The keycap and Skip wore a focus ring they did not have                 | `testOnboardingPaintsFocusOnlyWhereItIs`                        |
| The microphone's Grant button vanished after leaving the page           | `leaving and returning keeps the Grant button`                  |
| A parked pointer took the cursor from the keyboard                      | `a parked pointer cannot take the cursor from the keyboard`     |
| Rows behind a sheet answered the pointer                                | `rows behind the edit sheet ignore the pointer`                 |
| The try-it editor missed focus when the model finished behind it        | `try it takes focus when the model finishes behind it`          |
| The cursor came back off-screen after a trip to the sidebar             | `the cursor stays in view on a long walk and after the sidebar` |
| A file that could not be read was written over                          | one test each for settings, History, and the dictionary         |
| A capture that was over changed the one that was live                   | `a second press while stopping records afresh`                  |
