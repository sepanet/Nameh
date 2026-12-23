import Foundation

/// One step of the tour: the module it opens, and what is said about it.
struct TourStep: Identifiable {
    let id: Int
    /// The module shown in this step (none: the first and the last step).
    let target: PhoneTab?
    let icon: String
    let title: LocalizedText
    let body: LocalizedText
    /// An extra line on iPhone and iPad.
    var touch: LocalizedText? = nil
    /// An extra line on the Mac.
    var mac: LocalizedText? = nil
    /// The step shows a button for the AI set-up guide.
    var setUpAI = false
}

private func T(_ en: String, _ fa: String, _ de: String, _ fr: String, _ es: String) -> LocalizedText {
    LocalizedText(en: en, fa: fa, de: de, fr: fr, es: es)
}

extension TourStep {
    static let all: [TourStep] = [
        TourStep(id: 0, target: nil, icon: "hand.wave",
                 title: T("A short tour", "یک گشت کوتاه", "Eine kurze Tour", "Une courte visite", "Un recorrido breve"),
                 body: T(
                    "Nameh brings your e-mail, calendar, tasks, notes and work reports together – with an AI assistant if you want one. This tour shows you each part in a few steps.",
                    "«نامه» ایمیل، تقویم، کارها، یادداشت‌ها و گزارش‌های کاری شما را یک‌جا جمع می‌کند؛ و اگر بخواهید، یک دستیار AI هم کنارش هست. این گشت در چند قدم هر بخش را به شما نشان می‌دهد.",
                    "Nameh bringt deine E-Mails, deinen Kalender, Aufgaben, Notizen und Arbeitsberichte zusammen – auf Wunsch mit einem KI-Assistenten. Diese Tour zeigt dir in wenigen Schritten jeden Bereich.",
                    "Nameh réunit vos e-mails, votre calendrier, vos tâches, vos notes et vos rapports de travail – avec un assistant IA si vous le souhaitez. Cette visite vous présente chaque partie en quelques étapes.",
                    "Nameh reúne tu correo, tu calendario, tus tareas, tus notas y tus informes de trabajo, con un asistente de IA si lo quieres. Este recorrido te enseña cada parte en unos pocos pasos.")),

        TourStep(id: 1, target: .mail, icon: PhoneTab.mail.icon,
                 title: T("Mail", "نامه", "Mail", "Mail", "Correo"),
                 body: T(
                    "All your accounts in one place. Open an e-mail to read it with a short AI summary, to translate it or to have it read aloud, and turn it into a task or a report entry with one button. Search and filters are at the top of the list.",
                    "همهٔ حساب‌هایتان یک‌جا. ایمیلی را باز کنید تا آن را همراه با خلاصهٔ کوتاه AI بخوانید، ترجمه‌اش کنید یا بدهید برایتان بلند خوانده شود، و با یک دکمه از آن یک کار یا یک مورد گزارش بسازید. جستجو و فیلترها بالای فهرست‌اند.",
                    "Alle deine Konten an einem Ort. Öffne eine E-Mail, um sie mit einer kurzen KI-Zusammenfassung zu lesen, sie zu übersetzen oder dir vorlesen zu lassen, und mach mit einem Knopf eine Aufgabe oder einen Berichtseintrag daraus. Suche und Filter findest du oben in der Liste.",
                    "Tous vos comptes au même endroit. Ouvrez un e-mail pour le lire avec un court résumé par l’IA, le traduire ou l’écouter, et transformez-le en tâche ou en entrée de rapport d’un seul bouton. La recherche et les filtres sont en haut de la liste.",
                    "Todas tus cuentas en un solo lugar. Abre un correo para leerlo con un breve resumen de la IA, traducirlo o escucharlo en voz alta, y conviértelo en una tarea o en una entrada de informe con un solo botón. La búsqueda y los filtros están arriba de la lista."),
                 touch: T(
                    "Double-tap Mail in the bar below to switch inboxes: all together, then each account, then Recent e-mails – today’s and the ones still waiting for you. The menu button at the top shows the folders.",
                    "با دوبار زدن روی «نامه» در نوار پایین، صندوق‌ها عوض می‌شوند: همه با هم، بعد هر حساب، بعد «ایمیل‌های اخیر» یعنی ایمیل‌های امروز و آن‌هایی که هنوز منتظر شما هستند. دکمهٔ منو در بالا پوشه‌ها را نشان می‌دهد.",
                    "Tippe unten doppelt auf „Mail“, um das Postfach zu wechseln: alle zusammen, dann jedes Konto, dann „Neueste E-Mails“ – die von heute und die, die noch auf dich warten. Die Menütaste oben zeigt die Ordner.",
                    "Touchez deux fois « Mail » dans la barre du bas pour changer de boîte : toutes ensemble, puis chaque compte, puis les e-mails récents – ceux du jour et ceux qui vous attendent encore. Le bouton de menu en haut affiche les dossiers.",
                    "Toca dos veces «Correo» en la barra de abajo para cambiar de bandeja: todas juntas, luego cada cuenta y después Correos recientes, los de hoy y los que aún te esperan. El botón de menú de arriba muestra las carpetas."),
                 mac: T(
                    "Double-click Mail in the bar at the side to switch inboxes: all together, then each account, then Recent e-mails – today’s and the ones still waiting for you. A double click on an e-mail opens it in a window of its own.",
                    "با دوبار کلیک روی «نامه» در نوار کناری، صندوق‌ها عوض می‌شوند: همه با هم، بعد هر حساب، بعد «ایمیل‌های اخیر» یعنی ایمیل‌های امروز و آن‌هایی که هنوز منتظر شما هستند. دوبار کلیک روی یک ایمیل آن را در پنجره‌ای جداگانه باز می‌کند.",
                    "Mit einem Doppelklick auf „Mail“ in der Leiste an der Seite wechselst du das Postfach: alle zusammen, dann jedes Konto, dann „Neueste E-Mails“ – die von heute und die, die noch auf dich warten. Ein Doppelklick auf eine E-Mail öffnet sie in einem eigenen Fenster.",
                    "Double-cliquez sur « Mail » dans la barre latérale pour changer de boîte : toutes ensemble, puis chaque compte, puis les e-mails récents – ceux du jour et ceux qui vous attendent encore. Un double clic sur un e-mail l’ouvre dans sa propre fenêtre.",
                    "Haz doble clic en «Correo» en la barra lateral para cambiar de bandeja: todas juntas, luego cada cuenta y después Correos recientes, los de hoy y los que aún te esperan. Un doble clic en un correo lo abre en su propia ventana.")),

        TourStep(id: 2, target: .calendar, icon: PhoneTab.calendar.icon,
                 title: T("Calendar", "تقویم", "Kalender", "Calendrier", "Calendario"),
                 body: T(
                    "Your appointments – from the calendars on this device and from CalDAV accounts such as iCloud, Google or your own server. You can also create an event straight from an e-mail.",
                    "قرارهای شما؛ از تقویم‌های همین دستگاه و از حساب‌های CalDAV مثل iCloud، گوگل یا سرور خودتان. می‌توانید مستقیماً از یک ایمیل هم رویداد بسازید.",
                    "Deine Termine – aus den Kalendern auf diesem Gerät und aus CalDAV-Konten wie iCloud, Google oder deinem eigenen Server. Einen Termin kannst du auch direkt aus einer E-Mail anlegen.",
                    "Vos rendez-vous – depuis les calendriers de cet appareil et des comptes CalDAV comme iCloud, Google ou votre propre serveur. Vous pouvez aussi créer un événement directement depuis un e-mail.",
                    "Tus citas: de los calendarios de este dispositivo y de cuentas CalDAV como iCloud, Google o tu propio servidor. También puedes crear un evento directamente desde un correo.")),

        TourStep(id: 3, target: .tasks, icon: PhoneTab.tasks.icon,
                 title: T("Tasks", "کارها", "Aufgaben", "Tâches", "Tareas"),
                 body: T(
                    "Your to-dos with due dates. The AI can suggest tasks from your e-mails and reports – you decide which ones to keep. The flame shows how important a task is. Tasks can also be synced with Apple Reminders.",
                    "کارهای شما با موعدشان. AI می‌تواند از ایمیل‌ها و گزارش‌هایتان کار پیشنهاد کند و شما تصمیم می‌گیرید کدام بماند. شعله نشان می‌دهد هر کار چقدر مهم است. کارها را می‌توانید با Reminders اپل هم همگام کنید.",
                    "Deine To-dos mit Fälligkeit. Die KI kann aus deinen E-Mails und Berichten Aufgaben vorschlagen – du entscheidest, welche bleiben. Die Flamme zeigt, wie wichtig eine Aufgabe ist. Aufgaben lassen sich auch mit Apples Erinnerungen abgleichen.",
                    "Vos tâches avec leurs échéances. L’IA peut suggérer des tâches à partir de vos e-mails et de vos rapports – vous décidez lesquelles garder. La flamme indique l’importance d’une tâche. Les tâches peuvent aussi être synchronisées avec Rappels d’Apple.",
                    "Tus pendientes con fecha límite. La IA puede sugerir tareas a partir de tus correos e informes, y tú decides cuáles conservar. La llama indica lo importante que es una tarea. Las tareas también se pueden sincronizar con Recordatorios de Apple.")),

        TourStep(id: 4, target: .notes, icon: PhoneTab.notes.icon,
                 title: T("Notes", "یادداشت", "Notizen", "Notes", "Notas"),
                 body: T(
                    "Write notes with formatting or by dictation. A note can be read aloud, translated or reworked with AI.",
                    "یادداشت‌هایتان را با قالب‌بندی یا با دیکته بنویسید. هر یادداشت را می‌توانید بلند بشنوید، ترجمه کنید یا با AI بازنویسی کنید.",
                    "Schreib Notizen mit Formatierung oder per Diktat. Eine Notiz kann vorgelesen, übersetzt oder mit KI überarbeitet werden.",
                    "Rédigez des notes mises en forme ou dictées. Une note peut être lue à voix haute, traduite ou retravaillée avec l’IA.",
                    "Escribe notas con formato o dictándolas. Una nota se puede leer en voz alta, traducir o reescribir con IA.")),

        TourStep(id: 5, target: .reports, icon: PhoneTab.reports.icon,
                 title: T("Reports", "گزارش‌ها", "Berichte", "Rapports", "Informes"),
                 body: T(
                    "Keep track of what you worked on and for how long: start a timer, or enter the time afterwards. There are three views for an entry – Simple, Medium and Detailed; the floating button switches between them. In each of them “Point in time” records a moment without a duration, for example when you came and when you left.",
                    "ثبت کنید روی چه کاری و چه مدت کار کرده‌اید: زمان‌سنج را روشن کنید یا زمان را بعداً وارد کنید. برای ثبت، سه نما هست: ساده، متوسط و دقیق؛ دکمهٔ شناور بین آن‌ها جابه‌جا می‌کند. در هر سه، گزینهٔ «نقطه‌ای» فقط یک لحظه را بدون مدت ثبت می‌کند؛ مثلاً ساعت آمدن و رفتن.",
                    "Halte fest, woran du wie lange gearbeitet hast: Starte einen Timer oder trag die Zeit nachträglich ein. Für einen Eintrag gibt es drei Ansichten – Einfach, Mittel und Genau; der schwebende Knopf wechselt zwischen ihnen. In jeder hält „Zeitpunkt“ nur einen Moment ohne Dauer fest, zum Beispiel wann du gekommen und wann du gegangen bist.",
                    "Notez sur quoi vous avez travaillé et combien de temps : lancez un minuteur ou saisissez la durée après coup. Une entrée a trois vues – Simple, Moyenne et Détaillé ; le bouton flottant passe de l’une à l’autre. Dans chacune, « Instant » note un moment sans durée, par exemple votre arrivée et votre départ.",
                    "Registra en qué trabajaste y durante cuánto tiempo: inicia un temporizador o introduce el tiempo después. Para una entrada hay tres vistas: Sencillo, Media y Detallado; el botón flotante cambia entre ellas. En todas, «Momento puntual» anota un instante sin duración, por ejemplo cuándo llegaste y cuándo te fuiste."),
                 touch: T(
                    "On the iPhone a running timer also shows on the lock screen.",
                    "در آیفون، زمان‌سنجی که در حال کار است روی صفحهٔ قفل هم دیده می‌شود.",
                    "Auf dem iPhone erscheint ein laufender Timer auch auf dem Sperrbildschirm.",
                    "Sur l’iPhone, un minuteur en cours s’affiche aussi sur l’écran verrouillé.",
                    "En el iPhone, un temporizador en marcha también aparece en la pantalla de bloqueo.")),

        TourStep(id: 6, target: .assistant, icon: PhoneTab.assistant.icon,
                 title: T("Assistant", "دستیار", "Assistent", "Assistant", "Asistente"),
                 body: T(
                    "Ask in your own words – for example “What did Anna write about the offer?” The assistant searches your e-mails, tasks and calendar, writes texts, answers questions and links to what it found. For this Nameh needs an AI provider: the set-up guide shows step by step how to get a key, and several providers are free to start.",
                    "به زبان خودتان بپرسید؛ مثلاً «آنا دربارهٔ پیشنهاد قیمت چه نوشت؟». دستیار در ایمیل‌ها، کارها و تقویم شما جستجو می‌کند، متن می‌نویسد، به پرسش‌ها پاسخ می‌دهد و به چیزهایی که پیدا کرده پیوند می‌دهد. برای این کار «نامه» یک سرویس AI لازم دارد: راهنمای راه‌اندازی قدم‌به‌قدم نشان می‌دهد چطور کلید بگیرید، و چند سرویس برای شروع رایگان‌اند.",
                    "Frag in deinen eigenen Worten – zum Beispiel „Was hat Anna zum Angebot geschrieben?“ Der Assistent durchsucht deine E-Mails, Aufgaben und deinen Kalender, schreibt Texte, beantwortet Fragen und verlinkt, was er gefunden hat. Dafür braucht Nameh einen KI-Anbieter: Die Einrichtungshilfe zeigt Schritt für Schritt, wie du einen Schlüssel bekommst, und einige Anbieter sind zum Start kostenlos.",
                    "Posez vos questions avec vos propres mots – par exemple « Qu’a écrit Anna au sujet de l’offre ? » L’assistant cherche dans vos e-mails, vos tâches et votre calendrier, rédige des textes, répond aux questions et renvoie vers ce qu’il a trouvé. Pour cela, Nameh a besoin d’un fournisseur d’IA : le guide de configuration montre pas à pas comment obtenir une clé, et plusieurs fournisseurs sont gratuits pour commencer.",
                    "Pregunta con tus propias palabras, por ejemplo «¿Qué escribió Anna sobre la oferta?». El asistente busca en tus correos, tareas y calendario, escribe textos, responde preguntas y enlaza lo que encontró. Para ello, Nameh necesita un proveedor de IA: la guía de configuración muestra paso a paso cómo conseguir una clave, y varios proveedores son gratuitos para empezar."),
                 setUpAI: true),

        TourStep(id: 7, target: .settings, icon: PhoneTab.settings.icon,
                 title: T("Settings", "تنظیمات", "Einstellungen", "Réglages", "Ajustes"),
                 body: T(
                    "Accounts, themes, the buttons of the toolbars, language, AI providers, backup and much more. Under Help you can read the terms again and replay this tour at any time.",
                    "حساب‌ها، پوسته‌ها، دکمه‌های نوارابزار، زبان، سرویس‌های AI، پشتیبان‌گیری و خیلی چیزهای دیگر. در بخش «راهنما» هر وقت خواستید می‌توانید شرایط استفاده را دوباره بخوانید و این گشت را دوباره ببینید.",
                    "Accounts, Themes, die Knöpfe der Symbolleisten, Sprache, KI-Anbieter, Backup und vieles mehr. Unter „Hilfe“ kannst du die Bedingungen jederzeit nachlesen und diese Tour noch einmal ansehen.",
                    "Comptes, thèmes, boutons des barres d’outils, langue, fournisseurs d’IA, sauvegarde et bien plus. Dans « Aide », vous pouvez relire les conditions et revoir cette visite à tout moment.",
                    "Cuentas, temas, los botones de las barras de herramientas, idioma, proveedores de IA, copia de seguridad y mucho más. En «Ayuda» puedes volver a leer las condiciones y repetir este recorrido cuando quieras."),
                 touch: T(
                    "Which modules appear in the tab bar is up to you: Settings › Tab bar & start.",
                    "اینکه کدام بخش‌ها در نوار پایین باشند، دست خودتان است: تنظیمات › نوار زبانه‌ها و شروع.",
                    "Welche Bereiche in der Tab-Leiste erscheinen, bestimmst du selbst: Einstellungen › Tab-Leiste & Start.",
                    "C’est vous qui choisissez les modules de la barre d’onglets : Réglages › Barre d’onglets et démarrage.",
                    "Tú decides qué módulos aparecen en la barra de pestañas: Ajustes › Barra de pestañas e inicio."),
                 mac: T(
                    "Right-click the bar with the modules to move it to the other side or to show its titles.",
                    "با کلیک راست روی نوار بخش‌ها می‌توانید آن را به سمت دیگر ببرید یا عنوان‌ها را نشان دهید.",
                    "Mit einem Rechtsklick auf die Leiste mit den Bereichen kannst du sie auf die andere Seite verschieben oder Titel einblenden.",
                    "Faites un clic droit sur la barre des modules pour la placer de l’autre côté ou afficher ses titres.",
                    "Haz clic derecho en la barra de módulos para moverla al otro lado o mostrar sus títulos.")),

        TourStep(id: 8, target: nil, icon: "contextualmenu.and.cursorarrow",
                 title: T("Everything has a menu", "هر چیزی یک منو دارد", "Alles hat ein Menü", "Tout a son menu", "Todo tiene un menú"),
                 body: T(
                    "E-mails, folders, tasks, notes, events and report entries each have a menu with everything you can do with them. Many buttons have one too, often with their settings.",
                    "ایمیل‌ها، پوشه‌ها، کارها، یادداشت‌ها، رویدادها و موارد گزارش هر کدام منویی دارند با همهٔ کارهایی که می‌شود با آن‌ها کرد. خیلی از دکمه‌ها هم منو دارند، اغلب همراه با تنظیمات خودشان.",
                    "E-Mails, Ordner, Aufgaben, Notizen, Termine und Berichtseinträge haben jeweils ein Menü mit allem, was du damit tun kannst. Auch viele Knöpfe haben eines, oft mit ihren Einstellungen.",
                    "Les e-mails, dossiers, tâches, notes, événements et entrées de rapport ont chacun un menu avec tout ce que vous pouvez en faire. Beaucoup de boutons en ont un aussi, souvent avec leurs réglages.",
                    "Los correos, carpetas, tareas, notas, eventos y entradas de informe tienen cada uno un menú con todo lo que puedes hacer con ellos. Muchos botones también lo tienen, a menudo con sus ajustes."),
                 touch: T(
                    "Keep your finger on an item to open its menu. In lists, a swipe to the side has the quick actions such as archive or delete.",
                    "انگشتتان را روی هر مورد نگه دارید تا منویش باز شود. در فهرست‌ها، کشیدن به کنار کارهای سریع مثل بایگانی یا حذف را انجام می‌دهد.",
                    "Halte den Finger auf einem Eintrag, um sein Menü zu öffnen. In Listen bringt ein Wisch zur Seite schnelle Aktionen wie Archivieren oder Löschen.",
                    "Gardez le doigt sur un élément pour ouvrir son menu. Dans les listes, un balayage sur le côté donne les actions rapides comme archiver ou supprimer.",
                    "Mantén el dedo sobre un elemento para abrir su menú. En las listas, deslizar hacia un lado da las acciones rápidas, como archivar o eliminar."),
                 mac: T(
                    "Right-click an item to open its menu (or click it with two fingers on the trackpad).",
                    "روی هر مورد کلیک راست کنید تا منویش باز شود (یا روی ترک‌پد با دو انگشت کلیک کنید).",
                    "Mit einem Rechtsklick auf einen Eintrag öffnest du sein Menü (oder mit zwei Fingern auf dem Trackpad).",
                    "Faites un clic droit sur un élément pour ouvrir son menu (ou cliquez avec deux doigts sur le trackpad).",
                    "Haz clic derecho en un elemento para abrir su menú (o clic con dos dedos en el trackpad).")),

        TourStep(id: 9, target: nil, icon: "checkmark.seal",
                 title: T("All set", "همه چیز آماده است", "Alles bereit", "Tout est prêt", "Todo listo"),
                 body: T(
                    "That was the tour. You can replay it at any time under Settings › Help. Enjoy Nameh!",
                    "گشت تمام شد. هر وقت خواستید می‌توانید آن را از تنظیمات › راهنما دوباره ببینید. از «نامه» لذت ببرید!",
                    "Das war die Tour. Du kannst sie jederzeit unter Einstellungen › Hilfe noch einmal ansehen. Viel Freude mit Nameh!",
                    "La visite est terminée. Vous pouvez la revoir à tout moment dans Réglages › Aide. Profitez bien de Nameh !",
                    "Fin del recorrido. Puedes repetirlo cuando quieras en Ajustes › Ayuda. ¡Disfruta de Nameh!")),
    ]

