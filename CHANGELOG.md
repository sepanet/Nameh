# Changelog

## 19.0
- Notes, pictures: a picture dragged into a note stays where it was dropped. A click shows its corners to pull it larger or smaller (always in proportion) and buttons for left, centre, right and delete. Size and position are saved with the note and look the same on iPhone, iPad and Mac.
- Notes, files (new): a PDF, a Word file or any other file becomes a small card with its name in the text and opens with a click, up to 20 MB each. Files are part of the note, so also of the backup and of iCloud.
- Mac: a note can be opened in a window of its own, with the button above it or a double click in the list, several at once. What is written in one window appears in the other.
- Mac: the picture button opens a Finder panel for pictures and the paperclip one for any file, in notes, e-mails, signatures and the assistant.
- Writing an e-mail: a picture dragged into the text is put there, other files are attached.
- Assistant: Copy and Read aloud (Stop while it speaks) stand under every message, your own and the answers.
- Fixed: a picture that came with a height only, such as a logo, could fill the whole page of an e-mail, in the original and in the readable view.
- Fixed: Cancel, Save and Delete in the template window of the notes close it on the Mac and leave the note open for writing. Windows of this kind run right to left in Persian.
- Fixed: the app could stop by itself when a connection was cut while it was in the background.
- Undo takes back a template or a change to a picture on its own, not the text written just before it.
- Removed: the photo library behind the picture button on the Mac (the Finder panel replaces it).

## 18.1
- Notes, pasting: text from elsewhere arrives plain and in the note's own font, size and line spacing. Its colour is the default one, so it is readable in light and dark. Links stay links; a picture on its own can still be pasted. The same goes for text dragged into a note. Black or white text in older notes becomes the default colour when the note is opened; other colours stay.
- Notes, templates (new): Normal text, Title, Heading, Quote and Important stand above the formatting bar. A tap gives the paragraph that look; hold a template (Mac: right-click) to change its font, size, colour, line spacing, direction and alignment. Own templates can be added there or in Settings › Notes. A changed template counts for what is written from then on. Templates are part of the backup and of iCloud.
- Mac: left-to-right, right-to-left and the three alignments are buttons of their own in the formatting bar (notes, e-mails and signatures). Another click on an active one goes back to automatic.
- Mac: in right-to-left languages the scroll bar of the mail list and of the mailboxes stands on the left, away from the pictures of the senders.
- Mac and iPad: e-mails made for a narrow column use the width of the window: text up to about 1000 points, newsletters with pictures up to a quarter larger, both centred. "Original view" shows the sender's layout. The iPhone is unchanged.
- Removed: the formatting of pasted text in notes, and the alignment menu in the Mac's formatting bar (the buttons replace it).

## 18.0
- Mail: a double tap on Mail (Mac: a double click) goes through all inboxes, each account that is shown, and the new view Recent e-mails. It no longer opens the folders; the menu button does. The chosen view stays after the app was closed, and small beside the folder's name stands whose list it is.
- Recent e-mails (new): everything from today and, from the last ten days, what is still unread, flagged or tagged. How many days and which conditions count is set in Settings › Mail list › Recent e-mails (also attachments, notes and which accounts).
- Unsubscribe: beside the sender when an e-mail offers it. Nameh asks the sender's server, sends the e-mail the list expects, or opens the sender's page, and always asks first.
- E-mail view: the page behind the subject is tinted and the e-mail lies on it as a white card. The reading styles (Comfortable, Focus, Large print …) change in place instead of loading the e-mail again. Messages on the iPhone appear above the buttons at the bottom.
- Translation: the e-mail itself is translated first and shown while the earlier messages follow; several parts are asked for at the same time, with an AI, Azure and the other services.
- Reports: Point in time is a switch in each of the three entry views (Simple, Medium, Detailed); it removes the duration. Points are not counted as time; the statistics show how often and at what time.
- Calendar: the first day of the week can be chosen (Settings › Calendar and, on iPhone and iPad, the menu of the calendar). Automatic follows the language: Saturday in Persian.
- Language: after choosing another language every text of the app follows at once, without a restart (menus and questions that come from the system itself follow at the next start). The screens in the language before are closed for good; until now they could stay open under the new ones and also react to commands, and the tour's ring could stand around the wrong button.
- Read aloud: Azure works with the region in any spelling ("West Europe" made the app stop before) and says what is wrong with a key or region; the free Edge voice connects the way Microsoft expects now, and sentences without sound are skipped.
- Durations, percentages and file sizes are written in the language of the app (Persian: words instead of "h" and "m").
- The tour shows how to switch inboxes, that every item has a menu (hold it, or right-click on the Mac), and the ways to enter a report; Help describes everything new.
- Removed: Point in time as an entry view of its own, and the folders opening after a double tap on Mail.

## 17.2
- Speed: the mail list scrolls much more smoothly, also in folders with thousands of e-mails and while new mail arrives, and an e-mail opens much faster. Its text is worked out in the background, and the e-mails before and after it are made ready in advance.
- iCloud: changes from your other devices are fetched every three minutes, in the background. Before, each fetch started the next one about two seconds later, which made the app stop for a moment again and again.
- E-mails on the iPhone: wide e-mails (newsletters, orders) are laid out again for the small screen, in a normal text size, instead of being shrunk; the text size setting works for them too, and the page no longer moves sideways. New button "Original view" shows an e-mail as the sender made it, "Readable view" goes back. No empty space is left under short e-mails.
- Pictures that belong to the text of an e-mail are no longer listed as attachments. An e-mail's text and pictures also arrive when it is opened quickly on the iPhone.
- Notes: a note opens again after going back to the list, and the preview in the list shows Persian text correctly.
- Sent: a second folder for sent e-mails on the server (for example "Sent" and "Sent Messages") is shown together with Sent. If the server has no such folder, Nameh creates it. The list is refreshed right after sending.
- Removed: shrinking every wide e-mail to the width of the iPhone (now only the last resort, and never to an unreadable size), and opening the last note again each time the list of notes appears.

## 17.1
- iPhone and iPad: stop iCloud from immediately fetching again when a fetch finishes, reducing interruptions while scrolling.

