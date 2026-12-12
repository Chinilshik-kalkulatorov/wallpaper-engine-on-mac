# DriftglassApp: notes of 1.1.1 (2026-12-09)

The window's part of "Increment 13 contract: 1.1.1, the Steam row keeps itself" (rules 3 and 4):
`--steam-row-reset`, the panel and its restart, the two settings of `steamrow-settings.json`, the
keeper's service in «Настройки → Общее», at the start and in «Удалить…». The README section "1.1.1"
says what exists. Coded against LibraryKit's working tree of 2026-12-09 (`SteamRowSettings`,
`SteamRowService.Report`, `SteamContentLog`, `SteamRowWindowOpener.resetArgument`,
`SteamRowCommand.isInstalledHelper`). WallpaperAgent is not touched.

## Where this differs from the contract, or reads it

1. **Status bar and «Настройки» keep the 1.0.0 restart.** Only the panel's restart shows the steps,
   reads the result back with `status`, and offers «Закрыть Steam» after 60 s (and «Отмена»). The
   «Перезапустить Steam» of the status bar and of «Настройки» still ends after 60 s with «Steam не
   закрылся…, запись не тронута» and runs `patch` only (its self-test step and tests are unchanged).
2. **The result is read back before Steam starts again**: `patch`, then `status`, then Steam. A
   status that disagrees (not installed or not patched) is the panel's error; Steam is started all
   the same, as in 1.0.0.
3. **«already» from `patch`** (the keeper patched within 2 s after the client ended) counts as done
   and the result says «служба успела раньше окна».
4. **The busy check counts every application**, also Wallpaper Engine (431960) itself: a restart of
   Steam would end its «App Running» (and close the window through the launcher). A content log
   that cannot be read also makes the panel ask, with the reason.
5. **A process started only for the panel** ends when the panel closes, or 4 s after a restart that
   went well (`AppModel.rowPanelLinger`), so that the result can be read; after a failed one it stays
   until «Закрыть». His «ЗАПУСТИТЬ» (the reopen event) or a `--show` hand-off while it runs turns it
   into the application as usual (window, wallpapers, Steam look), and the panel moves onto the window
   as a sheet.
6. **Sheet or panel**: a sheet when the main window is visible and not miniaturized, the
   application is not hidden and no other sheet is attached to the window; otherwise a panel of its
   own (titled, closable, normal level, the application activated). The close button is «Не сейчас» /
   «Закрыть»; while the restart runs it does nothing.
7. **«Отмена»** is offered only with «Закрыть Steam», when the client has outlasted the 60 s wait.
   It stops the offer and watches the client once more as long (60 s): a client that ends then gets
   the patch and Steam started again; one that outlasts that too ends the flow with nothing touched
   and a result that says Steam was asked to quit and did not, and that he starts Steam himself if
   it closes later.
8. **The service is managed only by the installed bundle**: `main.swift` makes `ProcessSteamRowService`
   only when the helper is `/Applications/<name>.app/Contents/Helpers/driftglass-steamrow`
   (`SteamRowCommand.isInstalledHelper`), the support folder is the real one and the Steam root is
   the real one. Everywhere else the switch only writes the file and says so, and «Общее» says that
   the service is managed by the installed application.
9. **At the start** the window runs `service install --json` (quietly) after its first look at the
   Steam folders, when the setting is on and that look found the row installed; otherwise it asks
   `status` for «Общее». `install` of a running service answers «already». A failure is said.
10. **«Возвращать кнопку…»**: the file first, then `install` (on) or `remove` (off); «Отмена» of
    «Настройки» puts both settings back, and with them the service.
11. **«Удалить…»**: `service remove` is the first step after the refusals that leave everything in
    place (a folder or bundle that is not ours, Steam running with our launch entry). A service that
    cannot be removed stops the removal before the agent's job. The sheet's first line says so. The
    keeper's files (`steamrow.log` and `.1`, `steamrow-launchd.log`, `steamrow-settings.json`,
    `steamrow-watch.lock`) are the application's, not foreign entries.
12. **«Закрыть Steam»**: `NSRunningApplication.terminate` of every running `com.valvesoftware.steam`
    instance, on his click only; it says when no instance was found or none accepted.
13. **«Когда Steam убирает кнопку «ЗАПУСТИТЬ»»** is written without a colon, as the contract writes
    it (the other pop-ups of «Настройки» end in a colon).
14. **A quit during a restart is held once** (`QuitAnswer.afterSteamRestart`, any restart: panel,
    status bar, «Настройки»). The window is hidden at once; the process stays for the restart and its
    panel (then a panel of its own) and ends when the restart has finished, or when the panel closes.
    A second request goes through and leaves Steam closed; the reopen event withdraws the held quit.
15. **A `--steam-row-reset` that finds the panel open** is logged in launch.log: a question is
    brought forward; a finished panel is replaced by a new question; during a restart it is not
    needed.

## Older steps and tests changed by this stage

- `RoundTwoTests.aControlExistsOnlyWhenTheAgentListsItsCapability`: «Общее» has the section
  `steamRow` after `steam` (one id added to the expected list).
- `UninstallGuardTests.theApplicationsOwnPathsAreAllDirectlyInsideItsFolder`: the locks include
  `steamrow-watch.lock`; four category checks of the keeper's files added.
- No older self-test step was changed; the whole self-test gains the 22 steps of `oneOneOneFlows`
  (19, then 3 for the review; `DRIFTGLASS_SELFTEST_ONLY=v111` shows 27: those 22, its own first line
  and the run's four end checks). The review changed one expectation of a 1.1.1 step: the result
  reads «(изменение 40000002)».

## Review of 1.1.1, fixed

- High: «Отмена» or the panel's close button during «Steam закрывается…» came after `steam://exit`
  and left Steam closed and not started again, with a result that said Steam had not quit. Now
  points 6 and 7. Tests: `RowResetReviewTests.cancelAndTheCloseButtonDoNothingBeforeTheOffer…`,
  `cancelAfterTheOfferWatchesOn…`, `theCancelledTextSays…`; self-test steps of the review.
- High: Steam's «ЗАКРЫТЬ» of Wallpaper Engine (caused by `steam://exit`, sent through the launcher as
  `--quit-window`) ended the window during the restart. Now point 14. Tests:
  `aQuitDuringTheStatusBarRestartIsHeld…`, `aQuitDuringThePanelsRestartWaitsForThePanel`,
  `aReopenWithdrawsTheHeldQuit`; a self-test step through `AppDelegate.mayEndNow`.
- Medium: the panel as a sheet queued unseen behind «Настройки» or a question. Now point 6
  (`RowResetPresenter.place(…, otherSheet:)`, `wanted` reads `attachedSheet`); a self-test step checks
  the placement. Not seen on the screen (sheets are never shown in tests).
- Low: later events swallowed by an open panel: point 15; test `aLaterResetReplacesAFinishedPanel…`.
- Low: wording: the unloaded service is no longer said to be «остановлена»; the result says
  «(изменение N)», not «(запись Steam N)». Test `theReviewedWordsOfTheResultAndTheUninstallSheet`.
- LibraryKit's review: `SteamContentLog.appsRunningOrUpdating(steamRoot:)` now reads the whole log up
  to 16 MiB; the call is unchanged, the README says so.

## What is proven, and how

- `tools/swift-test.sh Packages/DriftglassApp`: 598 tests (18 new in `OneOneOneTests.swift`, then 8
  more in `RowResetReviewTests` for the review).
- `DRIFTGLASS_SELFTEST_ONLY=v111|v110|round-1|round-2|uninstall` with the debug build: 27, 54, 56,
  58, 40 steps, all passing (after the review); pictures of the panel (question, result, busy, «Закрыть Steam») and of
  «Общее».

## Not run here

- The whole self-test (`tools/build-app.sh --selftest`, the 649 steps of 1.1.0 plus these 22, so 671
  expected): it loads a test agent job; not run by this stage nor by its review fix.
- The quit held during a restart on the real screen (the window hidden by `orderOut`, the panel
  moving from sheet to a panel of its own) and the panel beside a real «Настройки» sheet.
- The real hand-off: `open -n -a <bundle> --args --steam-row-reset` from the keeper, the panel on the
  screen (sheet and standalone), the real `steam://exit`, `NSRunningApplication.terminate` of the
  real client, and the real `service install|remove|status` from `/Applications`.

# DriftglassApp: notes of 1.1.0 (2026-12-09)

The window as Wallpaper Engine on Windows, one-click subscriptions, the fast Workshop. The README
section "1.1.0" says what exists; this says where it reads the contract and what is proven. Coded
against LibraryKit's working tree of 2026-12-09 (`SteamUGCClient`, `WorkshopDiskCache`, the catalogue's
policies and priorities) and the agent's capability `pause-picture` (its NOTES, "1.1.0").

## Where this differs from the contract or the research, or reads it