    /// Under the text of a module the tab bar does not show (it is under More).
    static let underMore = T(
        "On this screen you find it under “More”.",
        "در این صفحه آن را زیر «بیشتر» پیدا می‌کنید.",
        "Hier findest du diesen Bereich unter „Mehr“.",
        "Ici, vous le trouvez sous « Plus ».",
        "Aquí lo encuentras en «Más».")
}

/// The texts of the first start (the terms screen and the account step).
enum OnboardingCopy {
    static let acceptNote = T(
        "With “Accept and continue” you agree to these terms.",
        "با زدن «می‌پذیرم و ادامه» با این شرایط موافقت می‌کنید.",
        "Mit „Akzeptieren und weiter“ stimmst du diesen Bedingungen zu.",
        "En choisissant « Accepter et continuer », vous acceptez ces conditions.",
        "Con «Aceptar y continuar» aceptas estas condiciones.")

    static let accountTitle = T(
        "Add your e-mail account",
        "حساب ایمیل خود را اضافه کنید",
        "Füge dein E-Mail-Konto hinzu",
        "Ajoutez votre compte e-mail",
        "Añade tu cuenta de correo")

    static let accountBody = T(
        "Add the e-mail account you want to read and write in Nameh. Gmail, Outlook and Microsoft 365, iCloud, Yahoo and Fastmail are set up in a few steps; any other provider works with IMAP, POP3 or JMAP. Often your address is enough – Nameh finds the servers itself. You can also skip this and add an account later.",
        "حساب ایمیلی را که می‌خواهید در «نامه» بخوانید و بنویسید اضافه کنید. Gmail، Outlook و Microsoft 365، iCloud، Yahoo و Fastmail در چند قدم آماده می‌شوند؛ هر سرویس دیگری هم با IMAP، POP3 یا JMAP کار می‌کند. اغلب نشانی ایمیلتان کافی است و «نامه» خودش سرورها را پیدا می‌کند. می‌توانید این قدم را هم رد کنید و حساب را بعداً اضافه کنید.",
        "Füge das E-Mail-Konto hinzu, das du in Nameh lesen und schreiben willst. Gmail, Outlook und Microsoft 365, iCloud, Yahoo und Fastmail sind in wenigen Schritten eingerichtet; jeder andere Anbieter funktioniert mit IMAP, POP3 oder JMAP. Oft reicht deine Adresse – Nameh findet die Server selbst. Du kannst diesen Schritt auch überspringen und das Konto später hinzufügen.",
        "Ajoutez le compte e-mail que vous voulez lire et écrire dans Nameh. Gmail, Outlook et Microsoft 365, iCloud, Yahoo et Fastmail se configurent en quelques étapes ; tout autre fournisseur fonctionne avec IMAP, POP3 ou JMAP. Souvent, votre adresse suffit : Nameh trouve lui-même les serveurs. Vous pouvez aussi passer cette étape et ajouter un compte plus tard.",
        "Añade la cuenta de correo que quieres leer y escribir en Nameh. Gmail, Outlook y Microsoft 365, iCloud, Yahoo y Fastmail se configuran en pocos pasos; cualquier otro proveedor funciona con IMAP, POP3 o JMAP. A menudo basta con tu dirección: Nameh encuentra los servidores por sí mismo. También puedes saltarte este paso y añadir una cuenta más tarde.")

