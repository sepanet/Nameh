# Collected requests for the next version (not started; build only when the owner says so)

1. Mac: the e-mail bars / toolbar cannot be edited (add, remove, reorder) – make it work from Settings.
2. Mac: crash when pressing "Details" in an e-mail. Cause found: a deleted+saved MailMessage is still drawn;
   its tags/lists trap ("backing data was detached ... without resolving attribute faults"). 9.2 guards rows and
   the open message; still to do: guard every view holding a message, test on branch symbolicate-88.
3. iPhone: time fields in medium/detailed report entry were empty – fixed in 9.2 build 91 (check with owner).
4. Floating bar for Reports and Tasks too, with buttons chosen in Settings (on/off, add/remove).
5. Reports: Start work / End work. Start opens the report form and starts a timer; several at once; End stamps the
   end and logs the entry. Live Activity on lock screen and Dynamic Island (started: Shared/, NamehLive/,
   Nameh/Services/ReportTimers.swift, project.yml target NamehLive).
6. Tasks: the finished list grows forever – recent ones plus older pages (like other apps); search in tasks and reports.
7. Mail: "Add to tasks" and "Add to report" buttons.
8. Settings › Reports: option "finished tasks go into reports" (on/off).
9. Settings › AI: AI on/off per section (mail, tasks, reports, calendar, notes).
10. Mac: the list turns blurred/greyed while scrolling (screenshot 2026-12-11).
11. Apple ITMS-90725: build with the iOS 27 SDK (Xcode 27) before April 2027 – select Xcode 27 in the workflows.
12. Settings › AI: language of e-mail summaries chosen separately from the app language (all app languages, e.g. English app with Persian summaries).
13. Microphone (dictation) in every text field: tasks (quick-add + full sheet, title and notes), reports (all fields),
    compose, notes, search, etc. – like the assistant chat. Settings: microphone on/off; if a language is not supported
    by iOS speech recognition (e.g. Persian), say so in Settings and fall back to AI transcription (explain that the AI
    option is for languages the iPhone itself does not support); if no AI API is configured, disable it with a short note.
14. Keyboard gets stuck: in New task (and Reports, check everywhere) tapping empty space does not dismiss the keyboard,
    the bottom tab bar is hidden and the only way out is restarting the app. Tap-outside / scroll / Done must dismiss it
    on every screen.