## 17.0
- Notes keep still: a paragraph's direction is decided once, as in Word (the first by its first letter, each new one takes the one before it), and never flips while typing; the page is corrected only after a real jump. The title uses the note's font; line spacing is in the formatting bar; on iPhone the hide-keyboard button stays at the end of the bar (none on the Mac).
- Where you were: back in Notes the open note is open again with the cursor where it was; on the Mac the open e-mail is open again after visiting another module. A note changed on another device is reloaded when nothing was typed here meanwhile. iCloud sends changes at once and fetches every 30 seconds.
- E-mail view: Translate switches between the translation and the original; Just the point, Reading mode and the E-mail text divider are gone. On iPhone the subject sits above and the e-mail in a rounded card. HTML e-mails wider than the screen are shrunk to fit and narrow ones are centred. New in the ••• menu: Reload in standard view (from the server, shown as the sender made it).
- iPhone mail list: a search field at the top with the folders menu (folders slide in over four fifths of the screen) and a ••• menu; the folder name small below; quick filters while searching; a round button for a new e-mail. The filter keeps the quick conditions only.
- Mail: tapping Mail again goes through each visible account's inbox and then All Inboxes; the folder is remembered between launches. Mac: ↑ and ↓ move through the list.
- Reports: new entry kind Point in time (arriving, leaving), not counted in the totals; Reports opens on today; tags start as Work, Personal and Other, with a default tag in Settings › Reports; the analysis section is gone.
- Read aloud: the free Microsoft voice connects again; the speed sliders are Online services and Other languages; a speed button (0.75×–2×) on the reading bar; a step-by-step guide for Azure Speech.
- Microphone: Use AI for every language (also those the device knows) for better quality.
- Calendar on iPhone: the month opens on today with the day's events below.
- Assistant: new suggestion "Suggest tasks from today's e-mails from my colleagues".