    static let accountNote = T(
        "Passwords and sign-ins stay in the Keychain of this device, or in Apple’s iCloud Keychain if you turned it on. More accounts, calendars and contacts can be added later under Settings › Accounts.",
        "رمزها و ورودها در Keychain همین دستگاه می‌مانند، یا اگر روشنش کرده باشید در iCloud Keychain اپل. حساب‌ها، تقویم‌ها و مخاطبان بیشتر را بعداً می‌توانید از تنظیمات › حساب‌ها اضافه کنید.",
        "Passwörter und Anmeldungen bleiben im Schlüsselbund dieses Geräts oder, wenn du ihn eingeschaltet hast, in Apples iCloud-Schlüsselbund. Weitere Konten, Kalender und Kontakte kannst du später unter Einstellungen › Accounts hinzufügen.",
        "Les mots de passe et les connexions restent dans le trousseau de cet appareil, ou dans le trousseau iCloud d’Apple si vous l’avez activé. D’autres comptes, calendriers et contacts peuvent être ajoutés plus tard dans Réglages › Comptes.",
        "Las contraseñas y los inicios de sesión se quedan en el llavero de este dispositivo, o en el llavero de iCloud de Apple si lo activaste. Más adelante puedes añadir más cuentas, calendarios y contactos en Ajustes › Cuentas.")

    static let icloudTitle = T(
        "Your data in iCloud",
        "داده‌های شما در iCloud",
        "Deine Daten in iCloud",
        "Vos données dans iCloud",
        "Tus datos en iCloud")

    /// "{date}" is replaced with the date of the backup.
    static let icloudFound = T(
        "There is a backup from {date} in your iCloud Drive. Restore it to bring your accounts, tasks, notes, reports and settings to this device.",
        "یک پشتیبان از {date} در iCloud Drive شما هست. با بازگرداندن آن، حساب‌ها، کارها، یادداشت‌ها، گزارش‌ها و تنظیمات شما به این دستگاه می‌آیند.",
        "In deinem iCloud Drive liegt ein Backup vom {date}. Stelle es wieder her, um deine Konten, Aufgaben, Notizen, Berichte und Einstellungen auf dieses Gerät zu holen.",
        "Votre iCloud Drive contient une sauvegarde du {date}. Restaurez-la pour retrouver vos comptes, tâches, notes, rapports et réglages sur cet appareil.",
        "Hay una copia del {date} en tu iCloud Drive. Restáurala para traer tus cuentas, tareas, notas, informes y ajustes a este dispositivo.")
}