1. **A one-click subscription stays `pending-subscribe` in the library** until the client lists the
   id (LibraryKit's sync confirms it). Marking it `subscribed` at once would let a look at a client
   whose manifest does not list it yet take it for «отписано в Steam». The window remembers such ids
   (`window-state.json` → `workshop.oneclick.subscribed`, each id until the library stops waiting for
   it) and tells their jobs as made subscriptions (`AppModel.presentedJobs`: `waiting`, «ждёт
   Steam»): they are not in «Ждут подписки в Steam», the Steam bar does not count them, the tile reads
   the helper's words (`workshopProgress`) or «Подписка оформлена: Steam скачивает». Their
   «Отменить загрузку» ends the subscription in Steam through the helper, then the library stops
   waiting (review of 1.1.0).
2. **One follow at a time**: only the first file of a click is followed with `--follow` (each helper
   run shows Wallpaper Engine as running in Steam); the others are followed by the regular look at the
   client. The follow ends when the window closes.
3. **«Подписаться на оба?»** is asked only with the helper (Steam's page asks itself), when the
   library has neither the base's files nor a subscription; «Отмена» subscribes nothing (the preset
   alone would not show). The research's reading that SubscribeItem does not subscribe required
   items is not tested against Steam.
4. **The tab bar** keeps `tabs` (the segmented control) and `installedMenuButton` as objects in no
   view: many older self-test steps set `tabs.selectedSegment`. The research allowed it.
5. **The panel frame** is an overlay view of `ThinScrollView` (`PanelFrameView`), not a view behind
   it; the winter fill is the scroll view's background. Same look, fewer views.
6. **Frost masks are 8-bit** (gray coverage, the frost colour filled through them): the research's
   3.5 MB would not hold a 2940×280 RGBA band plus two corners; as masks they are about 1.2 MB at 2x.
7. **Symbols for titles no table names** come from words of the title and, last, `circle.dashed`,
   so that every button carries one; 79 names of the research plus a few for dialogs it did not list.
8. **The self-test starts in the plain skin** (its run folder is fresh and December would make it
   winter): the pictures and colour checks of the older steps were made with it. The 1.1.0 steps
   switch the skins themselves.
9. **Placeholders** show only when nothing of the asked page is held and the shown result is another
   query; a re-check of a held page shows no spinner.
10. **Prefetch** starts when the window's picture store has no thumbnail on its way after a new page
   (`WorkshopPictureStore.onPageLoaded`), and the tab is seen (the self-test's window counts as seen).
11. The app icon from Wallpaper Engine's `launcher.exe` (research section 7) is a build step of
   `tools/build-app.sh` / `tools/app-artwork.swift`, not of this package: not done here.
12. **«Отписаться…» is blue too** (the contract: «Подписаться» / «Отписаться» in the accent): the
   Workshop details' step button is the accent for «Подписаться» and «Отписаться…», plain only for
   «Отменить загрузку»; the installed details' «Отписаться…» gets the accent as its bezel colour while
   the one-click way is offered (an `NSButton` bezel, so its blue shows only in a key window).

## The review of 1.1.0 (fixed 2026-12-09)

Report: `content/reports/v110-review-DriftglassApp`. Tests: `OneClickReviewTests` in
`OneOneZeroTests.swift`; self-test steps added to `SelfTestOneOneZero.swift`.

1. **High: «Подписаться» after a one-click «Отписаться» was taken for «still subscribed».** The
   library's change of mind (`pending-unsubscribe` → `subscribed`) is still made, but with the helper
   every such id is now asked of Steam as well (also when the files are here): after a one-click
   «Отписаться» Steam no longer holds it, after one on Steam's page nobody knows whether he clicked
   there, and subscribing what is subscribed is harmless. A refusal puts it back to
   `pending-unsubscribe` (as before the click). When the helper cannot be used, an id unsubscribed in
   one click in this run of the window (`AppModel.oneClickUnsubscribed`, memory only) is not «kept»:
   its Steam page opens and the message says why. After a restart of the window that memory is gone
   and the 1.0.0 rule («Подписка остаётся») applies to such an id if Steam cannot be reached.
2. **High: a one-click subscription was still «Ждут подписки в Steam», and «Отменить загрузку» left
   the Steam subscription.** See reading 1 above. Without the helper (Steam not running) «Отменить
   загрузку» stops the wait, opens the page and says that the subscription in Steam stayed; a refusal
   changes nothing.
3. **Medium: two selected files whose one click fell back were taken for a preset pair.** The pair is
   now its own action, `.workshopSubscribePreset(preset:base:)`, sent only by «Подписаться на оба»;
   `.workshopSubscribe` of two ids that fall back lists both under «Ждут подписки в Steam» as 1.0.0 did.
4. **Medium: the share froze when the follow ended unsettled.** At the end of a follow that is not
   `ok` and settled (its 30 minutes, the runner's kill, the helper failing, Steam quitting) the tile
   keeps only the state the client last named, without numbers («Steam скачивает», «в очереди»). A
   follow ended from here (window closed, «Отписаться», «Отменить загрузку») leaves the tile to whoever
   ended it. No new follow is started by a later look at the client: the regular look imports the file.
5. **Low: the header was not compact at the default 1200 pt.** `updateHeaderCompaction()` now runs at
   the end of every `renderLook` as well as on resize, and sets each button to what the width asks
   without the early return; a button without its symbol yet keeps its title.
6. **Low: «Отписаться» was not blue.** Reading 12 above.

## Older steps and tests changed by this stage

- `SelfTestRoundOne`: the first look at «Мастерская» is one request for page 1 and at most one for
  page 2 (asked ahead); the pager's page 2 may come from what was asked ahead (the check now asks that
  the stand-in served exactly the shown query at some time).
- `SelfTestRoundTwo`: «Общее» begins with «Внешний вид».
- `SelfTestRoundThree`: «Настроить заставку» is chosen from the tab bar's menu.
- `RoundTwoTests.aControlExistsOnlyWhenTheAgentListsItsCapability`: the sections of «Общее» begin
  with `appearance`.
- `RoundOneTests.WorkshopGridModelTests`: `workshopFilterDelay` 0.01 in its fixture; in
  `aBoxIsAQueryAtOnceAndIsStoredAfterTheLastChange` the save delay is 1 s (0.2 s raced the 300 ms
  wait under the full run).
- `Text.installedMenuWallpapers` is «Настроить обои»; `Text.buttonHeart` has no ♡/♥.

## Review of 1.1.1, fixed

- High: «Отмена» or the panel's close button during «Steam закрывается…» came after `steam://exit`
  and left Steam closed and not started again, with a result that said Steam had not quit. Now
  points 6 and 7. Tests: `RowResetReviewTests.cancelAndTheCloseButtonDoNothingBeforeTheOffer…`,
  `cancelAfterTheOfferWatchesOn…`, `theCancelledTextSays…`; self-test steps of the review.
- High: Steam's «ЗАКРЫТЬ» of Wallpaper Engine (caused by `steam://exit`, sent through the launcher as
  `--quit-window`) ended the window during the restart. Now point 14. Tests:
  `aQuitDuringTheStatusBarRestartIsHeld…`, `aQuitDuringThePanelsRestartWaitsForThePanel`,
  `aReopenWithdrawsTheHeldQuit`; a self-test step through `AppDelegate.mayEndNow`.
- Medium: the panel as a sheet queued unseen behind «Настройки» or a question. Now point 6
  (`RowResetPresenter.place(…, otherSheet:)`, `wanted` reads `attachedSheet`); a self-test step checks
  the placement. Not seen on the screen (sheets are never shown in tests).
- Low: later events swallowed by an open panel: point 15; test `aLaterResetReplacesAFinishedPanel…`.
- Low: wording: the unloaded service is no longer said to be «остановлена»; the result says
  «(изменение N)», not «(запись Steam N)». Test `theReviewedWordsOfTheResultAndTheUninstallSheet`.
- LibraryKit's review: `SteamContentLog.appsRunningOrUpdating(steamRoot:)` now reads the whole log up
  to 16 MiB; the call is unchanged, the README says so.

## What is proven, and how

- `tools/swift-test.sh Packages/DriftglassApp`: 566 tests in 140 suites pass (15 new in
  `OneOneZeroTests.swift`).
- `DRIFTGLASS_SELFTEST_ONLY=v110`: 51 steps pass (`content/reports/v110-ui-app/st-v110`, eight
  pictures); the timing step measured a cold page in 0.73 s and 30 thumbnails by 2.13 s through the
  real `WorkshopNetworkTransport` against the delayed stand-in, warm 0.014 s.
- The other only-modes after the change: round-1 56, round-2 58, round-3 37, increment-6 32,
  increment-7 43, increment-9 22, uninstall 40 steps, all passing.

## Not run here

- The whole self-test (it starts an agent under launchd) and `tools/build-app.sh`: the bundle stage.
- The real helper against Steam, a real «ЗАКРЫТЬ», the live Workshop.
- The snow on screen: its CPU and GPU cost, the occlusion pause with a real window, the frame rate cap
  as the render server applies it. Only the layer tree and its animations were checked.
- The tab menu opened by a real click or a held press, the hover tracking area with a real pointer.

# DriftglassApp: notes of increment 11, round 3 (2026-12-02)

The rest of one to one. The README section "Increment 11, round 3" says what exists; this file says
where it reads the contract, what is proven and what is not. Coded against LibraryKit's schema 9 (its
README, "Schema 9 and round 3", and the colleague's report of the same day) and against the agent's
message shapes of round 3 as the agent colleague's working tree had them on 2026-12-02
(`AgentCore/AppRules.swift`, `Hotkeys.swift`, `Profiles.swift`, `ControlProtocol.swift`,
`Screensaver.swift`, `ErrorCodes.swift`, `Catalogue.swift`): the capability names `app-rules`,
`hotkeys`, `profiles`, `screensaver-displays`, `image`, `web-user-files`, `reset-web-storage`,
`set-transition` are theirs.

## Where this differs from the contract, or reads it

1. **«Рекомендации» is a tab of its own** (between «Установлено» and «Мастерская», as Wallpaper
   Engine has it), and `--show workshop` (the agent's «Открыть Мастерскую») opens it; `--show browse`
   is new for the grid of «Мастерская». The round 1 step and test that had `--show workshop` open the
   grid were changed.
2. **Only the rows he looks at are asked**: three when the tab opens, the others as they come into
   view. The contract says each row is one request; rule 6 says only what he looks at is fetched.
3. **A tile of a row selects and shows the details of «Мастерская»** on the right of the tab (one
   request for the item page). A collection tile opens the collection as a grid.
4. **N of «Просмотреть всё от {author} (N)» comes from his public page** (`catalog.author`, one
   request, the newest-first page «Просмотреть всё» opens, then in the catalogue's memory), asked when
   the details of one of his files are shown, once an author per run (review of round 3). N of
   «Просмотр (N) пресетов» is the item page's own count, and after a look at the presets Steam's
   `total_count` of that query, as the contract says.
5. **The stub «Заблокированных обоев: N»** is a button under the grid, not a tile inside the
   collection view; a click shows the files after the others, dimmed, and the same button then reads
   «Скрыть заблокированные». In «Рекомендации» the count stands on the row as a label that does not
   invite a click («Заблокированных обоев: N (видны через «Больше»)»): the row's «Больше» opens it in
   «Мастерская», where the stub shows them. The stub's text is the window's own (`Text.blockedStub`,
   with the comma LibraryKit's `RelatedTexts.blockedStub` lacks).
6. **«Загрузить все»** makes the library wait for every file the grid shows (`subscribe`, the same as
   LibraryKit's `requestSubscribeAll` with the tiles' facts kept; files of blocked authors only while
   the stub shows them) and opens the collection's page in his Steam client: Steam's own «Подписаться
   на все» is his click, as every subscription is, and it subscribes every file; the message says so.
7. **Updates**: the badge comes from `updateMarks` at every look at the client; the daily check runs
   at a regular look (at most once a run; the window sets `dailyUpdateCheck`, the unit tests switch it
   off) and speaks only when it found something. **The window's own importer follows «Обновлять
   автоматически» too** (`holdClientUpdates`), not only LibraryKit's `ClientWorkshopSession`, because
   the window imports through `LibraryService.steamLook`. «Обновить» is a context-menu entry of a
   tile, enabled while the client holds the newer copy.
8. **Application rules and hot keys are kept by the library and translated for the agent**:
   a `loadwallpaper` target or a wallpaper hot key goes as what `set` takes (its saved values); a
   playlist and a profile by name when the agent reads the catalogue (where the window lists them),
   else the playlist or profile itself; a hot key's display key becomes the agent's display id. A
   rule whose target cannot be shown is left out and named. The lists are sent when they change and
   after each new start of the agent (another pid), and not at all while both sides hold none.
9. **The hot key dialog takes the key pressed in the dialog itself** (`HotkeyRecorderField`, the
   dialog's first responder): no global monitor, no event tap, no permission. A hot key for a
   wallpaper is set from the tile's menu («Назначить горячую клавишу…»); a saved playlist or a
   profile from the dialog's «Назначить клавишу: Плейлисту… / Профилю…» (review of round 3). A
   playlist or profile key carries no display (`location` nil). «зарегистрирована» says only that the
   agent registered the combination (its probe 4a answered registration, not a delivered press).
10. **Profiles live under «Мониторы»** (Wallpaper Engine has them in its display dialog). Saving takes
    what every display shows from the agent's status (a display that plays its playlist: the playlist;
    otherwise the wallpaper's library key); a display that shows a file outside the library is left
    out. Loading: with the agent's `profiles` one `profile load` carrying the resolved profile (displays
    by UUID); without it the window's own `set-layout` and per display `set` / `set-playlist`.
    **The agent keeps no display "as it is"** in a profile: `showProfile` makes the profile the whole
    saved state, and a display with neither an entry of its own nor `all` is stopped
    (`AgentController+Layout.showSavedState`). The review suggested leaving an unresolvable display out
    of the profile; that would still empty it. So a profile with a wallpaper or playlist that cannot
    be shown now is "incomplete": the window loads it with its own requests (the display keeps what it
    shows), leaves it out of `agent-catalog.json` (the tray cannot load it), and a rule or hot key that
    loads it is left out and named.
11. **`-control`**: `play` is `play` with `stop-play` (Windows' «play» resumes from pause or stop),
    `resume` without; `stop` is Windows' stop (`stop-playback`; refused with 1 without `stop-play`);
    `closeWallpaper` is `stop`. `-location` takes a UUID, a display id, or `MonitorN` (the research
    reads Wallpaper Engine's `Monitor0` as a location; not seen on his PC). `applyProperties` changes
    nothing that is saved. Every refusal is 1 with its reason; the play-in-window flags are 64 with
    theirs (`hideIcons` and `showIcons` were too, until 1.1.1 made them send the agent's rule
    `hideIcons`).
12. **«Открыть фоновое изображение» has no tile in «Установлено»**: LibraryKit imports item folders
    and video files only, and a picture is neither; the window clones the picture into
    `<support>/pictures/` and shows it as the agent's still-picture kind. Wallpaper Engine lists such a
    picture as «Локальное изображение». (needs_from_other_packages: LibraryKit `importPictureFile`.)
13. **The wizard is a sheet of four pages** and is shown only in a live run on a library without
    `wizard.shown`; «Оформление окна» is the window's appearance (Как в системе / Светлое / Тёмное),
    kept in `window-state.json` (`window.theme`).
14. **«Выцветание» is a switch of «Настройки → Ещё»** (on by default; one second, the agent's default)
    and goes with every `set` the window makes from a click; playlists keep their own transition.
15. **«Сбросить настройки»** puts back the rules the window shows, «Реакция на звук», «Обновлять
    автоматически», «Открывать страницу в Steam при подписке» and «Выцветание»; the start at login
    stays (it is a system change of its own).
16. **«Сбросить» of a web wallpaper** sends `reset-web-storage` for its folder before the values go
    back (the agent reloads the page); an agent without the capability keeps the storage, as before.
17. The release value of `appRound` stays "r2": it changes in LibraryKit, WallpaperAgent and
    DriftglassApp at once (the bundle stage).

## Older steps and tests changed by this round

- `SelfTestRoundOne`: the window has three tabs; `--show workshop` and its hand-over open
  «Рекомендации»; the first request of the grid of «Мастерская» is counted from just before it is
  shown (the rows of «Рекомендации» are asked before).
- `SelfTestRoundTwo` and `SelfTest` (increment 4's web view step): three tabs, «Мастерская» is the
  third.
- `RoundOneTests.theCommandLineNamesAPlaceOrAsksToClose`: `ShowPlace` has `explore` and `browse`.
- `RoundTwoTests`: «Общее» has the sections «Обновления Мастерской» and «Ещё» after «Steam».

## The review of round 3 (fixed 2026-12-02)

Each finding was reproduced in code (and, where it could be, by a test that failed first), fixed at
its cause and given a regression test in `Tests/DriftglassCoreTests/RoundThreeReviewTests.swift` or a
self-test step.

1. **High: the editor of the application rules offered no running applications in the real
   window.** `AppModel.runningApplications` was set only by the self-test and the tests.
   `wireRoundThree` now sets it to `MainWindowController.workspaceApplications`
   (`NSWorkspace.shared.runningApplications`, no permission), filtered by
   `RunningApplication.offered` (ordinary applications with a bundle identifier, each once, by
   name). Test `theEditorOffersOrdinaryRunningApplicationsOnceByName`; self-test step «the window
   gives the editor the applications that run on this Mac» checks the window's own provider before
   the step that injects a list (it writes only the count), and the run's provider is put back after.
2. **Medium: loading a profile emptied a display whose wallpaper or playlist could not be shown**, and
   a failed playlist was not even named. See deviation 10: an incomplete profile is loaded display by
   display (that display keeps what it shows; the message names what is missing and «Мониторов
   оставлено как было: N»), is not written to `agent-catalog.json`, and a rule or hot key that loads it
   is left out. `{"none": true}` only for an entry that names nothing. A rule whose target cannot be
   shown is now named also when the list the agent gets did not change (it was silent when the only
   rule was the one skipped). Test `aProfileWithAWallpaperThatIsGoneLeavesThatDisplayAsItIs`.
3. **Medium: unblocking did not bring files back into «Рекомендации»**, and the count only grew.
   `regroupBlocked(unblocked:)`: a block takes the files out at once; an unblock asks the rows that hid
   files again (`exploreRow` with the new list, `refresh: false`: the catalogue's memory, no request
   within ten minutes) and takes its count instead of adding. Test
   `unblockingBringsTheFilesBackIntoTheRowsWithTheirCount` (no request is made).
4. **Medium: the success paths of «Проверить обновления» and «Сверить подписки со Steam» were not
   exercised; «Сбросить настройки» passed without resetting anything.** Unit tests
   `aCheckThatFindsAnUpdatePutsTheBadgeOnTheTile` (the Workshop in memory gives the baseline, then a
   new `hcontent_file`: mark, badge, message), `checkingTheSubscriptionsQueuesNewIdsAndMarksTheOnesThatLeft`
   (an installed row and the client's list in the fake Steam tree: a new id is queued; an id that left
   is awaiting confirmation at the first look and «отписано в Steam» with its copy kept a look
   `clientAbsenceSeconds` later). The self-test now builds the installed row, a Workshop file the
   client holds, then a newer copy with other files and a new subscription, and checks the update mark
   and badge, the queued id and «Обновить»; it cleans up after itself. Found by this: **the same files
   under a new manifest are no update** (LibraryKit only notes the manifest), so the self-test changes
   the files. The reset step switches «Выцветание» off first and counts the question; this showed that
   **«Сбросить настройки» said «и так по умолчанию» after a change of the window's own settings**: the
   message now counts them (test `resetSettingsCountsTheWindowsOwnSettings`).
5. **Low: the row stub of «Рекомендации» invited a click it did not answer.** The row says
   «Заблокированных обоев: N (видны через «Больше»)»; the grid's stub has the comma.
6. **Low: a profile display that is not connected was never named.** `agentUUID` returns whether the
   display is attached; a UUID that is not is still sent (the agent keeps it) and counted
   («Мониторов профиля сейчас не подключено: N»). Test `aProfileDisplayThatIsNotConnectedIsSentAndNamed`.
7. **Low: «Загрузить все» asked for the files of blocked authors.** Left out unless the stub shows
   them; counted in the message. Test `downloadAllLeavesTheFilesOfBlockedAuthorsOut`.
8. **Low: some «+» refusals were English.** `Text.exploreRefusal` maps «exists already», «order of a
   row», «larger than 64 KiB», «no row of his own». Test `aRowThatExistsAlreadyIsRefusedInRussian`.
   (A typed refusal from LibraryKit would be better; LibraryKit is at rest in this stage.)
9. **Low: `applyProperties` with bad JSON was 2 without the wallpapers and 64 with them.**
   `ControlCommand.parse` checks that `-properties` is a JSON object with a value. Test
   `applyPropertiesWithoutAJSONObjectIsAUsageErrorAtOnce`.
10. **Low: the pictures folder grew with every «Открыть фоновое изображение».** The same bytes reuse
    their copy; after a picture is shown, copies nothing shows go (README for the guards). Test
    `theSamePictureIsCopiedOnceAndCopiesNothingShowsGo`.
11. **Low: the screensaver switch followed `window-state.json` only.** `screensaverSeparate` is true
    when the agent's screensaver shows an item (common or per display) or the window chose that mode.
    Test `theScreensaverSwitchFollowsTheAgentsScreensaver`.

Missing contract bullets:
- «The editor offers the running applications»: item 1.
- Profiles «in … hot keys»: «Назначить клавишу: Плейлисту… / Профилю…» in the dialog; the note under
  the list says where each kind is given (`Text.hotkeysAssignedNote`, instead of LibraryKit's
  `HotkeyList.assignedInBrowserText`). Test `aPlaylistAndAProfileCanBeGivenAHotKey`; self-test step.
- «Просмотреть всё от {author} (N)» from his public page: deviation 4. Test
  `theAuthorsCountComesFromHisPublicPageWhenADetailIsShown`; the self-test step checks the number.
- **Not fixed: «Открыть фоновое изображение» as an item of «Установлено».** It needs LibraryKit to
  import a picture (a kind and a tile); LibraryKit is at rest in this stage. Still asked of it.
- The stub of «Рекомендации»: item 5 (the row does not show blocked files itself; «Больше» does).

Also: «работает» after a hot key became «зарегистрирована» (the agent's probe answered registration
only; the agent colleague asked not to present `registered` as proof).

## Review of 1.1.1, fixed

- High: «Отмена» or the panel's close button during «Steam закрывается…» came after `steam://exit`
  and left Steam closed and not started again, with a result that said Steam had not quit. Now
  points 6 and 7. Tests: `RowResetReviewTests.cancelAndTheCloseButtonDoNothingBeforeTheOffer…`,
  `cancelAfterTheOfferWatchesOn…`, `theCancelledTextSays…`; self-test steps of the review.
- High: Steam's «ЗАКРЫТЬ» of Wallpaper Engine (caused by `steam://exit`, sent through the launcher as
  `--quit-window`) ended the window during the restart. Now point 14. Tests:
  `aQuitDuringTheStatusBarRestartIsHeld…`, `aQuitDuringThePanelsRestartWaitsForThePanel`,
  `aReopenWithdrawsTheHeldQuit`; a self-test step through `AppDelegate.mayEndNow`.
- Medium: the panel as a sheet queued unseen behind «Настройки» or a question. Now point 6
  (`RowResetPresenter.place(…, otherSheet:)`, `wanted` reads `attachedSheet`); a self-test step checks
  the placement. Not seen on the screen (sheets are never shown in tests).
- Low: later events swallowed by an open panel: point 15; test `aLaterResetReplacesAFinishedPanel…`.
- Low: wording: the unloaded service is no longer said to be «остановлена»; the result says
  «(изменение N)», not «(запись Steam N)». Test `theReviewedWordsOfTheResultAndTheUninstallSheet`.
- LibraryKit's review: `SteamContentLog.appsRunningOrUpdating(steamRoot:)` now reads the whole log up
  to 16 MiB; the call is unchanged, the README says so.

## What is proven, and how

After the review's fixes (2026-12-02): `swift build -j 2` through the lock, «Build complete», no
new warning; `tools/swift-test.sh Packages/DriftglassApp`: 551 tests in 136 suites passed (14 new in
`RoundThreeReviewTests.swift`); the self-test parts of the debug build: round-3 37 of 37, round-2 58,
round-1 56, increment-6 32, increment-7 43, increment-9 22, uninstall 40, all passed. Logs in
`content/reports/r3-DriftglassApp-fix/`.

Run on 2026-12-02 (after the round's code): `swift build -j 2` through the lock, «Build complete», no
warning; `tools/swift-test.sh Packages/DriftglassApp`: 537 tests in 135 suites passed (27 of them
new in `Tests/DriftglassCoreTests/RoundThreeTests.swift`, 8 suites). The self-test of the debug
build, each part alone (`DRIFTGLASS_SELFTEST_ONLY`, no agent process, nothing on screen): round-3
34 of 34 with 8 pictures, round-2 58 of 58, round-1 56 of 56, increment-6 32 of 32, increment-7 43
of 43, increment-9 22 of 22, uninstall 40 of 40. The whole self-test (it starts the bundle's agent)
and the bundle were not run. `RoundThreeTests.swift` proves the request shapes against the agent's text, the
reading of a status of round 3, the command line's parsing and its runs against the fake agent
(exit 0, 1, 2, 64), «Рекомендации» against the Workshop in memory (rows in view only, like,
dislike, follow, his own rows, «Больше»), related views and the block list, a collection with
«Загрузить все», the update marks and the switch, the rules, hot keys and profiles handed to the
agent, the wizard, the fade, a picture, a file property, «Сбросить» with the storage, the screensaver
grid, «Сбросить настройки». The self-test steps of `SelfTestRoundThree.swift` press the controls.

## Not run here

- Nothing of round 3 ran against the agent colleague's built agent, the real Workshop, the real
  Steam client or his library. The shapes were read from the agent's working tree of the same day;
  that both sides agree is for the bundle stage and the sitting.
- A real hot key press, the hot key dialog's key field on screen, an application rule firing for a
  real application, the open panels, the wizard on screen: the self-test drives the panels' methods.
- `-control` from a shell against the installed bundle (the runner was run in-process against the fake
  agent and the stand-in).
- The review's fixes: the live list of running applications was read only in the self-test (its
  count); the editor was not seen on screen. The author count against the real Workshop, the
  regrouping of real rows, and a profile with a missing wallpaper against the real agent were not run.

# DriftglassApp: notes of increment 11, round 2 (2026-12-02)

The window and the settings as Wallpaper Engine. The README section "Increment 11, round 2" says
what exists; this file says where it reads the contract, what is proven and what is not. Coded
against LibraryKit's schema 8 (its README, "Schema 8") and against the contract's message shapes
for the agent, compared with the agent colleague's working tree of the same day
(`AgentCore/Rules.swift`, `Playlist.swift`, `Catalogue.swift`, `ControlProtocol.swift`).

## Where this differs from the contract, or reads it

1. **«Общее» shows the Steam row**, not a SteamCMD state (the amendment wins).
2. **The filter column is closed when the window opens** and its open state is not kept, as in
   Wallpaper Engine; the groups inside it are not collapsible one by one (the PC report has
   «Тип», «Возрастной рейтинг» and «Разрешение» folded at first).
3. **«Избранные» of «Показать только»** is the library's own favourite mark and is never stored
   (a filter of the moment, as in Wallpaper Engine). «Совместимые с Android» is not offered.
4. **«Рейтинг» is shown disabled while no wallpaper has a score**, with the reason as its tooltip.
5. **`LibraryFilter` lives on** for older callers: its text, favourites and collection feed the
   new reading; a kind, a presence, a rating or one of the old orders switches the reading back
   to the one of before round 2. No control in a view sets those any more.
6. **The star of a favourite tile became the heart of the marks**; the corner belongs to the
   playlist check box. «Установлено» has no disk mark (everything there is installed or says so).
7. **The strip's display with one display, or with «Все мониторы», is the main display.** With
   one display the request names no display (as every other request of the grid does); with
   several and «Все мониторы» it names the main display (review of round 2), so the playlist
   plays only where the library keeps it.
8. **«Загрузить» is a pull-down menu**, not the list dialog «Открыть плейлист»: the saved
   playlists, and «Удалить ▸» with the same names. Deleting asks (the contract; Wallpaper Engine
   does not ask). No hot key field anywhere (round 3).
9. **A click on a wallpaper that is in the display's playlist plays the playlist from it**
   (`set-playlist` with `start`); a wallpaper outside the playlist is shown on its own and the
   playlist stops at the agent until a thumbnail is clicked or the strip changes. The PC report
   leaves open what Wallpaper Engine's native side does here.
10. **«Очистить» and the last × leave the wallpaper that shows**, set again as a wallpaper on its
    own (the report: "what stays on screen is decided by the native side").
11. **A playlist of one entry is sent as a playlist** (Wallpaper Engine counts a playlist as active
    from two entries); «Сохранить» needs two, as there.
12. **«День недели» is sent as seven items**, one per day, laid out by
    `PlaylistSettings.weekdaySpans` (Wallpaper Engine's sharing of the week). The agent's own rule
    for fewer than seven items was a plain modulo when this was written; with seven items both
    agree, so the window does not depend on which the agent ends with. The price: at midnight the
    agent goes from one item to the next also when both are the same wallpaper.
13. **No timeline with draggable borders** for «Время суток»: each thumbnail says its part of the
    day, and «Задать конец отрезка…» asks for a time (steps of five minutes, 00:05 to 23:55).
14. **Transitions**: «Отображать переход обоев» is fade or none, the time 200 to 5000 ms (the
    agent's range); Wallpaper Engine's other 26 effects are not in 1.0.0 (the contract).
15. **«Настройка плейлиста» writes minutes**: the timer is at least one minute (the agent takes
    ten seconds; a saved shorter interval is shown as one minute and written back as one).
16. **The quality buttons write the frame rate too** (10, 15, 25, 30), as in Wallpaper Engine.
    "His current frame-rate rule is kept" is read as: nothing changes it unless he presses a
    button or moves the slider; no preset is applied by itself.
17. **«Масштаб сцен» and «Клики по рабочему столу»** are our own rules and have a row each
    («Качество», «Мышь»). The sheet «Правила» of before is still under the application menu
    («Правила…») and is what the older self-test steps press; the window «Настройки» has no
    button for it.
18. **«Отмена» of «Настройки» does not take back** what a sheet of its own did: the screensaver,
    «Перезапустить Steam», the sound permission, «Остановить обои». Its key is Escape.
19. **«Мониторы»**: the overlay covers the whole window; the panel of before is inside it (the
    pop-up «показать на этом дисплее» stays). No split, group, clone source or profile (the contract).
20. **«Удалить обои» keeps the display's playlist in the library** (review of round 2; it deleted
    it before without a question). That Wallpaper Engine drops the monitor's playlist here is not
    confirmed in the PC report; nothing he built is deleted without a question, and the strip
    plays it again at its next change or a click on a thumbnail.
21. **«Звук» (the wallpaper's own on/off switch) stands above «Громкость»** in «Свойства»; it is
    ours (Wallpaper Engine has only the slider).
22. **The zoom of «Свободный» is 10 to 1000 %** (what the agent takes); the library keeps 1 to
    1000 and a smaller saved value is raised to 10 when it is read.
23. **«Применить ко всем»** lists the shared options this wallpaper has a control for. The button
    «Восстановить значения по умолчанию» of Wallpaper Engine's dialog is not there. The scheme
    colour is not among them (LibraryKit: it is a property of each wallpaper).
24. **«Поделиться пресетом» writes what the wallpaper plays with** (his choices and the stored
    defaults). `fit`, `free`, the colour of the bars and the frame limit have no row in Wallpaper
    Engine's JSON and are named under the text. A pasted text changes only what it names.
25. **«Открыть оффлайн обои»** takes files and folders and uses the import of before; a still
    picture and a URL are round 3.
26. **`agent-catalog.json`** holds saved playlists and recent wallpapers; a recent *playlist* is
    not written (a display's playlist has no name of its own to offer). It is written only for an
    agent that lists `catalogue`.
27. **`AgentRules.Name` was not extended.** The rules of round 2 are `EngineSetting` and travel in
    `AgentRules.more`, so the sheet «Правила» of before and its steps are untouched.
28. **The five new options have no capability**: an agent is taken to know them when a wallpaper
    it shows reports one, or, while nothing shows, when it lists `playlist-modes`.

29. **`OptionName.propertySection` now begins with the loudness** («Громкость» is inside
    «Свойства»), so «Сбросить» of «Свойства» puts the loudness back too; the «Сбросить» of our own
    group puts back the frame limit alone. The older tests and self-test steps that spelled the
    sections of increment 6 were changed to say so.
30. **«Поделиться JSON'ом» no longer copies by itself.** It opens the dialog; «Копировать» copies.
    The older test and self-test step that read the clipboard after the button now write the
    document of before themselves and check that it is still read.

## Known gaps

- **«Отмена» of the main window does not take back the strip in the library.** The agent puts
  back what the displays showed (`snapshot restore`), playlist included; the library keeps the
  display's playlist as it was changed. At the next start the strip shows the changed list while
  the agent still plays the old one, until the strip is changed or a thumbnail is clicked.
- A wallpaper shown by a click on a thumbnail or on a tile of the playlist is written into the
  history; one the agent's own timer moves to is not (the window is not told).
- The strip's thumbnails of a video without a preview picture are a frame of the video, made
  the first time it is shown (a moment later than the others).
- The pop-ups of «Настройки» are at most 170 pt wide (`PropertyRow`): «Остановить (освободить
  память)» is cut in the closed pop-up and whole in its menu.

## The review of round 2 (fixed 2026-12-02)

Findings 1 to 4 were reproduced by the reviewer's probe tests on the code of before (their log,
`content/reports/r2-review-DriftglassApp/probe1.log`: 1 and 3 failed, 2 printed the mismatch, 4
asserted the wrong behaviour); 5 to 8 by reading the code of before. Each is fixed at its cause and
has a test in `RoundTwoReviewTests.swift` (not run on the code of before):

1. **«Безопасный запуск», «ОК» with a refused box** (high): `answerSafeStart` returned before
   `restore` when `set-rules {safeMode}` failed, and had already marked the question answered.
   Now «ОК» always sends `restore`; the refused box is said after it
   (««Защита от сбоев» не изменена: …»); a `restore` that never reached the agent leaves the
   question open for the next status.
2. **Captions of «День недели» / «Время суток»** (high): they were laid out over every entry of
   the strip while the request carries only the entries with files that can be shown. Both now
   use the same list (`playedStripIndices`, the rule of `resolveStrip`); the last entry that plays
   ends at midnight in both; an entry left out reads «пропускается».
3. **«Отмена» of «Настройки» with a change in flight** (medium): `perform` ran the settings'
   actions side by side. They now run one after another (`Action.queuesWithSettings`,
   `AppModel.settingsQueue`), so «Отмена» reads the agent's state after every earlier change was
   answered.
4. **The tile's check box in a mixed selection** (medium): it sent `stripToggle` of the
   selection, which added when not every key was in. It now sends `.stripCheck(keys:on:)` with
   the box's own new state (`stripCheckAction`): off takes the selected wallpapers out, on puts
   the missing ones in; a tile outside the selection acts alone.
5. **`agent-catalog.json` resolved at every reload** (medium; not measured, read in the code):
   `writeCatalogue` first reads `LibraryService.catalogueStamp` (database rows only: the saved
   playlists and their wallpapers, the history, each named wallpaper's row, saved settings and
   presets, the defaults) and the agent's capabilities and known options; the saved playlists are
   resolved again only when that changed (`catalogueBuilds` counts it for the test). What a
   wallpaper's files say reaches the catalogue through its row (import and scan write it); a
   change of the base assets' colour tables or of a dependency's files alone is not noticed until
   something else changes.
6. **«Удалить обои» deleted the display's playlist** (medium): it now only stops the display
   (`stop`) and drops a hand-over still waiting; the playlist stays in the library.
7. **English reasons in «Поделиться пресетом»** (low): `WEPresetJSON.ReadError` is said by
   `Text.presetReadError`, the skip reasons LibraryKit writes by `Text.presetSkipReason` (a
   reason it does not know reads «значение не принято»).
8. **«Копировать» copied the values in force** (low): it now copies Base64 of the text the field
   holds, checked as «ОК» checks it (a Base64 text goes as it is); `.copySharedPreset(itemID:text:)`.

From the review's list of what the contract asks and the window lacked: **the strip with several
displays and «Все мониторы»** now names the main display in its requests (item 7 above). **The
timeline with draggable borders of «Время суток»** is not built: the contract's round 2 text does
not name it, and the per-thumbnail time (item 13) is the working form of it.

Proven after the fixes: `tools/swift-test.sh Packages/DriftglassApp` 510 tests in 127 suites
(`RoundTwoReviewTests.swift` 10 of them); the self-test parts against the stand-in, each with a
throw-away run-time folder and hidden windows: `round-2` 58, `round-1` 56, `increment-7` 43,
`increment-6` 32, `increment-9` 22, `uninstall` 40, all passed. The round-2 step of «Удалить
обои» now checks that the strip keeps its two thumbnails. Not run: the bundle, the real agent,
`real-library`, `tools/verify-all.sh`, `tools/real-pass.sh`.

## Review of 1.1.1, fixed

- High: «Отмена» or the panel's close button during «Steam закрывается…» came after `steam://exit`
  and left Steam closed and not started again, with a result that said Steam had not quit. Now
  points 6 and 7. Tests: `RowResetReviewTests.cancelAndTheCloseButtonDoNothingBeforeTheOffer…`,
  `cancelAfterTheOfferWatchesOn…`, `theCancelledTextSays…`; self-test steps of the review.
- High: Steam's «ЗАКРЫТЬ» of Wallpaper Engine (caused by `steam://exit`, sent through the launcher as
  `--quit-window`) ended the window during the restart. Now point 14. Tests:
  `aQuitDuringTheStatusBarRestartIsHeld…`, `aQuitDuringThePanelsRestartWaitsForThePanel`,
  `aReopenWithdrawsTheHeldQuit`; a self-test step through `AppDelegate.mayEndNow`.
- Medium: the panel as a sheet queued unseen behind «Настройки» or a question. Now point 6
  (`RowResetPresenter.place(…, otherSheet:)`, `wanted` reads `attachedSheet`); a self-test step checks
  the placement. Not seen on the screen (sheets are never shown in tests).
- Low: later events swallowed by an open panel: point 15; test `aLaterResetReplacesAFinishedPanel…`.
- Low: wording: the unloaded service is no longer said to be «остановлена»; the result says
  «(изменение N)», not «(запись Steam N)». Test `theReviewedWordsOfTheResultAndTheUninstallSheet`.
- LibraryKit's review: `SteamContentLog.appsRunningOrUpdating(steamRoot:)` now reads the whole log up
  to 16 MiB; the call is unchanged, the README says so.

## What is proven, and how

- `tools/swift-test.sh Packages/DriftglassApp`: 500 tests in 126 suites (468 before the round).
  `RoundTwoTests.swift`: 32 tests in 6 suites (the shapes of the new requests and of a status of
  round 2, the settings' values, the strip's keys, the words; «Установлено»: the column, the
  counter, the six orders, pages, tile sizes, «Показать только» forgotten, the old narrowing; the
  strip: Windows' defaults, repeats, move, ×, clear, save, load, delete, the modes with and
  without `playlist-modes`, the week laid out over seven items, a day marker, a click that plays
  from an entry, the handover after a change and after the agent's menu, an entry's preset, a
  playlist changed while nothing runs; «Настройки»: rows by capability, a change, the quality
  buttons, «Отмена»; safe start, stop and play, «Открыть оффлайн обои», «Применить ко всем» with
  defaults, the flat JSON with Base64, `agent-catalog.json` with its mode and bound, the rows of
  the alignment, an agent of before, «Запись звука»). The fake agent gained the capabilities of
  the round; eight older tests were changed where round 2 changed a word, a section or a button.
- `DRIFTGLASS_SELFTEST_ONLY=round-2`: 58 steps, 14 pictures, exit 0. Run again after it: `round-1`
  56, `increment-7` 43, `increment-6` 32, `increment-9` 22, `uninstall` 40, `real-library` 47
  (the development library; its pictures were not opened), all exit 0. Older steps were changed
  where the window changed: the tab count, the settings sheet (now a window), «Мониторы» (now an
  overlay), the numbered image filters, the share and apply-to-all dialogs, the sections of
  «Сбросить», and the two helpers that chose a tab by its number (asked for the third tab, the
  segmented control raised an exception that AppKit swallowed, and the run stood still).
- Found by the self-test and fixed: `NSStackView.removeArrangedSubview` raises for a view that
  is not one of its arranged subviews (the row of a group heading); the exception was swallowed
  by AppKit and left the run suspended, or crashed it later.
- The pictures of the round-2 run were looked at (the project's own test clips only): the strip
  with its buttons and thumbnails, the filter column, «Производительность», the overlay
  «Мониторы», the details with groups.

## Not run here

- The whole self-test and the bundle (`tools/build-app.sh` is not this stage's).
- The real agent's round 2 capabilities: only the fake agent of the unit tests and the stand-in
  of the self-test, both written against the contract and the agent's working tree.
- The window on screen: the drag of a thumbnail (the drop handler's call is what the tests
  make), the menus as menus, the sheets as sheets, the settings window as a window.

# DriftglassApp: notes of increment 11, round 1 (2026-12-02)

Stages A (the skeleton) and B (the Workshop) of the window, as amended on 2026-12-02 (the real
Steam row; the Steam client downloads). The README section "Increment 11, round 1" says what
exists; this file says where it reads the contract, what is proven and what is not.

## Where this differs from the contract, or reads it

1. **`browser.lastselectedmonitor` is in the library's `meta` table** since the review (LibraryKit
   opened `browserValue` / `setBrowserValue`). The value is the display's UUID, `id:<n>` for an
   agent without UUIDs, or `all`. «Открывать страницу в Steam при подписке» is ours, not Wallpaper
   Engine's, and stays in `<support>/window-state.json`.
2. **«Все мониторы» exists.** With several displays the pop-up of the header lists every display
   and «Все мониторы» (a `set` without a display, which the agent has had since increment 1). The
   header reads «Монитор N · Выбрать монитор:» before that pop-up, which shows the chosen display
   (the contract's words; a pop-up instead of a button that opens the monitor overlay, which is
   round 2).
3. **With one display the target is "every display"** (`set` without `display`), as before; the
   header is hidden.
4. **A click on the tile that shows already sets nothing again** (neither does an arrow key that
   lands on it). The contract does not say; a second `set` would start the wallpaper over.
5. **A click on a tile without files or on a program for Windows only selects.** A double click
   on the program still answers with the reason.
6. **«Отмена» without a snapshot only closes**: no wallpapers running, an agent without the
   capability, an agent that started anew since the window opened (`no-snapshot`), or wallpapers
   that answered only after something had been chosen here. The tooltip says which. `drop` is
   sent for «ОК», the red button and `--quit-window`; a plain Quit (⌘Q) does not send it (the slot
   is replaced by the next `take`), but it too waits once for a click that has not been sent.
   «Отмена» has no key equivalent (Escape was the author's addition and is gone).
7. **«Применить» is gone from the window but not from the code**: `applyButton` is in no view and
   is pressed only by the older self-test steps. The pop-up of the header is `targetPopup` of
   before, the display rows are `displayRows` of before inside «Мониторы», `steamLabel` and
   `steamImportButton` are inside the sheet «Получение обоев». Kept so that the 3800 lines of
   older self-test steps keep testing the same model actions.
8. **«Настройки» is a sheet with two groups**, not the window of round 2. It holds what left the
   main window and the row of the amendment.
9. **The reopen event always shows «Установлено»**, also for a click on the Dock icon (the event
   does not say who sent it).
10. **`--quit-window` ends the application through `NSApp.terminate`**, not through the window's
    close, so that an open sheet cannot keep it from ending. A copy of library files that is under
    way still holds it once, as every quit.
11. **The look at the client is composed in `LibraryService.steamLook`**, not taken from
    `ClientWorkshopSession.pass()`: same calls in the same order (`snapshot`, `syncClient`, the
    importer's pass, `syncClient` again after an import), but with the service's one importer, so
    that «Импортировать из Steam» and the regular look share what they know, and the status line
    of «Получение обоев» keeps its scan. If LibraryKit changes `pass()`, this must follow.
12. **The age question is one answer for both ratings.** LibraryKit keeps one flag
    (`browser.agegateconfirmed`) that opens 12+ and 18+ together, so the window asks for the birth
    date before the first box of either and confirms only from 18 years. A younger answer changes
    nothing and stores nothing.
13. **«Все» and «Ничего» of «Метки» both end with «Неопределенный жанр» off** in the tab
    «Мастерская» (the PC report, `work/static-results.json`: «в Мастерской «Неопределенный жанр»
    всегда остаётся выключенным»; `report.txt` cuts the line off). Its own box still switches it:
    the sentence is about the two buttons.
14. **Tags are drawn pills** (`TagPillsView`), wrapped to the width of the details column.
15. **Collections are not tiles**: a result of file type 2 is left out of the grid (collections as
    a grid are round 3).
16. **Several files subscribed at once open no page**; each has «Открыть в Steam» under «Ждут
    подписки в Steam». «Отписаться» always opens the page (the setting is about subscribing).
17. **«Отписаться» does not delete the copy at once** while the row is installed: the amendment's
    "the copy goes when the client drops the id" (LibraryKit's sync, at the second look that
    misses the id). The displays and the playlists are cleared at once, as the contract says.
    Without an installed row the copy goes at once, because the client's list never changes then.
    In both cases the copy stays while a display still shows the wallpaper (see the review below).
18. **A subscription keeps its record when a wanted list that named it is deleted**
    (`deleteWantedList`): only rows of source `client` (the client lists it, or he asked here).
19. **The favourite of a file that is not in the library** puts it on the wanted list `browser`
    first (the list «В список загрузки» used), so that there is a record to mark. LibraryKit has
    no public way to make a record without a list or a subscription. Which records only a heart
    made is kept in `meta` as `browser.heartrecords` (a JSON list of ids; our own key behind the
    `browser.` door), so that a heart taken back can take the record away again.
20. **«Перезапустить Steam» starts Steam again also when the helper refused** (the client was quit
    on his click), and says what the helper said. The window's own run of the helper counts as the
    row's state until the agent's next run is newer (`AppModel.steamRow`).
21. **A row that cannot be taken back does not stop «Удалить…»**, except while Steam runs: a
    changed file format or a helper that does not answer is said in the report, and the launch
    entry stays until Valve's next record replaces it.
22. **`AudioHelperCheck` expects the contract's names**: `CFBundleName` «Wallpaper Engine»,
    `CFBundleDisplayName` «Driftglass Audio» (the file name). `tools/app-audio-helper.sh` still
    writes «Driftglass» for both until the bundle stage changes it; until then the bundle's
    self-test step about the audio helper fails with exactly these two names.
23. **The version** is `appVersion` "1.0.0" (read by `tools/build-app.sh` for the Info.plist) and
    `appRound` "r1"; `--version`, the launch log and «О приложении» show "1.0.0-r1".
24. **`WorkshopStandIn` is product code of DriftglassCore** (as `WorkshopSamplePages` is of
    LibraryKit): the self-test and the unit tests share it. A normal run never makes one.
25. **Thumbnails are held in memory only** (`WorkshopPictureStore`, 40 MiB, 240 pictures), asked
    through the catalogue under its one-request-a-second rule: a page of 30 tiles fills in about
    half a minute unless the coordinator sets `picturePacingSeconds`. Requests of tiles he no
    longer looks at are cancelled, so that half minute is never longer than one page.
26. **Rule 8 (sound by default, volume 50) lives in the window**, because the agent declined it
    (its default stays silent, full volume): `AppModel.soundDefault`. The window names `muted`
    false and `options.volume` 0.5 itself wherever it hands a wallpaper over, and after «Сбросить»
    names 0.5 again instead of the agent's `null` (which would mean 1.0). A wallpaper somebody
    sets with `driftglassctl` without options still plays silent at full volume: that is the
    agent's default, not the window's. The self-test and the fixtures of the older unit tests run
    with `SoundDefault.silent` (the old default): the whole self-test shows wallpapers through the
    real agent and must not be heard, and about a hundred older expectations spell `muted: true`
    for the default of their time.
27. **A subscription shown again after «Отписаться» is not a change of mind.** The tile stays
    clickable until Steam drops the file; when it does while the wallpaper is on a display, the
    display is cleared and the copy removed (what «Отписаться» said would happen), never the
    other way round.

## The review of round 1 (fixed 2026-12-02)

Each finding was reproduced first (the failing test and self-test step by running them; the
others by a test written to the reviewer's scenario, which is now its regression test in
`ReviewElevenTests.swift`).

- **The test and the self-test step about «Отписаться» failed against the fixed LibraryKit**
  (a dropped id is believed only at a second look ten seconds later). The test advances the
  library's clock and looks again; the self-test got a clock for that (`SelfTestWorld.clock`).
- **«Отмена» with a click under way** sent the waiting click after `restore`. Now the waiting
  click is dropped and the click loop awaited before the restore; «ОК» awaits it too, so the tile
  clicked last is shown before the application ends.
- **A double click sent `set` twice.** It goes through `AppModel.activateTile`, which waits for
  the first click's `set`.
- **«Отписаться» deleted the copy under a wallpaper the display still showed** (the agent refused
  `stop`), and the regular look deleted it when he had shown it again. Both are closed: see the
  README, "No copy goes under a wallpaper that plays". The shield in `clientSync` changes the
  row's state for the length of one `syncClient` call and restores it; if the process ended
  between the two writes the row would read `subscribed` (the unsubscribing forgotten, nothing
  deleted).
- **The snapshot was never taken when the wallpapers answered late.** The first answering status
  takes it; «Отмена» has a sentence of its own for each reason it cannot restore.
- **Rule 8** was built nowhere: point 26 above.
- **Thumbnails** were never cancelled: point 25 above, `PictureRequests`.
- **Stale words**: «Файл → Получение обоев…» instead of a tab, «Установлено» instead of «Обои»,
  «Подписаться» instead of «В список загрузки» in the fallback pages, «запущены … перезапустит их»
  for «обои». A test reads `Strings.swift` for the stale names.
- **Small ones**: the heart leaves nothing behind (point 19); «Удалить…» says when the row was
  only partly taken back; «Подписаться» after «Отписаться» opens nothing; nothing is said about a
  copy that does not exist; a gated rating box shows off until the age question is answered; a
  page button during a typed search asks nothing; «Все» of «Метки» (point 13); no Escape on
  «Отмена».
- **Not changed, with the reason**: the build-manifest cache of SwiftPM (`tools/swift-test.sh` and
  `tools/build-app.sh` are not this package's; pass `--disable-build-manifest-caching` when a
  dependency gained a file).

## Review of 1.1.1, fixed

- High: «Отмена» or the panel's close button during «Steam закрывается…» came after `steam://exit`
  and left Steam closed and not started again, with a result that said Steam had not quit. Now
  points 6 and 7. Tests: `RowResetReviewTests.cancelAndTheCloseButtonDoNothingBeforeTheOffer…`,
  `cancelAfterTheOfferWatchesOn…`, `theCancelledTextSays…`; self-test steps of the review.
- High: Steam's «ЗАКРЫТЬ» of Wallpaper Engine (caused by `steam://exit`, sent through the launcher as
  `--quit-window`) ended the window during the restart. Now point 14. Tests:
  `aQuitDuringTheStatusBarRestartIsHeld…`, `aQuitDuringThePanelsRestartWaitsForThePanel`,
  `aReopenWithdrawsTheHeldQuit`; a self-test step through `AppDelegate.mayEndNow`.
- Medium: the panel as a sheet queued unseen behind «Настройки» or a question. Now point 6
  (`RowResetPresenter.place(…, otherSheet:)`, `wanted` reads `attachedSheet`); a self-test step checks
  the placement. Not seen on the screen (sheets are never shown in tests).
- Low: later events swallowed by an open panel: point 15; test `aLaterResetReplacesAFinishedPanel…`.
- Low: wording: the unloaded service is no longer said to be «остановлена»; the result says
  «(изменение N)», not «(запись Steam N)». Test `theReviewedWordsOfTheResultAndTheUninstallSheet`.
- LibraryKit's review: `SteamContentLog.appsRunningOrUpdating(steamRoot:)` now reads the whole log up
  to 16 MiB; the call is unchanged, the README says so.

## What is proven, and how

- `tools/swift-test.sh Packages/DriftglassApp`: 468 tests in 120 suites (446 before the review,
  404 before the round). `RoundOneTests.swift` 42 tests in 10 suites, `ReviewElevenTests.swift` 22
  tests in 6 suites. Changed: the fake agent (`snapshot`, `steam-row`, a `set` that can be held),
  `LibraryWorld` (a Steam client that "runs" by a flag, a catalogue transport), the literal words
  of older test files (the name, «агент», the sheet «Получение обоев»).
- `DRIFTGLASS_SELFTEST_ONLY=round-1`: 56 steps, 15 pictures, exit 0 (53 before the review; new:
  one `set` for a double click, rule 8 against the stand-in, the pills, the first look that leaves
  the copy alone). The other stand-in parts were run again after the review; their numbers are in
  the stage report.
- The pictures of the round-1 run were looked at (invented content only): the grid with marks, ring
  and details, «Настройки», «Мониторы» with the display rows, the status bar with «Перезапустить
  Steam».

## Not run here

- The whole self-test (it needs the bundle's agent; `tools/build-app.sh` is not run in this
  stage). Its older steps were changed by hand where the window changed: the empty library (it
  opens on «Установлено»; «Получение обоев» is a sheet), the tab count, the steps of the web view
  (now the fallback: the bar subscribes instead of adding to the download list), pictures of the
  sheet, the unseen «Применить». The steps of round 1 run inside it after increment 7's.
- The real agent's `snapshot` and `steam-row` (only the fake and the stand-in, written against the
  contract and the agent's README).
- `driftglass-steamrow` as a process (the model was given a scripted helper; the arguments are
  tested, the run is not).
- Anything against the real Steam folder, the real Steam client or the network.
- The window on screen: sheets, the date field of the age question, the About panel, real clicks
  and keys (the handlers they call are what the tests call).

# DriftglassApp: notes of increment 9 (2026-11-29)

The window side of «Перенести с Windows…», the batches, the plan per item, the two Steam pages,
version 0.9.0. Coded against the LibraryKit report of the same increment, then adapted to LibraryKit's
fix stage (see the review below); LibraryKit was not changed from here.

## Where this differs from the contract, or reads it

- **Switches for what to bring are parts, not kinds.** LibraryKit's `windowsImport` takes paths and no
  options for kinds (playlists, settings, presets, base, items). The nearest thing that works: one switch
  per recognised leaf place of the scan (Wallpaper Engine's folder, a folder of Workshop items, a single
  item folder, the Workshop manifest, a lone `config.json`), and the transfer is given the paths of the
  parts left on (the chosen paths themselves while every part is on). `config.json` inside Wallpaper
  Engine's folder cannot be left out apart from that folder's own projects. Every switch scans again, so
  what is shown is what is done. Walk notes of containers (for example a `userdata` folder named
  private) disappear from the shown scan while a part is off.
- **«Поставить, как было на Windows».** Monitor N of Windows (its `location`) goes to the N-th display
  of this Mac, ordered main display first, then by `frame.x`. Windows layout 1 → `span`, 2 → `clone`,
  0 or none → `separate` (layout sent only with several displays and the capability `layout`; the
  meanings of 1 and 2 are unconfirmed in the research). A monitor's playlist is preferred to its
  wallpaper when the agent has `playlist` and the playlist has a wallpaper that is here. Success is
  judged from the displays the agent reports afterwards, because a playlist with a missing wallpaper
  gives a warning message that is no failure.
- **When the log is read after a copy.** At the regular look of the window (every 20 s) and on
  `.checkConsoleBatch`; a copied line is waited for 30 minutes. A line of one command is not waited
  for (LibraryKit calls it inconclusive).
- **Which ids go into the next line.** Those the log shows as requested, downloading or downloaded
  (not yet imported) within the last 24 hours are left out; a failed one comes again in plan order.
  Only rows that fit above the floor (size known) are taken, as for «Скопировать команды».
- **The plan per item** is shown for the last 24 hours of the log (`AppModel.progressWindowSeconds`).
- The wanted list `windows` is named «подписки с Windows» everywhere.
- Text that changed: step 1 of «Получение обоев» no longer says the console is the only thing the app
  asks of Steam (the two pages and «Отписаться в Steam…» are named), and the plan note explains batches.

## The review of increment 9 (fixed 2026-11-29)

LibraryKit changed after this side was written (its fix stage): a line whose first k commands ran
stores `batches` with a line limit k, two trial lines with no request after 10 minutes store `single`
with nothing seen, repeated ids count once. The review found the window's words not following that.

- **High, fixed:** `Text.batchFound` and `Text.calibrationLine` always said «все N команды … до 50» and,
  for `single`, «дошла только первая». They are now made from the check: `seen.count` of
  `workshopIDs.count`, `calibration.commandsPerLine` for «до N команд», a sentence for a cut line, and
  one for `single` with nothing seen (names «Сбросить» for trial lines that were never pasted). Tests:
  a trial line of 3 with only 2 requested (limit 2, the next copy 2 commands), two timed-out trials
  (a test clock in `LibraryWorld` moves time on), and the wording from decoded checks.
- **Medium, fixed:** every 20 s tick during a long transfer queued one `reloadDownloadState` (and
  `checkPendingBatch`) behind it. `steamLook` now says whether it ran; `steamWatch` does the two only
  after a look that ran, so at most one look waits for the library, as before increment 9. Test: the
  transfer held at its free-space reading, the first tick waits, three later ticks end within 3 s.
- **Low, fixed:** Russian numbers agree (`Text.plural`: «из 21 команды», «из 22 команд»; «все N
  команды» is gone). The `unsupported` notes of a wallpaper out of place (path ends in the subject)
  and of a playlist cut at 5000 items (subject is a playlist of the scan) have their own reasons; the
  first names the remedy. The sheet sorts warnings first and names every note: 40 lines, then one line
  per reason with the count and the names in its detail (up to 250, LibraryKit keeps at most 200 per
  code). Notes about a bare library key, `<key>:<preset>` and `<key>.<property>` show the wallpaper's
  title (titles by reference, library key, Workshop id and the result's copied keys).

## Review of 1.1.1, fixed

- High: «Отмена» or the panel's close button during «Steam закрывается…» came after `steam://exit`
  and left Steam closed and not started again, with a result that said Steam had not quit. Now
  points 6 and 7. Tests: `RowResetReviewTests.cancelAndTheCloseButtonDoNothingBeforeTheOffer…`,
  `cancelAfterTheOfferWatchesOn…`, `theCancelledTextSays…`; self-test steps of the review.
- High: Steam's «ЗАКРЫТЬ» of Wallpaper Engine (caused by `steam://exit`, sent through the launcher as
  `--quit-window`) ended the window during the restart. Now point 14. Tests:
  `aQuitDuringTheStatusBarRestartIsHeld…`, `aQuitDuringThePanelsRestartWaitsForThePanel`,
  `aReopenWithdrawsTheHeldQuit`; a self-test step through `AppDelegate.mayEndNow`.
- Medium: the panel as a sheet queued unseen behind «Настройки» or a question. Now point 6
  (`RowResetPresenter.place(…, otherSheet:)`, `wanted` reads `attachedSheet`); a self-test step checks
  the placement. Not seen on the screen (sheets are never shown in tests).
- Low: later events swallowed by an open panel: point 15; test `aLaterResetReplacesAFinishedPanel…`.
- Low: wording: the unloaded service is no longer said to be «остановлена»; the result says
  «(изменение N)», not «(запись Steam N)». Test `theReviewedWordsOfTheResultAndTheUninstallSheet`.
- LibraryKit's review: `SteamContentLog.appsRunningOrUpdating(steamRoot:)` now reads the whole log up
  to 16 MiB; the call is unchanged, the README says so.

## What is proven, and how

- `tools/swift-test.sh Packages/DriftglassApp`: 404 tests after the review (8 new in
  `IncrementNineReviewTests.swift`); before it 396 (21 new in `IncrementNineTests.swift`): the scan
  copies nothing and its Russian lines; the switches; the transfer (copies, list, playlist, settings,
  progress steps, nothing sent to the agent, a second run adds nothing); «Остановить» with the
  free-space reading held, and a quit held meanwhile; «Поставить…» only on the click (playlist with
  `playlist`, wallpaper without); nothing found; `WindowsSelectionPlan` for one, two and three displays,
  clone/span, an agent without `layout`; the trial batch → batches, first only → single, requests before
  the copy decide nothing, nothing to copy; the plan per item from a hand-written log; the two Steam
  addresses exactly; Russian words for every note code, item plan and progress state.
- `DRIFTGLASS_SELFTEST_ONLY=increment-9` of the debug build: 22 of 22, pictures in
  `content/reports/app9/selftest-9` (git-ignored).

- After the review: `DRIFTGLASS_AUDIO_HELPER=required tools/with-build-lock.sh tools/build-app.sh
  --selftest` built 0.9.0 (build 202611291700, 54708 KiB, local identity, no `Contents/Frameworks`,
  the bundled hosts drawing what the hosts as built draw) and its self-test passed 467 of 467, the
  increment 9 steps among them. `tools/package.sh`: `build/Driftglass-0.9.0.dmg`, 20,867,826 bytes,
  signed, verified, attached read-only, cdhash equal, detached. `tools/real-pass.sh --app` of that
  bundle: 17 scenes on `wm` at about 30 frames per second with the picture `ok`, both web pages loaded,
  the Windows program refused as before. The transfer through `driftglass-library` (LibraryKit's
  debug build; the bundle carries no library tool) on a synthetic tree into a throw-away library:
  scan, import (3 copied, list `windows` 3 with 2 present, playlist made, settings of 1), import again
  (nothing copied, nothing added). Logs in `content/reports/app9-fix/` (git-ignored).

## Not run here

- The bundle's whole self-test was not run in the first stage of increment 9 (see above for after the
  review).
- No real Windows copy of the owner; no real Steam console line; the open panel and the sheet were never
  shown on screen (the self-test builds them off screen and calls `windowsChosen`).
- A line of 50 commands in the real console (length limits of its input are unknown).

# DriftglassApp: notes of increment 8 (2026-11-29)

The README ("Increment 8") says what «Удалить Driftglass…» and `tools/package.sh` do; this part says
where they read the contract in a way of their own, and what is not proven yet. The notes of
increment 7 follow below.

## Where this differs from the contract, or reads it

- **Web storage is not in the support folder.** The contract lists it among "the run-time files of
  the support folder". WebKit keeps the agent's persistent stores under
  `~/Library/WebKit/driftglass-agent/WebsiteDataStore/<identifier>/`, outside it (agent README); only
  their index (`cache/web/stores.json`) is inside. So the application does not remove them itself:
  it runs the agent's own remover (`<agent program of the job> --remove-web-data --runtime-dir
  <support folder>`) after the job is unloaded and before the folder is emptied (the index must
  still be there). A failing remover stops the removal before any file goes. Without an agent
  program (a debug run) the removal goes on only when the index lists no store. The sheet shows the
  number of stores, not their size (the folder of `driftglass-agent` holds the stores of every
  run-time directory together); the size of that whole folder is named under «Останется».
- **What "the run-time files" are.** The entries at the top of the support folder whose names the
  application or the agent gives (from `AppPaths`, which now also names the agent's files): sockets
  and locks, logs with their rotated `.1`, the agent's state with its `.<name>.<pid>.tmp` files,
  `cache/`, `storage/`, `audio/`, `hosts/`, and with a moved folder its `LaunchAgents/`. An entry with
  any other name is not Driftglass's: it stays, the sheet names it under «Останется», and the folder
  stays with it (review, 2026-11-29: the first version removed every entry but `library/`, so a
  `DRIFTGLASS_RUNTIME_DIR` pointing at a folder of the owner's would have emptied it). A folder moved
  with `DRIFTGLASS_RUNTIME_DIR` must also show a trace of an agent, and no support folder may lie
  directly in the home folder or in `~/Library`.
- **The support folder itself** goes when nothing is left in it: with the library switch on, or
  when there is no library, and no entry that is not Driftglass's.
- **A support folder that is a symbolic link** (moved to another disk) is refused before anything is
  done: the removal never follows a link, and doing half of it (job gone, files left) would be worse.
- **An application that cannot go to the Trash from where it runs** (a read-only volume: the mounted
  image; or translocated by macOS) refuses the removal before anything is done; the sheet says that
  the copy in /Applications is a separate application.
- **Files outside the support folder** that macOS and WebKit keep for Driftglass (preferences with
  the window's frame, saved state, caches, `HTTPStorages`, the WebKit folders of the window and of
  the agent) are not removed: they are not run-time files of the support folder, and the WebKit
  folder of `driftglass-agent` is shared by every run-time directory's agent. The sheet names each
  one that exists, with its size, under «Останется».
- **An agent started by hand** (it answers on the socket although launchd has no job) is asked to
  `quit`; if it still answers after 10 s nothing more is done. The audio helper (its process id from
  the agent's status) is waited for up to 10 s; one that is still running is named in the result.
  Then no process may hold `agent.lock` (tried with `flock(LOCK_EX | LOCK_NB)`, never created or
  written): an agent that holds it without answering stops the removal as well.
- **The remover's answer.** Status 0 is not enough: `driftglass-agent --remove-web-data` also ends
  with 0 when another agent holds the lock (it then removes nothing) and when SIGTERM arrives before
  its loop has taken the signal over. The application requires status 0, no end at the runner's time
  limit (`CommandResult.timedOut`, 180 s for the remover), and the last line `<removed> of
  <recorded> web data store(s) removed` with equal numbers. The agent itself was not changed (only its
  version string is ours to edit).
- **A quit during the removal** (the menu, closing the window, a signal, a logout) is held until the
  removal has ended, every request, not only the first; the application then quits. The launch log
  is not written from the start of the removal of the application's own folder.
- **A bundle that is not Driftglass** (Info.plist not naming `local.driftglass.app`, not a real
  `*.app` folder, a symbolic link) refuses the whole removal before anything happens. A program that
  does not run from a bundle (a debug build) moves nothing to the Trash, and the sheet says so.
- **The order and the stops.** Each step that fails stops everything after it, so the application is
  still there to try again: the job, an agent that will not quit, the remover, an entry that cannot
  be removed, something that appears in the folder again. A Trash that refuses comes last: the files
  are gone, and the message says to drag the application to the Trash by hand.
- **The confirmation** is one question («Удалить Driftglass?») naming the parts that go, with the
  size of the job's and run-time files together, the library with its size when its switch is on,
  and the application's path. It is asked on the sheet (an alert sheet on the sheet).
- **After the removal of its own folder** no model action and no regular look runs any more, the
  2 s timer stops and the launch log is not written (a line would make `launch.log` anew in a folder
  that was just emptied); then the application quits through `NSApp.terminate`. A removal against
  another folder (the self-test's worlds) changes none of this.
- **The menu entry** stands in the application menu between «Диагностика запуска» and «Скрыть
  Driftglass», as the contract says ("In the application menu").
- **Sizes** are the sum of the files' own sizes (links not followed, no other volume). Files the
  library imported as APFS clones (the base installation is cloned from Steam's folder) share their
  blocks with the original, so removing them frees less space than the size the sheet shows.
- **`tools/package.sh`** takes the version from the bundle's Info.plist (the bundle takes it from
  `Support.swift`), signs the image with identifier `Driftglass-<version>` and `--timestamp=none` (no
  network), refuses a bundle with any file of a kind `tools/build-app.sh` does not put in (an
  allow-list: no extension, `plist`, `icns`, `txt`, `md`, `json` but `project.json` and `scene.json`,
  licence texts), checks besides the contract that
  the image holds exactly three entries and that the application's cdhash in it is the source's,
  and runs under the build lock because it signs. The volume's file system is what `hdiutil create
  -srcfolder` chooses on macOS 26.5.2: APFS.

## Review of 1.1.1, fixed

- High: «Отмена» or the panel's close button during «Steam закрывается…» came after `steam://exit`
  and left Steam closed and not started again, with a result that said Steam had not quit. Now
  points 6 and 7. Tests: `RowResetReviewTests.cancelAndTheCloseButtonDoNothingBeforeTheOffer…`,
  `cancelAfterTheOfferWatchesOn…`, `theCancelledTextSays…`; self-test steps of the review.
- High: Steam's «ЗАКРЫТЬ» of Wallpaper Engine (caused by `steam://exit`, sent through the launcher as
  `--quit-window`) ended the window during the restart. Now point 14. Tests:
  `aQuitDuringTheStatusBarRestartIsHeld…`, `aQuitDuringThePanelsRestartWaitsForThePanel`,
  `aReopenWithdrawsTheHeldQuit`; a self-test step through `AppDelegate.mayEndNow`.
- Medium: the panel as a sheet queued unseen behind «Настройки» or a question. Now point 6
  (`RowResetPresenter.place(…, otherSheet:)`, `wanted` reads `attachedSheet`); a self-test step checks
  the placement. Not seen on the screen (sheets are never shown in tests).
- Low: later events swallowed by an open panel: point 15; test `aLaterResetReplacesAFinishedPanel…`.
- Low: wording: the unloaded service is no longer said to be «остановлена»; the result says
  «(изменение N)», not «(запись Steam N)». Test `theReviewedWordsOfTheResultAndTheUninstallSheet`.
- LibraryKit's review: `SteamContentLog.appsRunningOrUpdating(steamRoot:)` now reads the whole log up
  to 16 MiB; the call is unchanged, the README says so.

## What is proven, and how

- Unit tests: `IncrementEightTests.swift`, 28 tests in 6 suites, and `IncrementEightReviewTests.swift`,
  14 tests in 3 suites (see the README); the whole package 375 tests, all passing (2026-11-29, after
  the review's fixes).
- `tools/package.sh` after the review: wrong arguments exit 64 before the lock; with
  `DRIFTGLASS_PACKAGE_TEST_FAULT=term-during-attach` on a stand-in bundle the script ended with 130,
  its trace showed the SIGTERM sent while `hdiutil attach` ran and `hdiutil detach` in the clean-up,
  and nothing was attached afterwards (before the fix the same run left the image attached and its
  file deleted); a stand-in with `index.html`, `preview.jpg` and `clip.mov` is refused.
- The bundle stage (2026-11-29, after the review): `DRIFTGLASS_AUDIO_HELPER=required
  tools/with-build-lock.sh tools/build-app.sh --selftest` built 0.8.0 and its self-test passed 450 of
  450, world `ua` with a real launchd job running the bundled agent included (the agent answered with
  hidden windows, was unloaded and ended, its lock was free, and exactly `library` and the foreign
  file were left). `tools/package.sh` on that bundle: `build/Driftglass-0.8.0.dmg`, 20,403,491 bytes,
  13 s, signed by «Driftglass Local Signing»; checked again by hand (hdiutil verify, the image's
  signature, attached without Finder: three entries, APFS volume «Driftglass 0.8.0», mounted
  read-only even without `-readonly`, the application's signature valid, all three programs 0.8.0).
  `tools/real-pass.sh --app build/Driftglass.app`: 17 scenes on `wm` at 29.8 to 30.2 frames per second
  with the picture `ok`, both web pages loaded, the Windows program refused.
- Self-test, `DRIFTGLASS_SELFTEST_ONLY=uninstall` with the debug build: 38 passed, 0 failed, 0 skipped (40 of 40 after the review, which added a check per world that the sheet fits the screen; `content/reports/inc8-app-fix/uninstall-only/`);
  five pictures of the sheet (before, with the library switch on, after) in
  `content/reports/inc8-app/uninstall-only/`, looked at. Both worlds used the launchd stand-in.
- `tools/package.sh` on a stand-in bundle made in a scratch folder under `$TMPDIR` (Info.plist of
  Driftglass 0.8.0, a shell script as the main program, `/usr/bin/true` as the "agent", signed ad
  hoc): image of 28 KB made in 8 s, signed with the local identity (`Authority=Driftglass Local
  Signing`, identifier `Driftglass-0.8.0`), every check passed; attached again by hand read-only
  without Finder: volume «Driftglass 0.8.0» (APFS), the three entries, the instructions readable in
  UTF-8, the application's signature valid; the keychain search list afterwards only the login
  keychain. Refused with status 1 and nothing written: another identifier, a broken signature, a
  `project.json` inside the bundle; wrong arguments 64.

## Not run here

- **The real Trash.** `NSWorkspace.recycle` is called by no test: nothing may land in the owner's
  Trash. Every test and the self-test use a Trash folder of their own.
- **The agent's real remover of web storage** is run by no test of this package (it would also
  remove the empty WebKit folders of every `driftglass-agent` process, which are shared with the
  owner's agent); it is the agent's own tested code. The command line the application builds is
  checked.
- **The agent's remover against real stores**: the bundle's self-test (world `ua`, real launchd job,
  bundled agent) uses the recorded remover too; the answer it checks is the agent's documented last line.
- The sheet on screen (only off-screen pictures) and the removal of the owner's real folder, job and
  `/Applications/Driftglass.app` (never, by rule).

# DriftglassApp: notes of increment 7 (2026-11-29)

The README ("Increment 7") says what the two sheets do; this part says where the window reads the
contract in a way of its own, and what is not proven yet. The notes of increment 6 follow below.

## Where this differs from the contract, or reads it

- **The toolbar.** The window has no `NSToolbar`; its top row (agent line, «Запустить агент»,
  «Остановить агент», «Правила…») is where the buttons of the Windows version's toolbar are, so
  «Мониторы» and «Заставка» stand there, before «Правила…». The menu «Обои» has both as well.
- **The coordinates of `frame`.** The contract says "global points" without the direction of y.
  The window reads them as AppKit's (`NSScreen.frame`: origin at the lower-left corner of the main
  display, y upward). The agent of this round confirmed it reports exactly that (its report,
  "deviations": frame direction). The unit test `oneAboveIsDrawnAbove` and the self-test
  arrangement «one display above the other» pin the window's reading.
- **«Заставка» without the capability.** The buttons and the menu entries stay; the sheet then
  shows the reason in place of every control (the controls are absent, as the contract asks). The
  same for the layouts of «Мониторы»; the arrangement, the choice of a display and «Применить» stay
  in «Мониторы» with any agent, because `set` and `set-playlist` for one display are older than
  this increment.
- **«Мониторы» in `clone` and `span`.** A display can still be chosen and «Применить» sends the
  request for it; the agent gives it to every display (contract), and a line under the button says
  so. The layout radio buttons show what the agent reports, never only what was clicked.
- **What the pop-ups offer.** Every wallpaper of the library that is here and is no program for
  Windows (`wallpaperChoices`, read with its own filter while a sheet is open), so «Применить» of
  «Мониторы» works for a wallpaper the grid's search hides (`apply` now also finds it there).
- **The screensaver's wallpaper** is sent as `set` carries it (the owner's sound, property values,
  network permission of a page, options and engine as far as the agent takes them), not a bare
  path: the contract names those fields for `source`.
- **Minutes out of range** are refused by the window in words and not sent (the agent would answer
  `bad-request`). The agent also takes `<name>: null` (back to the default); the window does not
  use it.
- **«Показать сейчас» while it shows** is disabled with the reason; the window offers no «stop»
  (whoever sees the screensaver cannot reach the window under it).
- **The agent's new code** `screensaver-blocked` (not in the contract, in the agent's work of this
  round) and the pause reason `screensaver` are put into Russian.
- **Following the agent as built, not only the contract.** `blockedBy` `battery` stands for both
  power rules in the agent (its deviation); the window names the rule from the displays' pause
  reasons (`battery` or `low-power`), and when no display says (none shows a wallpaper) it names
  both as possible. `no-wallpaper` also means "the chosen wallpaper's folder is gone" in the agent;
  the window says that for a chosen wallpaper. The agent's fields beyond the contract that the
  window reads: `waitsForInput` (an end that was not input: it waits for the next input before it
  counts again; the state line says so instead of a bare «включена») and `mediaHeldBy` (the
  programs behind `media`; on this Mac a `caffeinate` started from a shell holds the assertion, and
  the state line names it so that the owner is not told a video plays when none does). «Показать
  сейчас» is disabled for the four `blockedBy` values the agent refuses a start for
  (`ScreensaverBlock.blocksRequest`). The agent's `renderer.notes` line about web pages in `span`
  is shown in Russian. Not read: the agent's other extra fields (`starting`, `startedBy`, `endedBy`,
  `shows`, `level`, `windows`, `error`, …); `spanPart`, `state.span`, `displayChanges`.
- **Sheet sizes** follow their content (`fit()` after every redraw), within 300 to 900 points for
  «Мониторы» and 140 to 900 for «Заставка»; the drawing of the arrangement is 170 to 300 points
  tall after the arrangement's proportions. The rectangles still show no preview of the wallpaper
  (the Windows version does): left for a later round.

## The review of increment 7 (fixed 2026-11-29)

- **«Через» lost what was typed** when the owner pressed Return or clicked «Готово»: Return is
  «Готово»'s key equivalent and reaches it before the field editor; a click on a button does not
  take the focus from the field; and the editor stayed attached after the sheet ended, so the field
  kept the unsent text when the sheet opened again. Now `closeScreensaver` ends the editing first
  (`commitEditing`: `makeFirstResponder(nil)`, the field sends its action on end of editing), the
  same text is sent once (`minutesToSend`, reset when the text changes), the stepper drops a text
  being typed, and `showScreensaver` drops an editing left behind (`prepareToShow`). Regression
  test: the self-test step `minutesTypedSteps` (a real field editor in the sheet's window, which is
  never put on screen; Return handed to the window's `performKeyEquivalent`). With the call to
  `commitEditing` taken out it fails three times (sent [] instead of [15] and [15, 7]); with it, it
  passes. A unit test holds `minutesToSend`.
- **`battery` and `no-wallpaper` worded wrongly** (Low Power Mode called the battery; a gone
  wallpaper of the screensaver called «Текущие обои»): see above; unit and self-test steps.
- **Zero displays called one** (`count <= 1`): now `== 1`; unit test.
- **«Заставка включена.» where it would not start**, and «Показать сейчас» offered where the agent
  refuses: `waitsForInput`, the unknown state and the disabled button; unit and self-test steps.
- **Fixed sheet sizes and the small drawing**: sheets fit their content, the drawing's height
  follows the arrangement, names show in narrower rectangles, and a legend names every number.
  The wallpaper previews inside the rectangles were not added.
- **Stale evidence**: the real-library look was run again after the last change; its pictures are
  in `content/reports/app7-fix/real-library/` (git-ignored).

## Review of 1.1.1, fixed

- High: «Отмена» or the panel's close button during «Steam закрывается…» came after `steam://exit`
  and left Steam closed and not started again, with a result that said Steam had not quit. Now
  points 6 and 7. Tests: `RowResetReviewTests.cancelAndTheCloseButtonDoNothingBeforeTheOffer…`,
  `cancelAfterTheOfferWatchesOn…`, `theCancelledTextSays…`; self-test steps of the review.
- High: Steam's «ЗАКРЫТЬ» of Wallpaper Engine (caused by `steam://exit`, sent through the launcher as
  `--quit-window`) ended the window during the restart. Now point 14. Tests:
  `aQuitDuringTheStatusBarRestartIsHeld…`, `aQuitDuringThePanelsRestartWaitsForThePanel`,
  `aReopenWithdrawsTheHeldQuit`; a self-test step through `AppDelegate.mayEndNow`.
- Medium: the panel as a sheet queued unseen behind «Настройки» or a question. Now point 6
  (`RowResetPresenter.place(…, otherSheet:)`, `wanted` reads `attachedSheet`); a self-test step checks
  the placement. Not seen on the screen (sheets are never shown in tests).
- Low: later events swallowed by an open panel: point 15; test `aLaterResetReplacesAFinishedPanel…`.
- Low: wording: the unloaded service is no longer said to be «остановлена»; the result says
  «(изменение N)», not «(запись Steam N)». Test `theReviewedWordsOfTheResultAndTheUninstallSheet`.
- LibraryKit's review: `SteamContentLog.appsRunningOrUpdating(steamRoot:)` now reads the whole log up
  to 16 MiB; the call is unchanged, the README says so.

## What is proven, and how

- Unit tests: `IncrementSevenTests.swift` (26 tests in 5 suites): reading the new fields, what is
  left out when it cannot be read, the request lines and their waits, the drawing to scale for one
  display, two side by side, one above, one to the left with negative coordinates, three of
  different sizes, a row without frames, a point finding its display; the state in words for every
  reason; the model against the fake agent with and without `layout`, `screensaver` and an agent.
  `ReviewSevenTests.swift` (13 tests in 4 suites) holds the review's findings.
- Self-test against the stand-in (`DRIFTGLASS_SELFTEST_ONLY=increment-7`, debug build): 43 passed,
  0 failed; 14 pictures in `content/reports/app7-fix/increment-7/` (git-ignored), looked at.
  The steps of increment 6 (32 passed) and the look at the real library (47 passed, with both
  sheets) run again after the fixes (`content/reports/app7-fix/`).
- Not run here: the whole self-test (it starts an agent under launchd, which makes macOS show the
  owner a notice; the bundle's self-test of the next stage runs it, with `incrementSevenBundled`
  against the agent of this round), the sheets on screen (only off-screen pictures), and anything
  of the real agent's displays and screensaver.

# DriftglassApp: notes of increment 6 (2026-11-28)

Decisions taken where the contract left a choice, and what differs from its text. The README
("Increment 6") says what the window does; this file says why, and what is not proven yet.

## Where this differs from the contract

- **Which agent knows the eight new options.** The contract extends the capability `options`
  without a name of its own. The window takes a name as known when a wallpaper the agent shows
  reports it in `options` or `optionSupport` (the contract has every name there), and, while no
  shown wallpaper could tell, when the agent lists `audio` (the capability of the same contract).
  An agent that lists `audio` but not the options (none was released; the first stage of this
  round's agent was one) would be sent names it does not know when nothing shows: it refuses the
  `set` with `bad-request` "unknown option", and the window sends it once more with the six old
  names alone (review of increment 6, finding 1). The reviewer suggested dropping the `audio`
  fallback; that would leave a saved colour setting out of every `set` made while nothing shows on
  the real agent of this round, which takes them, so the fallback stays and the retry catches the
  other case.
- **The rate for an agent of before.** The contract widened `rate` to 0.1; agents of increment 4
  and 5 take 0.25 to 4. An agent that does not report the eight new names gets at least 0.25, the
  slider starts at 25 % for it, and a lower rate is refused in the window.
- **«Цвет полей»** stays visible (disabled, with its reason) while the scaling shows no bars, as
  in increment 4. It is not an option of the Windows version; an absent row would hide that it
  exists. Every option whose renderer reports `none` is absent.
- **The three «Сбросить».** «Ваши пресеты» resets properties and options together, after a question
  that names what will be lost (the Windows panel has OK and Отмена; here the question takes their
  place). The «Сбросить» of «Свойства» resets the properties and the options shown under that
  heading; the one of «Звук и воспроизведение» the loudness and the frame-rate limit (review of
  increment 6, finding 2: before, the second reset the options of the first section too).
- **The author** is shown as the public Steam id the keyless Web API returns («Автор: профиль Steam
  7656…»). Its name is not available without a key or reading a page; the button «Другие работы
  автора» shows his page in the tab, where the name stands.
- **«Пресеты Мастерской»** searches the Workshop listing of 431960 with the tag `Preset` and the
  wallpaper's title. Wallpaper Engine's own count («Просмотр (29) пресетов») follows the dependency
  of a preset, which the public listing cannot filter by; the search is the nearest thing.
- **«Применить ко всем обоям»** also applies the copied options at once on displays that show a
  wallpaper on its own (with the names their agent takes), besides saving them for every
  wallpaper; playlists are handed over again.
- **The content rating in Russian** for Questionable and Mature («Сомнительное содержание», «18+ (для
  взрослых)») is our wording; only «0+ (для всех возрастов)» is seen in the owner's pictures.
- **The rate** is offered as 10 to 200 % (Wallpaper Engine's range) though the contract's range is
  0.1 to 4: a rate above 2 saved earlier (or set with `driftglassctl`) is shown at the end of the
  slider and kept until changed.
- **The audio-permission reply**: the contract says the agent returns the outcome in its reply
  without naming the field. The window reads a top-level `permission` (one of the four words) and
  otherwise the permission of the status in the reply (the agent of this round answers with the
  latter). «Запросить разрешение» is disabled while its request is out and while the permission is
  denied (macOS asks nothing then; «Открыть Системные настройки» is the way).
- **The bundle's self-test checks the audio helper** in Swift (`AudioHelperCheck`, Security
  framework), besides `tools/app-audio-helper.sh check` in the build; the certificate hash comes
  from `build-app.sh` in `DRIFTGLASS_SELFTEST_CERTIFICATE`. Without it (a bundle run by hand), the
  helper must name the same certificate as the app when the app names one.
- **A preset for a wallpaper whose `project.json` cannot be read**: the contract skips and names
  what the wallpaper does not declare. Without a declaration, the agent's list of the wallpaper
  that shows decides; without that, no property value is loaded and they are named.
- **The live level** asks for a whole status every 0.25 s while capture runs (the contract names no
  lighter request); only the levels are drawn again.

## The review of increment 7 (fixed 2026-11-29)

- **«Через» lost what was typed** when the owner pressed Return or clicked «Готово»: Return is
  «Готово»'s key equivalent and reaches it before the field editor; a click on a button does not
  take the focus from the field; and the editor stayed attached after the sheet ended, so the field
  kept the unsent text when the sheet opened again. Now `closeScreensaver` ends the editing first
  (`commitEditing`: `makeFirstResponder(nil)`, the field sends its action on end of editing), the
  same text is sent once (`minutesToSend`, reset when the text changes), the stepper drops a text
  being typed, and `showScreensaver` drops an editing left behind (`prepareToShow`). Regression
  test: the self-test step `minutesTypedSteps` (a real field editor in the sheet's window, which is
  never put on screen; Return handed to the window's `performKeyEquivalent`). With the call to
  `commitEditing` taken out it fails three times (sent [] instead of [15] and [15, 7]); with it, it
  passes. A unit test holds `minutesToSend`.
- **`battery` and `no-wallpaper` worded wrongly** (Low Power Mode called the battery; a gone
  wallpaper of the screensaver called «Текущие обои»): see above; unit and self-test steps.
- **Zero displays called one** (`count <= 1`): now `== 1`; unit test.
- **«Заставка включена.» where it would not start**, and «Показать сейчас» offered where the agent
  refuses: `waitsForInput`, the unknown state and the disabled button; unit and self-test steps.
- **Fixed sheet sizes and the small drawing**: sheets fit their content, the drawing's height
  follows the arrangement, names show in narrower rectangles, and a legend names every number.
  The wallpaper previews inside the rectangles were not added.
- **Stale evidence**: the real-library look was run again after the last change; its pictures are
  in `content/reports/app7-fix/real-library/` (git-ignored).

## Review of 1.1.1, fixed

- High: «Отмена» or the panel's close button during «Steam закрывается…» came after `steam://exit`
  and left Steam closed and not started again, with a result that said Steam had not quit. Now
  points 6 and 7. Tests: `RowResetReviewTests.cancelAndTheCloseButtonDoNothingBeforeTheOffer…`,
  `cancelAfterTheOfferWatchesOn…`, `theCancelledTextSays…`; self-test steps of the review.
- High: Steam's «ЗАКРЫТЬ» of Wallpaper Engine (caused by `steam://exit`, sent through the launcher as
  `--quit-window`) ended the window during the restart. Now point 14. Tests:
  `aQuitDuringTheStatusBarRestartIsHeld…`, `aQuitDuringThePanelsRestartWaitsForThePanel`,
  `aReopenWithdrawsTheHeldQuit`; a self-test step through `AppDelegate.mayEndNow`.
- Medium: the panel as a sheet queued unseen behind «Настройки» or a question. Now point 6
  (`RowResetPresenter.place(…, otherSheet:)`, `wanted` reads `attachedSheet`); a self-test step checks
  the placement. Not seen on the screen (sheets are never shown in tests).
- Low: later events swallowed by an open panel: point 15; test `aLaterResetReplacesAFinishedPanel…`.
- Low: wording: the unloaded service is no longer said to be «остановлена»; the result says
  «(изменение N)», not «(запись Steam N)». Test `theReviewedWordsOfTheResultAndTheUninstallSheet`.
- LibraryKit's review: `SteamContentLog.appsRunningOrUpdating(steamRoot:)` now reads the whole log up
  to 16 MiB; the call is unchanged, the README says so.

## What is proven, and how

- Unit tests (`IncrementSixTests.swift`, 20 tests; `ReviewSixTests.swift`, 14 tests, one or more
  per finding of the review; and the increment 4 and 5 tests fitted to the new wording) with the
  fake agent of `AppModelTests.swift`, which is an increment 4 agent unless `increment6Options` is
  set (and then, as the real 0.5.0, refuses a rate below 0.25).
- The self-test steps against the stand-in (`DRIFTGLASS_SELFTEST_ONLY=increment-6`) and the look at
  the real library (`DRIFTGLASS_SELFTEST_ONLY=real-library`), both run with the debug build; the
  pictures are in `content/reports/app6-implement/` (git-ignored, they show the owner's content).
- The bundle: `DRIFTGLASS_AUDIO_HELPER=required tools/build-app.sh --selftest` on 2026-11-28 with
  the agent and hosts of this round's working tree, signed with the local identity: 370 passed, 0
  failed, 0 skipped (the helper step included). Two earlier runs that day found 9 and then 1
  failure, all in self-test steps that only the whole run reaches (questions answered by an
  earlier step's closures, «Цветовая схема» moved out of the property rows, the rules sheet's own
  audio switch, the new recorded opens); fixed in `SelfTest.swift`. `tools/real-pass.sh --audio
  tone:95+760+3000@-12` against that bundle: 17 scenes on wm at 29.8 to 30.1 fps with picture ok,
  both pages load, the program for Windows refused; Audiophile and Demon Core hear the tone
  (audioPeak 0.809), Corsair-o-Tron's listener gets it (level 0.809).
- The red «Сбросить» of «Ваши пресеты» is a red title: neither `contentTintColor` nor `bezelColor`
  showed on the small rounded button in the off-screen pictures.
- Not proven here: the real permission prompt and the real System Settings pane (opened by no
  test), real system sound (the helper is never started by any run of ours).

## Provenance

The readable name of a colour table and the rule for mouse parallax are Wallpaper Engine's
behaviour as the authors of the WallpaperMachine engine describe it
(`vendor/_checkouts/WallpaperMachine/docs/features/wallpaper-properties.md`, "Wallpaper Engine
options"); the code that applies them here (`ColourTables`, `SceneTraits`) was written anew, and
no code of that engine (GPL-3.0) is in this package.