## 16.0
- Help in every part of the app: ••• › Help (or the gear in Contacts, the View menu in Mail, the Model menu in the Assistant) opens a page about that part – what it does best and the small things that are easy to miss – in all five languages. Settings › Help lists every part; on the Mac the Help menu has them too.
- Text direction from the whole paragraph: a paragraph takes its direction from its first and last letters and, when they differ, from the script with clearly more letters. A Persian line that starts with an English name stays right to left – in the app's texts, in notes, in e-mails and their translations (an invisible direction mark, the e-mail's layout stays as it is), and in e-mails you send (each paragraph says its direction).
- Locked notes without a password: a locked note opens with Face ID, Touch ID or the code of the device (the Mac's password) and locks again when you leave it or the app. Its text is sealed with a key in the keychain, which iCloud Keychain carries to your other devices. Nothing of a locked note is shown while it is locked. Notes locked with the notes password of 15.0 ask for it once and then switch over.
- Dictation: a bar next to every microphone moves with your voice, and what you say is written into notes and e-mails while you speak. For languages the device does not recognise (Persian, for example) the speech goes in pieces, at each pause, to the best AI speech service you have a key for – OpenAI gpt-4o-transcribe, Groq Whisper large-v3 or now also Gemini – with the text so far as context; silence is never sent.
- Settings › Accounts: send new e-mails from a chosen account, or be asked each time (with more than one account). Replies still go out from the account the e-mail came to.
- Settings › Calendar (new): where accepted invitations go, or ask each time; accepting in an e-mail then asks which calendar.
- Mac folder list: Favourites at the top – All Inboxes and Flagged can be taken out (••• or a right click) and any folder put in (right click › Add to Favourites). Add account is no longer in the folder list (Settings › Accounts).
- Notes: the page no longer jumps to the top after Return, and keeps its place after every change. Settings › Notes has one Default font for every language (Automatic: the system font with Vazirmatn for Persian and Arabic letters).
- Previews in the app's language: Reading & accessibility, the notes style, the test voice and the dictionary test follow the language of the app.
- The top bar colour of the Mac moved to Settings › Themes; Blue is gone (it was the same as the theme colour).
- AI memory can be deleted on the Mac (the bin, a right click, or Delete in the editor).
- iPhone and iPad: a search shows Cancel again.
- Return on an address suggestion takes it the first time.
- Mac: closing a composer window no longer saves the draft twice.

## 15.0
- Widgets (new, iPhone and iPad): one Nameh widget for the Home Screen (small, medium, large and, on iPad, extra large) and the Lock Screen. Hold it › Edit Widget to choose Tasks (all open, due today or important) or Work reports. Tasks are ticked off right in the widget; the tick reaches the app at once (or the next time it opens), with everything a tick does in the app. Work reports show today, this week, the last seven days and running timers, which can be ended in the widget. The + button opens a new task, a new report entry or the start of a timer. The widget speaks the app's language and uses Vazirmatn for Persian. The widget reads only a small copy that the app keeps on the device; nothing leaves the device.
- Contacts (new module, in the rail and the tab bar, ⌘ shortcut like the others): everyone from the chosen address books, by letter, with search. A contact shows its e-mail addresses and phone numbers: write an e-mail, call, send a message or copy. Settings › Contacts chooses the address books: this device (with iCloud, Google or Exchange contacts added in the system), each CardDAV account (SOGo, Nextcloud, iCloud …) and the people you wrote to. The address suggestions while writing use the same choice.
- One step for a whole account: adding an e-mail account (automatic setup or IMAP/POP3) can also set up its calendars, contacts and task lists from the same server with the same address and password (CalDAV and CardDAV, as on SOGo, Nextcloud or Fastmail, like eM Client). Task lists of the server (CalDAV to-dos) appear in Tasks; they are ticked off and added on the server. Notes cannot come from the server: SOGo and most servers do not offer notes through CalDAV.
- Notes: a writing style for every note in Settings › Notes (font, a separate font for Persian – Vazirmatn by default –, size, line spacing, direction) and one of its own for a single note (••• › Note style). Direction: automatic (each paragraph follows its own language) or right to left / left to right, and it is kept after closing the note. Links are clickable and only underlined, in the text's own colour. Typing --- and Return draws a line.
- Locked notes: ••• › Lock note encrypts a note on the device with a notes password (set in Settings › Notes); it opens with the password or Face ID / Touch ID and closes again when the app goes to the background. If the password is forgotten, nobody can open these notes, not even Nameh.
- Drafts and Outbox: an e-mail you write and do not send goes to Drafts (on the server when it can be saved there, on the device until then). The Outbox now only holds e-mails whose sending failed; it tries again every few minutes, when the connection is back and when the app opens, and shows the log of what went wrong at the top.
- Wrong password: when the server no longer accepts an account's password (or sign-in), a window asks for the new one at every start, unless "Don't show this again" is ticked.
- Mail lists: Sent, Drafts and Outbox show the recipients instead of your own name. Conversations only group e-mails that really answer each other (by their thread headers), not every e-mail with the same subject.
- Mail is laid out left to right in every app language, as e-mail itself is. Return always takes the highlighted address suggestion; the suggestions in Reports work the same way.
- ⌘1 to ⌘9 follow the order of the modules in the side rail (Mac) or the tab bar (iPad): move a module and its shortcut moves with it. Settings › Toolbar & shortcuts lists the current keys.
- Notifications: a tap opens the e-mail, task or calendar day it is about, also when the app was closed.
- Fixed: "Show all" in the list of calendars could stop the app (iPhone and Mac).

## 14.0
- Built with Apple's newest tools (Xcode 27.2 with the iOS 27.2 SDK), so App Store Connect no longer warns that the app was built with an old SDK.
- Outbox (new): every e-mail stays on the device until the mail server has taken it. If sending fails (no connection, a server error), the e-mail is no longer lost: it waits in the Outbox (in the folder list, with a count) together with the reason. Nameh tries again by itself when the connection is back and when the app opens, and each e-mail can be sent again, edited or deleted. A banner says when something was not sent. The Outbox is part of the backup.
- Nothing written is lost any more: while you write, the e-mail is kept on the device (a moment after each change, and at once when the app goes to the background), also during the "Undo send" countdown. If the app closes or stops, the next start says so with "Continue writing"; such e-mails also wait in the Outbox under "Not finished" and are never sent by themselves.
- Copy in Sent: for servers that do not keep sent mail themselves (all but Gmail and Outlook), Nameh puts the copy into Sent. If that fails, the e-mail now stays in the Outbox as "sent, copy missing" and only the copy is tried again – the e-mail itself is never sent twice. Every try of an e-mail keeps the same Message-ID.
- Accounts that came to another device through iCloud: passwords and Google/Microsoft sign-ins stay in the Keychain of the device where they were made, unless iCloud Keychain is on (Settings › iCloud) on both devices. When they did not come along, the error in the folder list now offers "Sign in again" or "Enter password", and the account's settings show whether this device is signed in, with "Sign in with Google again" (or Microsoft).
- iPhone and iPad: selecting a single word in an e-mail now shows the menu with Dictionary, Translate, Read aloud and the other actions (before, it only came for two or more words), and a double tap on a word selects it and opens the same menu. In reading mode too.
- Drag files onto a new e-mail to attach them (anywhere in the composer, the text included), or onto the assistant chat to add them to the question.
- Assistant on iPhone: the hide-keyboard button is gone; tapping the chat hides the keyboard.
- Mac: the address suggestions in a new e-mail and the results of the search at the top can be picked with the arrow keys and Enter.
- Themes: the default theme is now "Sky", a light blue like Outlook's. New: "Rose" and "Orchid" (light pink and purple), "Rose night" and "Velvet" (their dark versions). Mac: the module rail on the left is one shade lighter than the window and has rounded corners.
- Mac, attachments: shown as cards with a preview, type and size. A click opens Quick Look; the buttons and the right-click menu open the file in its app, save it (one or all at once) or share it.
- Mac, mail list: the title and the view, filter and select buttons share one row at the top of the white list card, which now lines up with the card of the open e-mail. The date groups (Today, Yesterday, …) are separated by a thin line instead of a gray band, and the list no longer turns blurred after scrolling back up.
- Settings › Language › Dates in lists: how the mail list, notes and search results show dates (smart, short, numbers, month name, weekday and date, or how long ago), when the time is shown (today's e-mails only, always, never) and the clock (like the system, 24-hour, 12-hour), with examples.

## 13.0
- Search everything (new): one search over e-mails, contacts, tasks, calendars, notes, reports and assistant chats, like Spotlight. On the Mac it sits in the band at the top of the window (⌘K, or click it); the results open in a panel below, grouped by kind, and a click opens what was found. On iPhone and iPad: the sparkle magnifier in the mail list, or "Search everywhere for …" under a mail search. It searches only on the device, waits until you stop typing and shows a few hits of each kind, so the app stays light.
- Mac, new look: a solid coloured band at the top (Settings › Toolbar & shortcuts › Top bar colour: theme colour, blue, graphite or like the window), the module's buttons in a row under it, and the content as white rounded cards on a gray window – in Mail the folder list sits on the gray, the e-mail list and the open e-mail are cards of their own. Nothing shows through the top bars any more.
- Mac: the window toolbar is replaced by Nameh's own row of buttons. In Persian (right to left) all buttons stay in view instead of being pushed into an overflow menu; buttons that really do not fit the window go into a More menu at the end. Right-click the row to show icons, titles or both, or to customize the buttons.
- Mac, mail list: the search field is drawn by Nameh itself, so the list no longer turns blurred ("masked") by itself while scrolling.
- Mac, Reports: "New entry" and "Start work" are also at the bottom of the page as large coloured buttons (the same buttons as the floating bar on iPhone; Tasks too), and the page uses more of a wide window.
- Calendar: choose which calendars are shown (iPhone: "Calendars" at the top; Mac: "Calendars" next to the view picker), like Apple's Calendar. Hidden calendars are only left out in Nameh; their events stay in the calendar app and on the server.
- Tasks, AI suggestions: tapping a suggestion opens it first – change the title, notes or due date, see the e-mail it came from, then "Add task" or "Dismiss suggestion". "Hide all" puts the whole list away at once; the More menu (…) › "Show AI suggestions" brings it back.
- Mail list, conversations: the header of a conversation shows only the senders and the number of e-mails (the count now matches the e-mails in it); open it to see each e-mail with its subject.
- Dictionary: the lookup in an e-mail works as before 12.1 again – all dictionaries in one row. 12.1 showed only the dictionaries of the word's language, which could leave nothing to show.
- Fixed: tapping a notification of a task (or any notification) could stop the app.

## 12.3
- Fixed: Nameh quit as soon as iCloud sync was turned on – in the first-start step "iCloud" or later in Settings › iCloud. When sync starts for the first time, Apple's iCloud sync engine reports "signed in to iCloud", and Nameh answered by starting a new round of sync right there, from inside that report. Apple's engine does not allow this and stops the app on purpose. Nameh now starts that round separately, after the report, and never runs two rounds at once. Nothing was lost: the data on the device was not touched, and sync (Apple's iCloud service; Nameh has no server of its own and stores no data on any server) can be turned on again in Settings › iCloud or in the system Settings › [your name] › iCloud.
- TestFlight feedback: the crash summary now shows the newest crash reports first, from iPhone, iPad and Mac.

## 12.2
- Fixed: 12.0 and 12.1 quit right after starting, on iPhone, iPad and Mac. They were the first builds with iCloud turned on, and with iCloud the system's database layer tried to copy Nameh's database to iCloud by itself – which it cannot do for Nameh's data, so the database did not open. Nameh keeps its iCloud sync in its own code, so the database is now opened without that automatic copy. Nothing was lost: the data on the device was never touched. Should the database ever fail to open again, Nameh starts anyway (with a warning) instead of quitting.
- iCloud is in this build: Settings › iCloud (Apple's iCloud service; Nameh has no server of its own and stores no data on any server; it can be turned on or off there and in the system Settings › [your name] › iCloud).
- Google sign-in: Nameh has its own Google app ID built in; "Sign in with Google" for Gmail and Google calendars/contacts works without entering anything.
- AI settings: besides the summary language, a dictionary language (the language the AI uses when it explains a word, e.g. a Persian app with explanations in German) and a language for tasks and reports (task suggestions, tasks taken from e-mails and the AI's texts in Reports).
- Calendar, month view: tapping a date shows only that day (tap it again, or "Show the whole month", for the whole month).
- Calendar: events of the iPhone's calendars (iCloud, Google, Exchange …) can be edited – tap the event in the day view, or hold it (right-click on the Mac) › Edit. The same menu has "Add to tasks", "Add to report" (with the event's time) and "Delete". Events of calendars added in Nameh (CalDAV) can be edited too, except repeating ones.
- Reports: categories are now tags, and an entry can have several at once. The first tag gives the colour and whether it counts as work or life; the tag chart counts an entry under each of its tags.
- Reports, Simple and Medium: the durations are 5, 10, 15, 30 minutes, 1, 2 and 3 hours (5 hours was removed).
- Mac: an e-mail opened in its own window (double-click) can be made wider again; before, it could only be made smaller than it opened.
- Mac: right-click the toolbar › Customize Toolbar… adds, removes and moves buttons again; the result is kept (and shown in Settings › Toolbar & shortcuts). The buttons have short labels, so they stay evenly spaced; the full name shows when the pointer rests on a button.

## 12.1
- Notifications: Nameh now asks once for permission to show notifications (without it iOS shows nothing). New e-mails, task suggestions, due tasks and calendar events now notify; calendar alerts are on by default. New e-mails are not announced only while Nameh is in front (on the Mac too, where a window in the background no longer counts as in front).
- Tasks: a small bell button on every open task sets a reminder – in 1 hour, this evening, tomorrow morning or a time of your choice. At that time Nameh rings and shows the task, like a calendar alert (also in the task editor and the task's menu). The due date is now only a date, without a time.
- Meeting invitations: e-mails with an invitation show a card above the text – title, time, place, the online-meeting link, the organizer, the invited people with their answers, and whether you are free at that time. Accept, Maybe or Decline answers the organizer and puts the meeting in your calendar (or takes it out); "Answer without telling the organizer…" only changes your calendar. Cancelled meetings can be removed from the calendar. Microsoft 365 / Outlook.com accounts now load the invitation as well.
- AI task suggestions from e-mails now always link to the e-mail they come from.
- Mac: opening an e-mail from a task selects it in the list too – the list scrolls to it and highlights it.
- Microsoft accounts: sign-in with Microsoft works without entering an app ID; Nameh has its own built in (a different one can still be entered in Settings › Accounts › Advanced).
- Apple Intelligence: clearer guide (supported devices, language of the device and Siri, where to turn it on, the download on Wi-Fi). While the model is still downloading it is kept and used as soon as it is ready, instead of an error.
- Dictionaries: the lookup shows the dictionaries for the word's language first (and the one you used last for that language), the others are under "More".

## 12.0
- iCloud sync (new, Settings › iCloud): tasks, notes, reports and running timers, notes on e-mails, accounts (without their passwords), settings, the AI memory and the assistant's chats are kept the same on every iPhone, iPad and Mac signed in to the same Apple Account. The e-mails themselves are not copied – they stay on the mail server and every device loads them from there. Sync is Apple's own iCloud service, in your private iCloud database; the content is end-to-end encrypted by iCloud. Nameh has no server of its own: nothing is sent to the developer or to anyone else, and no data is stored on any server of Nameh. It can be turned on or off in Settings › iCloud and in the system Settings › [your name] › iCloud. Turning it off never deletes anything on the device; "Delete Nameh's data in iCloud…" removes the copy in iCloud.
- Without iCloud (not signed in, iCloud Drive off, or iCloud full) Nameh works exactly as before and keeps everything on the device. Sync starts by itself as soon as iCloud is available, and pauses while iCloud is full.
- Backups: choose where they are saved – iCloud Drive (folder Nameh › Backups, the default when iCloud is on), this device, or a folder of your choice (Files, Finder, a USB drive, Google Drive, OneDrive, Dropbox …). If iCloud or the folder cannot be reached, the backup is saved on the device instead and Nameh says so. Settings › Backup lists every backup with its place, date and size; swipe to share or delete one, tap to restore it.
- First start: after the terms, a new step "iCloud" asks whether to sync with iCloud and to keep passwords in iCloud Keychain (both can be changed later). If a backup is found in iCloud Drive and there is no account yet, Nameh offers to restore it ("Restore this backup…"). "Restore from a backup file…" is also on that step and on the account step, to restore from a file saved anywhere else.
- iCloud Keychain (Settings › iCloud): when it is on, the passwords of the e-mail accounts and the API keys of the AI providers are kept in Apple's iCloud Keychain, so they need not be typed again on another device. When it is off they stay in the Keychain of this device only.
- Terms of use and privacy, version 2: a new section "Sync and backups with iCloud", and clearer wording that Nameh has no server of its own and stores no data on any server. Everybody is asked to read and accept them again once.
- Mac: backups to a folder of your choice keep their access after a restart.

### One-time set-up for the developer (iCloud stays off in the app until this is done)
1. developer.apple.com › Certificates, Identifiers & Profiles › Identifiers › + › iCloud Containers › `iCloud.app.nameh.ios`.
2. Identifiers › App ID `app.nameh.ios` › iCloud: on, with CloudKit › Configure › tick `iCloud.app.nameh.ios` › Save.
3. CloudKit Console (icloud.developer.apple.com) › `iCloud.app.nameh.ios` › Development › Schema › Record Types › + `NamehItem` with the fields `kind` (Encrypted String), `data` (Encrypted Bytes), `asset` (Asset) and `changedAt` (Date/Time) – see `Config/CloudKit-schema.ckdb` – then "Deploy Schema Changes…" to Production.
4. GitHub › Settings › Secrets and variables › Actions › Variables › New variable `ENABLE_ICLOUD` = `true`.
5. Run the TestFlight workflow again (Actions › TestFlight › Run workflow), or wait for the next version.

## 11.1
- First start: adding an e-mail account can be skipped ("Skip for now"); add one later in Settings › Accounts or from Mail.
- The tour can be left at every step ("Skip tour", or Esc on the Mac); replay it at any time in Settings › Help.
- Tasks: the + next to the quick field adds the task (with an empty field it puts the cursor there).
- Mail: picking several e-mails works like in Gmail. Tap or hold an e-mail's round picture to start; picked e-mails show a check mark, a tap picks or unpicks more. The top bar shows ‹ and how many are picked (‹ ends the selection), with Archive, Delete, Read/Unread and ••• (flag, move, tags); "Select all" sits under it. The list stays where it was, and the empty "No message selected" page no longer appears.
- Mail: "Messages from …" (hold an e-mail) shows that sender's e-mails right in the list, from every folder except the trash, with "from:address" in the search field – pick them all to delete or move them at once. The server is searched too; the little indicator stops when it is done. ✕ shows the folder again. "from:" also works when typed into the search.
- Backup: now really everything – reports (and running timers), notes, the AI memory, deleted items in Recently deleted, tags and translations in the e-mail's layout. The restore sheet lists tasks, notes, reports, e-mails and chats separately with their counts. Restoring still only adds and updates; nothing on the device is deleted.
- Settings: Tasks and Reports each have their own page, in a section of their own (on the Mac too); Reports is no longer listed twice, and the task settings are no longer under Privacy.
- Mail: the error "Too many simultaneous connections" (Gmail and other IMAP servers). Several jobs at once – sync, opening an e-mail, search, flags – could mix their commands on one connection; each failure opened a new connection without closing the old one, until the server refused more. Now each account's jobs take turns on one connection, a broken connection is closed before a new one is opened, and connections are closed when the app goes to the background, when an account is changed or removed, and after the account test.

## 11.0
- Mac: the crash on the </> button (technical details of an e-mail) is fixed. On the Mac, sheets opened from an e-mail did not get the app's mail store and the app quit; every sheet now gets it explicitly (also move, comments, tags, filters, new task, new report entry and account set-up).
- First start: the terms of use and privacy come first and must be accepted ("Accept and continue"); they are in all five languages and can be read again in Settings › Help. The language can be changed right there.
- First start: then an e-mail account is added (Gmail, Outlook / Microsoft 365, iCloud, Yahoo, Fastmail, or any IMAP, POP3 or JMAP server).
- First start: then a short tour shows every module – Mail, Calendar, Tasks, Notes, Reports, Assistant and Settings – one by one, highlighting its tab (iPhone, iPad) or its button in the side rail (Mac). Replay it at any time in Settings › Help › Replay the tour.
- Mac: while the terms and the account step are on screen, the toolbar is empty and the menu commands are off.
- Mail without any account shows "Add an e-mail account" instead of an empty list.
- AI set-up guide (Settings › AI providers › Set-up guide, the tour's "Set up AI" button, and whenever an AI feature is used without a provider): choose a provider and follow the steps, with links to the provider's own pages – where to sign up, where to create the key, prices and limits. Paste the key, Nameh checks it and picks a current model. Google Gemini, OpenRouter (sign in, no key to copy), Groq, Mistral, OpenAI, Anthropic Claude, DeepSeek, xAI Grok, Apple Intelligence and Ollama / LM Studio on your own computer. In all five languages.
- AI providers: "Choose model" lists the models the provider offers for your key. The starting models are current again (OpenAI gpt-5.4-mini, Gemini flash-latest, DeepSeek v4 flash, Groq gpt-oss-120b) and xAI Grok is new.
- Changing the app language no longer restarts the main window.

## 10.1
- Mac: a side rail with every module – Mail, Calendar, Tasks, Notes, Reports, Assistant and Settings – each on its own (Tasks, Notes and Reports are no longer one screen with a switcher). ⌘1 to ⌘6 and ⌘, jump to them, as in the Go menu.
- The rail is yours to arrange: Settings › Toolbar & shortcuts › Side rail (or a right click on the rail) – which modules, in which order, on the left or the right, from the top down or from the bottom up, with or without titles.
- Mac: the toolbar sits on a solid strip in the app's colour; lists and e-mails no longer scroll underneath it.
- Mac: the white bar above an open e-mail is gone. The e-mail's header carries Reply, Reply all, Forward, Open in new window and ••• next to the subject, and shows the sender, date, To and Cc all at once, as in desktop mail programs.
- Mac: double-click an e-mail in the list to open it in a window of its own (also with the ↗ button in the header, or right click › Open in new window). The window has its own toolbar – its buttons are chosen in Settings › Toolbar & shortcuts › E-mail window – with previous and next; its buttons act on that window's e-mail only. A single click still shows the e-mail beside the list.
- Mac: the crash when "Details" was clicked. The Mac no longer has a Details switch: To and Cc are always shown and are loaded together with the list.
- Mac: the "Search mail" field is always in sight above the list.
- Go menu on the Mac: Tasks ⌘3, Notes ⌘4, Reports ⌘5, Assistant ⌘6, plus New report entry and Start timer.

## 10.0
- Microphone in every text field: new tasks (quick field and full form, title and notes), reports (quick field, start work, every entry form, Describe my day), the e-mail subject and body, comments, notes and the AI memory. Several fields can each have their own microphone; only the one you tapped records.
- Settings › Microphone: switch the microphone on or off, pick the spoken language and see, for every language, whether the device recognises it itself or the AI does it. "Use AI for other languages" is only for languages the iPhone, iPad or Mac cannot recognise (for example Persian); without an OpenAI or Groq key the microphone stays off for them, and Settings says so.
- The keyboard no longer gets stuck: tapping anywhere outside the text you are typing (for example on empty space in New task or Reports) closes it, and lists close it when you scroll. The tab bar is reachable again without restarting the app.
- Reports: Start work. Say what you are working on and a timer starts – several can run at once. It shows at the top of Reports, on the lock screen and in the Dynamic Island; End stamps the end time and logs the entry (with a quick Edit). Tapping the Live Activity opens Reports.
- Tasks and Reports have a floating bar too. Choose its buttons in Settings › Tasks & Reports (or hold any of its buttons): new task / entry, start work, search, suggestions, select, recently deleted, describe my day, settings.
- Search in Tasks and Reports (also in their floating bars), in titles, notes and descriptions; Persian ی/ک spellings are found either way.
- Tasks: the completed list no longer grows forever – it shows the 15 most recent; older ones are on their own page, month by month, with search.
- Settings › Reports (and Tasks & Reports): "Finished tasks go into Reports" logs every task you tick off as a report entry linked to the task.
- Mail: "Add to tasks" and "Add to report" buttons (top bar on iPhone and iPad, the bar above the e-mail on the Mac, and the ••• menu). Add to report opens a new entry with the e-mail linked.
- Settings › AI providers: AI on or off per section – Mail, Tasks, Reports, Calendar, Notes. Off means no AI buttons or suggestions there and the AI does not read it.
- Settings › AI providers: summary language – e-mail summaries in a language of their own, e.g. an English app with Persian summaries.
- Mac: the window toolbar and the bar above an open e-mail are edited in Settings › Toolbar & shortcuts – add, remove and move buttons with plain buttons (no dragging); changes show at once.
- Mac: lists no longer turn grey and blurred while scrolling.
- Mac: more protection against the crash when an e-mail disappears while it is shown (tags, comments, technical details, move and filter sheets now check that it still exists).
- Builds now pick the newest Xcode on the build machines, so the iOS 27 SDK that Apple requires from April 2027 is used as soon as GitHub installs Xcode 27 (today they still have Xcode 26.6).

## 9.2
- Mac: fixed a crash. When an e-mail was removed (deleted on the server and gone after a sync, or deleted here once the undo time was over) while its row was still in the list, the app could quit. Removed e-mails are now skipped in the list, in the open message, in a selection and while bodies load.

## 9.1
- Reports, new entry – Simple: instead of morning / noon / evening chips there is a timeline from 7:00 to 19:00 with a clock knob; drag it to when you started, the coloured band shows how long it took. The days are now "Today", "1 d ago", "2 d ago", "3 d ago".
- Medium: the same day chips; "Finished at" moves in steps of 5 minutes; a description and links.
- Detailed: day, start and end (5-minute steps) – the time spent comes from them, no separate "Time spent" any more; with a description and links.
- Links: a report entry can point to e-mails, tasks, calendar events and notes, and opens them with a tap. It keeps their title and date, so the entry still works when the e-mail or task was deleted later.
- Tasks: cancelled tasks (double tap) have their own "Cancelled" section instead of sitting among the done ones. Finished and cancelled tasks show when they were created and when they were done or cancelled.
- Tasks: long-press › "Add to report" opens a new report entry filled in from the task – title, end time, a link to the task (and its e-mail) and the task's notes as the description; you only add the time spent.

## 9.0
- Tab bar on iPhone and iPad: Tasks, Notes and Reports each have their own tab. Settings › Tab bar & start: switch items on or off and drag them into your order; what does not fit (on iPhone five items) or is switched off is under "More", where the module you pick takes the tab's place (tap the tab again for the list).
- Choose the module the app opens with: Mail, Calendar, Tasks, Notes, Reports or Assistant (Settings › Tab bar & start; on the Mac under General).
- "Buttons show" (icons, titles or both) moved to Settings › E-mail buttons.
- Reports, new entry: "Time spent" with 5, 10 and 30 minutes, 1, 2, 3 and 5 hours or any number you type; it ends now and starts that long before (30 minutes at 7:00 → 6:30–7:00). A floating button switches between three ways of entering: Simple (what, today / yesterday / day before yesterday / last week, morning / noon / afternoon / evening / night), Medium (day, when you finished, how long) and Detailed (exact start and end, note); the choice is remembered.
- Reports are smarter: what you log often appears as a one-tap chip with its usual length and category, the category is guessed from earlier entries, and the text is understood – "gym 2h yesterday evening", "۳۰ دقیقه پیاده‌روی دیشب" or "Einkaufen gestern nachmittag 45 min" fill in the time by themselves (also in the quick field at the top).
- Task suggestions no longer repeat: anything you added or dismissed – or something that says the same in other words – is not suggested again, nothing more comes from an e-mail whose suggestion you dismissed, and finished tasks count too. The AI is told what you have already seen and looks for new things.
- Task suggestions now read the calendar properly: the iOS calendars and the calendars added in Nameh (CalDAV), from yesterday to two weeks ahead – to prepare appointments and follow them up. A new appointment is enough for a new review.
- Tasks: the "Better skip" / "Do first" advice is gone. Instead, Settings (or the ••• menu of Tasks) › Size tasks by importance: burning tasks large and bold, tasks that can wait small – always, or only when the list is long.
- Conversation view of an e-mail: the chain is taken apart like nested brackets, from the innermost (oldest) message outwards. It understands "-------- Original-Nachricht --------", "Weitergeleitete Nachricht", "-----Ursprüngliche Nachricht-----", Outlook blocks (Von/Gesendet/An/Betreff, From/Sent/To/Subject and other languages, also after a line), "Am … schrieb …", "On … wrote:", "Le … a écrit :", "در … نوشت:" and more – also when the line is wrapped – and the quote levels of HTML e-mails. Each message gets its writer and date. Reading mode hides earlier messages with the same rules.

## 8.0
- Reply and forward keep the original e-mail exactly as the sender made it (its own layout, pictures and fonts), however you were viewing it. The original sits under your text, can be folded away or removed, and a forward still carries its files.
- Reply, Reply all and Forward are the only reply buttons (each can be put in the top bar, the bottom bar or the floating bar); the separate "… with AI" variants are gone. Instead the composer shows a small "Write the reply with AI" / "Write a note for the forward with AI" hint at the top, and the AI knows whether it is a reply or a forward.
- The AI button of an e-mail opens the Assistant with a chat about that e-mail (the same chat again next time) – ask anything about it. No more AI menu.
- Digital signatures: a signed e-mail (S/MIME) shows a seal next to the sender – valid, not trusted or invalid – instead of a "smime.p7s" attachment. Encrypted e-mails are marked.
- Technical details: a tiny </> button next to the sender shows where an e-mail came from – reply-to, servers on the way, sender checks (SPF/DKIM/DMARC) and all headers.
- Translation in three steps: the first tap translates the e-mail in its own layout (Persian in Vazirmatn), the second shows the translation as large plain text, the third goes back to the original.
- Composer: Cc and Bcc stay hidden behind a small "Cc/Bcc" button until you need them.
- Persian and Arabic: addresses, the sender's name and the From/To/Cc labels are written left to right in English, as the addresses themselves are. In Persian "هوش مصنوعی" is now simply "AI".
- Mac: the usual buttons sit above every e-mail – reply, reply all, forward, archive, delete, move, flag, summarize, AI, translate, previous/next and more.
- Calendar on the iPhone: the day and week views no longer lose half the screen above the hours; the day list has a compact date bar.
- Smart tasks: categories are gone. Each task has a little gas flame for its importance – drag it up or down (or use the big flame in the task). The AI learns your habits from your reports, reads your personal e-mails without marking them as read, suggests tasks, says what to do first and which less important tasks you had better skip. A small note shows the suggestions when you open the app.
- The Assistant also searches the mail servers, so "e-mails from a year ago" finds mail that was never loaded onto the device.
- Faster: e-mails stored on the device open without being downloaded again after a restart, the next and previous e-mails are fetched in advance, and opening an e-mail no longer redraws the list in the middle of the animation.

## 7.1
- Faster everywhere, most of all with a lot of stored mail: switching tabs, opening and closing e-mails and scrolling the list no longer stall. The mail list works out its groups once per update instead of several times, dates are formatted without rebuilding the language settings for every e-mail, the list no longer loads every e-mail's full text, and an open e-mail's page and pictures are prepared once instead of on every redraw. Opening an e-mail no longer redraws the whole app.

## 7.0
- Mac, rebuilt as a desktop app. The tab bar is gone: one module fills the window, and a row of icons at the bottom of every sidebar switches between Mail, Calendar, Tasks & notes, Assistant and Settings (like desktop mail programs).
- Mac: a real Mac toolbar at the top of the window, one per module. Mail has New (with New with AI), Refresh, Reply, Reply all, Forward, Archive, Delete, Move, Flag, Translate, AI, Read aloud, Notes and Previous/Next, with icons and names. Right-click it › Customize Toolbar… to drag buttons in or out (more are available: Mark as unread, Tags, Summary, Reading mode, Reading style, Just the point, Conversation view, Task, Calendar, Print); the layout is remembered. Settings › Toolbar & shortcuts: icons, names or both, restore the defaults, and a list of all keyboard shortcuts.
- Mac: every new message, reply and forward opens in its own window that can be resized, moved aside and kept open next to the mail; several can be open at once.
- Mac: the calendar fills the window. Sidebar with a small month and the chosen day's events; the day, 3 days and week views are hour grids with larger text, the month view is a full-size grid with as many events per day as fit (click a day to see it in the sidebar, double-click to open it). Header with ‹ Today › and Day/3 days/Week/Month/Schedule/Year.
- Mac: Tasks, Notes and Reports in a sidebar; the Assistant lists saved chats in a sidebar (New chat on top, right-click to delete).
- Mac: Settings only show what works on a Mac (no floating bar, bottom bar or touch gestures); the iPhone and iPad keep theirs.
- E-mails are easier to read: the reader's text size wins over the tiny size many mails set for the whole page, very small print is enlarged on the Mac, and ⌘+ / ⌘− / ⌘0 change the text size. Ticket systems and notifications that put the message in a quote after "Information:" (or similar) show it instead of hiding it as an earlier message.

## 6.1
- Mac: an open e-mail has a ribbon under the title bar with every action and its name (reply, reply all, forward | archive, delete, move, flag, unread | translate, reading mode, read aloud, summary, AI, notes, task | previous, next, more). It replaces the floating bar and the bottom bar; when the window is narrow the names are hidden.
- Mac: the e-mail grows with the window; the folder list and the mail list can be resized by dragging their edge.
- Mac: Settings look like the Mac's own settings – topics in a sidebar on the left, the page on the right. Lists and forms everywhere stay a readable width in the middle of a wide window instead of spreading to both edges.

## 6.0
- Nameh runs on the Mac (Mac Catalyst, with the Mac interface – not the enlarged iPad app). It notices by itself that it runs on a Mac: resizable window, three columns for mail, and no touch-only parts (floating button bar, swipe between e-mails, pull down to close).
- Menu bar and keyboard shortcuts (also on an iPad with a keyboard): ⌘N new message, ⌥⌘N new with AI, ⇧⌘N check mail, ⌘R reply, ⇧⌘R reply all, ⇧⌘F forward, ⇧⌘L flag, ⇧⌘U mark as unread, ⌃⌘A archive, ⌘⌫ delete, ⌘[ / ⌘] previous / next e-mail, ⌘P print, ⌘1–4 Mail, Calendar, Tasks & notes, Assistant, ⌘, Settings. The Message menu is off while you write, so ⌘⌫ never deletes the e-mail behind the composer.
- The Mac app is the same app (same TestFlight entry); every new version uploads an iPhone/iPad build and a Mac build.

## 5.3
- Settings › Appearance › Buttons show: mostly icons, mostly titles, or icon with a small title where possible. Used by the e-mail bottom bar and floating bar, the composer and note editor bars, multiple selection, the Tasks/Notes/Reports switch and their top buttons.
- New icons: personal notes on an e-mail are a paper and pencil, Translate is the speech-bubble "A文" symbol, Reading mode is a magnifier over text.
- ••• menu of an e-mail: Reply with AI and Reply all with AI next to Forward with AI.
- Swiping between e-mails never drops you back in the list; at the first or last e-mail it stays put (use the back button to leave).
- After deleting, archiving or moving an e-mail the previous e-mail opens instead of the list. Choose previous, next or the list in the ••• menu (After deleting) or in Mail list & gestures.

## 5.2
- Pictures: pictures sent inside an e-mail (not as links) are shown now; pictures from plain http addresses load too. In reading mode a small line says the e-mail has pictures and opens the original with one tap.
- Reply and forward headers ("On … wrote:", "Forwarded message", From/Date/Subject/To) are written in the language of the e-mail itself (English, German, French, Spanish, Persian, Arabic), otherwise in English – no longer in the app's language.
- Forward with AI (AI menu and ••• menu of an e-mail, and the card in the composer): enter the recipients and the AI writes a short note for them, using their names, their organisation and the language of earlier e-mails with them.

## 5.1
- Tasks, Notes and Reports: the switch between them moved to the bottom (floating above the tab bar). The top bar is the same everywhere: + and ••• on one side, the section's own button (Recently deleted, Describe my day) on the other. ••• has AI settings; in Tasks also "Suggest tasks", "Select tasks" (replaces the Select button) and Categories.
- Tasks: tap the circle once for done, twice for cancelled.
- Notes: folders (chips above the list; rename or delete by long-press; move a note from its menu). The last edit date is shown small next to the title; created/edited dates, words and size under Properties.
- Links from tasks and suggestions to their e-mail open it reliably, also when the e-mail was moved to another folder.
- Restoring a backup no longer duplicates an account that was added again; existing duplicates are cleaned up. Backups now include reports, note folders and cancelled tasks.
- Account setup: separate Username field; the e-mail address can be corrected in the account settings (it is the name shown for the account).
- Mail settings: "Show tags on each e-mail" and a new "Show tags in the folder list".
- The examples in About me (for the AI) are general.

## 5.0
- Calendar: new views besides the day view – 3 days and week on an hour grid, month grid with everything in that month listed below it, Schedule (the next 60 days as a list) and a Year overview where busier days are darker. Swipe or use the arrows to page; tasks with a due date appear in every view.
- Reports (Tasks & notes › Reports): log what you did in a few words; categories Default, Personal and Work (editable, with colour and kind). Shows each day as a 24-hour strip, time per category, hours of the day, work vs. life balance, your peak work and fun hours, longest focused stretch and scattered periods. Optional AI analysis and "Describe my day" (turn a description into entries), each with its own switch.
- AI memory (Settings › AI memory & suggestions, off by default): the AI reviews mail, calendar, notes, tasks and reports and keeps a memory you can read, edit, pin and delete. It suggests tasks at the top of the task list, with a notification. Reviews every 3, 4 or 5 hours or only when the app opens; the first review covers two weeks, later ones only what changed.
- Per account: "AI may read these e-mails". When off, the assistant, summaries, replies, task finding and memory skip that account and show a short "no access" note with a link to the account settings.
- Deleted tasks and e-mail notes go to Recently deleted as well (restore, delete for good, emptied automatically).

## 4.4
- Settings › About me (for the AI): who you are, what counts as your task, what summaries must keep and how you write. Used by summaries, task finding, replies, compose and the assistant. Task finding is also stricter by default (no newsletters, webinars, notifications or work for others).
- Tasks made from an e-mail link back to it: tap the e-mail line in the task list or in the task editor to open the e-mail.
- Assistant chat: repeated tool steps are shown as one line with counts ("Reading e-mail ×18").
- Notes: deleting moves a note to Recently deleted (trash button in Notes); restore or delete for good; emptied automatically after 7/15/30/60 days (default 30).

## 4.3
- Read aloud: separate speech rate for Persian/Arabic and for other languages.
- Mail list filter redesigned: its own button; icon tiles; drag across months, weeks and hours to pick a range; presets for morning…night; sender suggestions only while typing; live count; a small "Filter: …" line under the title with ✕ to remove it. Older e-mails are fetched from the server until the filter's period is covered.
- "Default view": in the list's view menu (resets arrangement, preview and filter) and as an e-mail button / ••• item (back to your reading settings and the normal layout).
- Wort (German–Persian) added to the default dictionaries.

## 4.2
- New e-mail buttons: "Switch reading style" (steps through Comfortable, Focus, Dyslexia-friendly, Large print and back to your own), "Just the point" (hides greeting, sign-off, signature, contact details and earlier messages) and "Conversation view" (a forwarded or replied chain as coloured chat boxes, one per person).
- Mail list filter: attachments, notes, unread, flagged, tags, senders, week of the year, month, year, time of day and weekday; match all or any; active filters shown above the list.
- Signatures: formatted editor with pictures (logo) and an HTML mode.
- Crash reports: collected on the iPhone (Settings › About › Crash reports) and a "TestFlight feedback" workflow that downloads crashes sent from TestFlight.
- Fixed rows losing their controls in the button settings.

## 4.1
- The app's tab bar stays visible while an e-mail is open on iPhone; the message's bottom bar sits above it (can be turned off in Settings › Mail list & gestures).
- E-mail notes: a delete button on each note, long-press to copy, edit or delete, and "Delete all notes" on the notes card.
- HTML e-mails that set tiny fonts now read at the app's text size (Settings › Reading: "Same text size in every e-mail").
- Colour menus (note editor, tags) show each colour instead of the same blue dot.

## 4.0
- Notes (in the Tasks tab): formatted text (font, size, colour, bold, lists, alignment, right-to-left / left-to-right), pictures, dictation in Persian and other languages, read aloud, translation, AI writing help, swipe between notes.
- AI chat: attach pictures (the model sees them) and files (PDF, Word, Excel …).
- Floating bar in an open e-mail is vertical and can be dragged anywhere; it snaps to the nearest side and remembers its place.
- Gestures: swipe left/right for the next/previous e-mail, pull down far to go back to the list (Settings › Mail list & gestures).
- Summary, your notes and the e-mail itself are visually distinct.
- Print from the ••• menu.
- Unread mark can be a closed envelope before the sender; tags can be hidden in the list.
- The translation banner is gone (the floating bar's translate button does the job).
- Persian titles use Vazirmatn.

## 3.0
- Search history: the last 10 searches under the search field, each removable.
- Read aloud and Translation are now in the main settings; About section with website and e-mail.
- Assistant answers link to the e-mails, tasks and calendar days they mention; one tap opens them.
- Signature library with a signature button in the composer; default signature, also in replies.
- More AI actions while writing (longer, more confident, apologetic …); the AI always takes your own text into account.
- Coloured tags stored on the server (IMAP keywords like Thunderbird, Gmail labels, Outlook categories, JMAP), shown in lists, filterable in the sidebar.
- Undo bar after delete / archive / move, and Undo send with a countdown (configurable).
- "Show pictures?" prompt when remote images are blocked, with "Always from this sender".
- Editable floating bar inside an open e-mail (previous/next, translate when the mail is in another language, read aloud) and an editable bottom bar; the ••• menu has everything. Hold any button to open its settings.

## 2.0
- Account wizard like desktop mail apps: automatic setup from the e-mail address, e-mail providers, calendars (Google, Yahoo, iCloud, Fruux, CalDAV) and contacts (Google, Yahoo, iCloud, Fruux, CardDAV).
- Instant new-mail notifications through a self-hosted push server (`server/`), and live updates while the app is open (IMAP IDLE).
- Automatic build numbers.

## 1.x
- Local backup & restore (optionally encrypted, with passwords), automatic backups, POP3 export as mbox.
- Notifications for new mail, events and tasks.
- Rich compose editor, assistant tools, attachments for AI, read aloud, multi-select, hidden accounts and more.
