import Foundation

/// A text in each language of the app. Long texts (the terms, the AI guides, the tour) live in code instead of
/// Localizable.strings, so the paragraphs of one language stay together and can be read and checked as a whole.
struct LocalizedText: Hashable {
    let en: String
    let fa: String
    let de: String
    let fr: String
    let es: String

    func resolved(_ code: String) -> String {
        switch code {
        case "fa": fa
        case "de": de
        case "fr": fr
        case "es": es
        default: en
        }
    }

    /// In the app's language (Settings › Language & region, or the system's).
    var text: String { resolved(SettingsStore.shared.uiLanguageCode) }
}

/// The terms of use and the privacy notice every user accepts before the app can be used.
/// Raise `version` when the text changes in substance: everyone is asked to accept the new text.
enum TermsOfUse {
    static let version = 2
    static let effectiveDate = DateComponents(calendar: Calendar(identifier: .gregorian), year: 2026, month: 12, day: 13).date ?? .now
    static let contact = "nameh@cepehr.de"
    static let website = "www.cepehr.de"

    struct Section: Identifiable {
        let id: Int
        let title: LocalizedText
        let body: LocalizedText
    }

    static let title = LocalizedText(
        en: "Terms of use and privacy",
        fa: "شرایط استفاده و حریم خصوصی",
        de: "Nutzungsbedingungen und Datenschutz",
        fr: "Conditions d’utilisation et confidentialité",
        es: "Condiciones de uso y privacidad")

    static let intro = LocalizedText(
        en: "Please read these terms. They explain what Nameh does with your data and what you agree to when you use it.",
        fa: "لطفاً این شرایط را بخوانید. در آن آمده است «نامه» با داده‌های شما چه می‌کند و با استفاده از آن با چه چیزی موافقت می‌کنید.",
        de: "Bitte lies diese Bedingungen. Sie erklären, was Nameh mit deinen Daten macht und womit du dich bei der Nutzung einverstanden erklärst.",
        fr: "Veuillez lire ces conditions. Elles expliquent ce que Nameh fait de vos données et ce que vous acceptez en l’utilisant.",
        es: "Lee estas condiciones. Explican qué hace Nameh con tus datos y qué aceptas al usarla.")

    static let sections: [Section] = [
        Section(id: 1, title: LocalizedText(
            en: "1. Scope",
            fa: "۱. دامنه",
            de: "1. Geltungsbereich",
            fr: "1. Champ d’application",
            es: "1. Ámbito"),
        body: LocalizedText(
            en: "These terms apply to the use of the Nameh app on iPhone, iPad and Mac. They add to Apple’s standard licence agreement for apps from the App Store (Licensed Application End User License Agreement). With “Accept and continue” you agree to them. If you do not agree, please do not use the app.",
            fa: "این شرایط برای استفاده از برنامه «نامه» در آیفون، آیپد و مک است و مکمل توافق‌نامهٔ استاندارد مجوز اپل برای برنامه‌های اپ‌استور (Licensed Application End User License Agreement) است. با زدن «می‌پذیرم و ادامه» با آن موافقت می‌کنید. اگر موافق نیستید، لطفاً از برنامه استفاده نکنید.",
            de: "Diese Bedingungen gelten für die Nutzung der App Nameh auf iPhone, iPad und Mac. Sie ergänzen Apples Standard-Lizenzvertrag für Apps aus dem App Store (Licensed Application End User License Agreement). Mit „Akzeptieren und weiter“ stimmst du ihnen zu. Wenn du nicht zustimmst, nutze die App bitte nicht.",
            fr: "Ces conditions s’appliquent à l’utilisation de l’app Nameh sur iPhone, iPad et Mac. Elles complètent le contrat de licence standard d’Apple pour les apps de l’App Store (Licensed Application End User License Agreement). En choisissant « Accepter et continuer », vous les acceptez. Si vous n’êtes pas d’accord, veuillez ne pas utiliser l’app.",
            es: "Estas condiciones se aplican al uso de la app Nameh en iPhone, iPad y Mac. Complementan el contrato de licencia estándar de Apple para las apps del App Store (Licensed Application End User License Agreement). Con «Aceptar y continuar» las aceptas. Si no estás de acuerdo, no utilices la app.")),

        Section(id: 2, title: LocalizedText(
            en: "2. What Nameh does",
            fa: "۲. «نامه» چه می‌کند",
            de: "2. Was Nameh tut",
            fr: "2. Ce que fait Nameh",
            es: "2. Qué hace Nameh"),
        body: LocalizedText(
            en: "Nameh is a mail program with calendar, tasks, notes, reports and an optional AI assistant. It connects directly from your device to the services you add: your e-mail, calendar and contact servers, and – only if you set them up – AI, translation and other services. Nameh has no server of its own: the developer does not operate any server that receives or stores your e-mails, passwords or other content.",
            fa: "«نامه» یک برنامهٔ ایمیل همراه با تقویم، کارها، یادداشت‌ها، گزارش‌ها و یک دستیار AI اختیاری است. برنامه مستقیماً از دستگاه شما به سرویس‌هایی وصل می‌شود که خودتان اضافه می‌کنید: سرورهای ایمیل، تقویم و مخاطبان شما، و فقط اگر خودتان تنظیم کنید، سرویس‌های AI، ترجمه و مانند آن‌ها. «نامه» هیچ سروری از خودش ندارد: سازنده هیچ سروری را اداره نمی‌کند که ایمیل‌ها، رمزها یا محتوای دیگر شما را دریافت یا ذخیره کند.",
            de: "Nameh ist ein E-Mail-Programm mit Kalender, Aufgaben, Notizen, Berichten und einem optionalen KI-Assistenten. Die App verbindet sich direkt von deinem Gerät mit den Diensten, die du hinzufügst: deinen E-Mail-, Kalender- und Kontaktservern und – nur wenn du sie einrichtest – KI-, Übersetzungs- und anderen Diensten. Nameh hat keinen eigenen Server: Der Entwickler betreibt keinen Server, der deine E-Mails, Passwörter oder anderen Inhalte erhält oder speichert.",
            fr: "Nameh est un logiciel de messagerie avec calendrier, tâches, notes, rapports et un assistant IA facultatif. L’app se connecte directement depuis votre appareil aux services que vous ajoutez : vos serveurs de messagerie, de calendrier et de contacts et, seulement si vous les configurez, des services d’IA, de traduction et autres. Nameh n’a aucun serveur à lui : le développeur n’exploite aucun serveur qui reçoit ou stocke vos e-mails, mots de passe ou autres contenus.",
            es: "Nameh es un programa de correo con calendario, tareas, notas, informes y un asistente de IA opcional. La app se conecta directamente desde tu dispositivo a los servicios que añades: tus servidores de correo, calendario y contactos y, solo si los configuras, servicios de IA, traducción y otros. Nameh no tiene ningún servidor propio: el desarrollador no opera ningún servidor que reciba o guarde tus correos, contraseñas u otros contenidos.")),

        Section(id: 3, title: LocalizedText(
            en: "3. Your data",
            fa: "۳. داده‌های شما",
            de: "3. Deine Daten",
            fr: "3. Vos données",
            es: "3. Tus datos"),
        body: LocalizedText(
            en: "Your e-mails, tasks, notes and reports are stored on your device; only if you turn on sync with iCloud are tasks, notes, reports and the other items named in section 4 also kept in your own iCloud account. Passwords, sign-in tokens and API keys are kept in the Keychain of your device or, if you turn it on, in Apple’s iCloud Keychain. Nameh contains no advertising, no tracking and no analytics. Backups are made only when you ask for them (or switch on automatic backups) and are saved where you choose: on your device, in your iCloud Drive or in a folder you pick. Crash reports stay on your device until you share them yourself; with TestFlight, Apple may pass crash reports and the feedback you send on to the developer.",
            fa: "ایمیل‌ها، کارها، یادداشت‌ها و گزارش‌های شما روی دستگاه خودتان ذخیره می‌شوند؛ فقط اگر همگام‌سازی با iCloud را روشن کنید، کارها، یادداشت‌ها، گزارش‌ها و موارد دیگری که در بند ۴ آمده در حساب iCloud خودتان هم نگه داشته می‌شوند. رمزها، توکن‌های ورود و کلیدهای API در Keychain دستگاه، یا اگر روشنش کنید در iCloud Keychain اپل، نگه داشته می‌شوند. «نامه» هیچ تبلیغ، ردیابی یا ابزار آماری ندارد. پشتیبان فقط وقتی ساخته می‌شود که خودتان بخواهید (یا پشتیبان خودکار را روشن کنید) و همان‌جایی ذخیره می‌شود که انتخاب می‌کنید: روی دستگاه، در iCloud Drive یا در پوشه‌ای که خودتان برمی‌گزینید. گزارش‌های کرش روی دستگاه می‌مانند تا خودتان آن‌ها را بفرستید؛ در TestFlight ممکن است اپل گزارش‌های کرش و بازخوردهایی را که می‌فرستید به دست سازنده برساند.",
            de: "Deine E-Mails, Aufgaben, Notizen und Berichte werden auf deinem Gerät gespeichert; nur wenn du die Synchronisierung mit iCloud einschaltest, liegen Aufgaben, Notizen, Berichte und die anderen in Abschnitt 4 genannten Daten auch in deinem eigenen iCloud-Account. Passwörter, Anmelde-Token und API-Schlüssel liegen im Schlüsselbund (Keychain) deines Geräts oder, wenn du ihn einschaltest, in Apples iCloud-Schlüsselbund. Nameh enthält keine Werbung, kein Tracking und keine Analyse. Backups entstehen nur, wenn du es möchtest (oder automatische Backups einschaltest), und werden dort gespeichert, wo du es wählst: auf deinem Gerät, in deinem iCloud Drive oder in einem Ordner deiner Wahl. Absturzberichte bleiben auf deinem Gerät, bis du sie selbst teilst; bei TestFlight kann Apple Absturzberichte und von dir gesendetes Feedback an den Entwickler weitergeben.",
            fr: "Vos e-mails, tâches, notes et rapports sont enregistrés sur votre appareil ; ce n’est que si vous activez la synchronisation avec iCloud que les tâches, notes, rapports et les autres éléments cités à la section 4 sont aussi conservés dans votre propre compte iCloud. Les mots de passe, jetons de connexion et clés API sont conservés dans le trousseau (Keychain) de votre appareil ou, si vous l’activez, dans le trousseau iCloud d’Apple. Nameh ne contient ni publicité, ni pistage, ni outil d’analyse. Les sauvegardes ne sont créées que si vous le demandez (ou activez les sauvegardes automatiques) et sont enregistrées à l’endroit de votre choix : sur votre appareil, dans votre iCloud Drive ou dans un dossier que vous choisissez. Les rapports de plantage restent sur votre appareil jusqu’à ce que vous les partagiez vous-même ; avec TestFlight, Apple peut transmettre au développeur les rapports de plantage et les commentaires que vous envoyez.",
            es: "Tus correos, tareas, notas e informes se guardan en tu dispositivo; solo si activas la sincronización con iCloud se guardan también en tu propia cuenta de iCloud las tareas, notas, informes y los demás elementos citados en el apartado 4. Las contraseñas, los tokens de inicio de sesión y las claves de API se guardan en el llavero (Keychain) de tu dispositivo o, si lo activas, en el llavero de iCloud de Apple. Nameh no contiene publicidad, ni rastreo, ni analítica. Las copias de seguridad solo se crean cuando tú lo pides (o activas las copias automáticas) y se guardan donde tú elijas: en tu dispositivo, en tu iCloud Drive o en una carpeta que escojas. Los informes de fallos permanecen en tu dispositivo hasta que tú mismo los compartas; con TestFlight, Apple puede hacer llegar al desarrollador los informes de fallos y los comentarios que envíes.")),

        Section(id: 4, title: LocalizedText(
            en: "4. Sync and backups with iCloud",
            fa: "۴. همگام‌سازی و پشتیبان با iCloud",
            de: "4. Synchronisierung und Backups mit iCloud",
            fr: "4. Synchronisation et sauvegardes avec iCloud",
            es: "4. Sincronización y copias con iCloud"),
        body: LocalizedText(
            en: "Sync between your devices and backups in iCloud Drive are optional and are provided by Apple’s iCloud service, not by the developer. When you turn them on, your tasks, notes, reports, notes on e-mails, accounts (without passwords), settings, AI memory and assistant chats go from your device directly into your own iCloud account and from there to your other devices signed in with the same Apple Account; the content is stored in encrypted form. Passwords and API keys are only placed in iCloud Keychain, Apple’s end-to-end encrypted keychain, if you turn that on as well. Your e-mails themselves are not copied to iCloud. Nameh has no server of its own: neither the developer nor anyone else on behalf of Nameh can see, receive or store this data, and it is never stored on a server of ours. Apple’s terms and privacy policy apply to iCloud. You can turn sync and iCloud backups on or off at any time in Nameh’s settings (Settings › iCloud) or in the Settings app of your device under [your name] › iCloud. Turning them off never deletes anything on your device; in Settings › iCloud you can also delete Nameh’s data from iCloud.",
            fa: "همگام‌سازی میان دستگاه‌های شما و پشتیبان در iCloud Drive اختیاری‌اند و سرویس iCloud اپل آن‌ها را فراهم می‌کند، نه سازندهٔ «نامه». اگر روشنشان کنید، کارها، یادداشت‌ها، گزارش‌ها، یادداشت‌های روی ایمیل‌ها، حساب‌ها (بدون رمز)، تنظیمات، حافظهٔ AI و گفتگوهای دستیار شما مستقیماً از دستگاهتان به حساب iCloud خودتان می‌رود و از آنجا به دستگاه‌های دیگری می‌رسد که با همان Apple Account وارد شده‌اند؛ محتوا به صورت رمزگذاری‌شده نگه داشته می‌شود. رمزها و کلیدهای API فقط وقتی در iCloud Keychain (جاکلیدی رمزگذاری‌شدهٔ سرتاسری اپل) قرار می‌گیرند که آن را هم روشن کنید. خود ایمیل‌ها به iCloud کپی نمی‌شوند. «نامه» هیچ سروری از خودش ندارد: نه سازنده و نه هیچ کس دیگری از طرف «نامه» این داده‌ها را نمی‌بیند، دریافت نمی‌کند یا ذخیره نمی‌کند و آن‌ها هرگز روی سروری از ما ذخیره نمی‌شوند. برای iCloud، شرایط و سیاست حریم خصوصی اپل برقرار است. همگام‌سازی و پشتیبان iCloud را هر وقت بخواهید می‌توانید در تنظیمات «نامه» (تنظیمات › iCloud) یا در برنامهٔ Settings دستگاهتان زیر [نام شما] › iCloud روشن یا خاموش کنید. خاموش کردن هرگز چیزی را از دستگاه شما پاک نمی‌کند؛ در تنظیمات › iCloud می‌توانید داده‌های «نامه» را از iCloud هم پاک کنید.",
            de: "Die Synchronisierung zwischen deinen Geräten und Backups in iCloud Drive sind freiwillig und werden von Apples iCloud-Dienst bereitgestellt, nicht vom Entwickler. Wenn du sie einschaltest, gehen deine Aufgaben, Notizen, Berichte, Notizen zu E-Mails, Konten (ohne Passwörter), Einstellungen, das KI-Gedächtnis und Assistenten-Chats direkt von deinem Gerät in deinen eigenen iCloud-Account und von dort zu deinen anderen Geräten mit demselben Apple Account; der Inhalt wird verschlüsselt gespeichert. Passwörter und API-Schlüssel kommen nur dann in den iCloud-Schlüsselbund, Apples Ende-zu-Ende-verschlüsselten Schlüsselbund, wenn du auch das einschaltest. Die E-Mails selbst werden nicht in iCloud kopiert. Nameh hat keinen eigenen Server: Weder der Entwickler noch sonst jemand für Nameh kann diese Daten sehen, empfangen oder speichern, und sie werden nie auf einem Server von uns gespeichert. Für iCloud gelten Apples Bedingungen und Datenschutzrichtlinie. Du kannst Synchronisierung und iCloud-Backups jederzeit in den Einstellungen von Nameh (Einstellungen › iCloud) oder in der App Einstellungen deines Geräts unter [dein Name] › iCloud ein- oder ausschalten. Ausschalten löscht nie etwas auf deinem Gerät; unter Einstellungen › iCloud kannst du die Daten von Nameh auch aus iCloud löschen.",
            fr: "La synchronisation entre vos appareils et les sauvegardes dans iCloud Drive sont facultatives et fournies par le service iCloud d’Apple, et non par le développeur. Si vous les activez, vos tâches, notes, rapports, notes sur les e-mails, comptes (sans mots de passe), réglages, la mémoire de l’IA et les conversations avec l’assistant vont directement de votre appareil vers votre propre compte iCloud, puis vers vos autres appareils connectés avec le même compte Apple ; le contenu y est conservé chiffré. Les mots de passe et clés API ne sont placés dans le trousseau iCloud, le trousseau chiffré de bout en bout d’Apple, que si vous l’activez aussi. Les e-mails eux-mêmes ne sont pas copiés dans iCloud. Nameh n’a aucun serveur à lui : ni le développeur ni personne d’autre pour Nameh ne peut voir, recevoir ou stocker ces données, et elles ne sont jamais enregistrées sur un serveur à nous. Les conditions et la politique de confidentialité d’Apple s’appliquent à iCloud. Vous pouvez activer ou désactiver la synchronisation et les sauvegardes iCloud à tout moment dans les réglages de Nameh (Réglages › iCloud) ou dans l’app Réglages de votre appareil, sous [votre nom] › iCloud. La désactivation ne supprime jamais rien sur votre appareil ; dans Réglages › iCloud, vous pouvez aussi supprimer d’iCloud les données de Nameh.",
            es: "La sincronización entre tus dispositivos y las copias en iCloud Drive son opcionales y las ofrece el servicio iCloud de Apple, no el desarrollador. Si las activas, tus tareas, notas, informes, notas sobre correos, cuentas (sin contraseñas), ajustes, la memoria de la IA y los chats del asistente van directamente desde tu dispositivo a tu propia cuenta de iCloud y de allí a tus otros dispositivos con la misma cuenta de Apple; el contenido se guarda cifrado. Las contraseñas y claves de API solo se guardan en el llavero de iCloud, el llavero de Apple cifrado de extremo a extremo, si también lo activas. Los correos en sí no se copian a iCloud. Nameh no tiene ningún servidor propio: ni el desarrollador ni nadie más por parte de Nameh puede ver, recibir ni guardar estos datos, y nunca se guardan en un servidor nuestro. Para iCloud rigen las condiciones y la política de privacidad de Apple. Puedes activar o desactivar la sincronización y las copias en iCloud cuando quieras en los ajustes de Nameh (Ajustes › iCloud) o en la app Ajustes de tu dispositivo, en [tu nombre] › iCloud. Desactivarlas nunca borra nada de tu dispositivo; en Ajustes › iCloud también puedes borrar de iCloud los datos de Nameh.")),

        Section(id: 5, title: LocalizedText(
            en: "5. AI and other services",
            fa: "۵. AI و سرویس‌های دیگر",
            de: "5. KI und andere Dienste",
            fr: "5. L’IA et les autres services",
            es: "5. La IA y otros servicios"),
        body: LocalizedText(
            en: "AI features are optional. You choose the provider (for example OpenAI, Google, Anthropic, DeepSeek or OpenRouter) and use your own key or account with it. When you use an AI feature, what it needs is sent directly from your device to that provider: for example the text of an e-mail you want summarised, or your question to the assistant together with the e-mails, appointments, tasks, notes or reports it looks up for the answer. If you turn on AI suggestions, the AI reads new items from the sections you allow at regular intervals. Translation, dictionary and similar services work the same way. These providers process the data under their own terms and privacy policies, and they may charge you for their use. Apple Intelligence works on the device. In Settings you can turn AI off for each section and exclude individual accounts.",
            fa: "قابلیت‌های AI اختیاری‌اند. ارائه‌دهنده را خودتان انتخاب می‌کنید (مثلاً OpenAI، گوگل، Anthropic، DeepSeek یا OpenRouter) و از کلید یا حساب خودتان نزد او استفاده می‌کنید. وقتی از یک قابلیت AI استفاده می‌کنید، آنچه لازم دارد مستقیماً از دستگاه شما به همان ارائه‌دهنده فرستاده می‌شود؛ مثلاً متن ایمیلی که می‌خواهید خلاصه شود، یا پرسش شما از دستیار همراه با ایمیل‌ها، قرارها، کارها، یادداشت‌ها یا گزارش‌هایی که برای پاسخ سراغشان می‌رود. اگر پیشنهادهای AI را روشن کنید، AI هر چند وقت یک بار موارد تازه را از بخش‌هایی که اجازه داده‌اید می‌خواند. سرویس‌های ترجمه، فرهنگ لغت و مانند آن‌ها هم همین‌طور کار می‌کنند. این ارائه‌دهندگان داده‌ها را طبق شرایط و سیاست حریم خصوصی خودشان پردازش می‌کنند و ممکن است برای استفاده هزینه بگیرند. Apple Intelligence روی خود دستگاه کار می‌کند. در تنظیمات می‌توانید AI را برای هر بخش خاموش کنید و حساب‌های جداگانه را از آن کنار بگذارید.",
            de: "KI-Funktionen sind freiwillig. Du wählst den Anbieter (zum Beispiel OpenAI, Google, Anthropic, DeepSeek oder OpenRouter) und nutzt dort deinen eigenen Schlüssel oder dein eigenes Konto. Wenn du eine KI-Funktion verwendest, wird das Nötige direkt von deinem Gerät an diesen Anbieter gesendet: etwa der Text einer E-Mail, die zusammengefasst werden soll, oder deine Frage an den Assistenten zusammen mit den E-Mails, Terminen, Aufgaben, Notizen oder Berichten, die er für die Antwort nachschlägt. Wenn du KI-Vorschläge einschaltest, liest die KI in regelmäßigen Abständen neue Einträge aus den Bereichen, die du erlaubst. Übersetzungs-, Wörterbuch- und ähnliche Dienste arbeiten genauso. Diese Anbieter verarbeiten die Daten nach ihren eigenen Bedingungen und Datenschutzrichtlinien und können dir die Nutzung berechnen. Apple Intelligence arbeitet auf dem Gerät. In den Einstellungen kannst du die KI für jeden Bereich ausschalten und einzelne Konten ausnehmen.",
            fr: "Les fonctions d’IA sont facultatives. Vous choisissez le fournisseur (par exemple OpenAI, Google, Anthropic, DeepSeek ou OpenRouter) et y utilisez votre propre clé ou votre propre compte. Lorsque vous utilisez une fonction d’IA, ce dont elle a besoin est envoyé directement de votre appareil à ce fournisseur : par exemple le texte d’un e-mail à résumer, ou votre question à l’assistant avec les e-mails, rendez-vous, tâches, notes ou rapports qu’il consulte pour répondre. Si vous activez les suggestions de l’IA, celle-ci lit régulièrement les nouveaux éléments des sections que vous autorisez. Les services de traduction, de dictionnaire et similaires fonctionnent de la même façon. Ces fournisseurs traitent les données selon leurs propres conditions et politiques de confidentialité et peuvent vous facturer leur utilisation. Apple Intelligence fonctionne sur l’appareil. Dans les réglages, vous pouvez désactiver l’IA pour chaque section et exclure certains comptes.",
            es: "Las funciones de IA son opcionales. Tú eliges el proveedor (por ejemplo OpenAI, Google, Anthropic, DeepSeek u OpenRouter) y usas allí tu propia clave o cuenta. Cuando usas una función de IA, lo que necesita se envía directamente desde tu dispositivo a ese proveedor: por ejemplo el texto de un correo que quieres resumir, o tu pregunta al asistente junto con los correos, citas, tareas, notas o informes que consulta para responder. Si activas las sugerencias de la IA, esta lee periódicamente los elementos nuevos de las secciones que permitas. Los servicios de traducción, diccionario y similares funcionan igual. Estos proveedores tratan los datos según sus propias condiciones y políticas de privacidad y pueden cobrarte por su uso. Apple Intelligence funciona en el dispositivo. En Ajustes puedes desactivar la IA para cada sección y excluir cuentas concretas.")),

        Section(id: 6, title: LocalizedText(
            en: "6. AI answers can be wrong",
            fa: "۶. پاسخ‌های AI ممکن است اشتباه باشند",
            de: "6. KI-Antworten können falsch sein",
            fr: "6. Les réponses de l’IA peuvent être fausses",
            es: "6. Las respuestas de la IA pueden ser erróneas"),
        body: LocalizedText(
            en: "Texts written by AI – summaries, replies, translations, suggested tasks – can be incomplete or wrong. Check them before you send them or rely on them. You are responsible for the messages you send, even when the AI helped to write them.",
            fa: "متن‌هایی که AI می‌نویسد (خلاصه، پاسخ، ترجمه، کارهای پیشنهادی) ممکن است ناقص یا نادرست باشند. پیش از فرستادن یا تکیه کردن به آن‌ها، بررسی‌شان کنید. مسئولیت پیام‌هایی که می‌فرستید با خود شماست، حتی اگر AI در نوشتنشان کمک کرده باشد.",
            de: "Von der KI geschriebene Texte – Zusammenfassungen, Antworten, Übersetzungen, vorgeschlagene Aufgaben – können unvollständig oder falsch sein. Prüfe sie, bevor du sie sendest oder dich darauf verlässt. Du bist für die Nachrichten verantwortlich, die du sendest, auch wenn die KI beim Schreiben geholfen hat.",
            fr: "Les textes rédigés par l’IA (résumés, réponses, traductions, tâches suggérées) peuvent être incomplets ou erronés. Vérifiez-les avant de les envoyer ou de vous y fier. Vous êtes responsable des messages que vous envoyez, même si l’IA a aidé à les rédiger.",
            es: "Los textos escritos por la IA (resúmenes, respuestas, traducciones, tareas sugeridas) pueden ser incompletos o erróneos. Revísalos antes de enviarlos o de confiar en ellos. Tú eres responsable de los mensajes que envías, aunque la IA te haya ayudado a escribirlos.")),

        Section(id: 7, title: LocalizedText(
            en: "7. Your responsibilities",
            fa: "۷. مسئولیت‌های شما",
            de: "7. Deine Pflichten",
            fr: "7. Vos obligations",
            es: "7. Tus obligaciones"),
        body: LocalizedText(
            en: "Only add accounts you are allowed to use, and follow the terms of your mail and AI providers. Do not use Nameh to send spam, to harass others or for anything unlawful. Keep your device and its passcode safe: anyone who can open the app can read your mail.",
            fa: "فقط حساب‌هایی را اضافه کنید که اجازهٔ استفاده از آن‌ها را دارید و شرایط ارائه‌دهندگان ایمیل و AI خود را رعایت کنید. از «نامه» برای فرستادن هرزنامه، آزار دیگران یا هر کار غیرقانونی استفاده نکنید. از دستگاه و رمز آن محافظت کنید: هر کسی که بتواند برنامه را باز کند، می‌تواند ایمیل‌های شما را بخواند.",
            de: "Füge nur Konten hinzu, die du nutzen darfst, und beachte die Bedingungen deiner E-Mail- und KI-Anbieter. Nutze Nameh nicht für Spam, zur Belästigung anderer oder für Rechtswidriges. Schütze dein Gerät und seinen Code: Wer die App öffnen kann, kann deine E-Mails lesen.",
            fr: "N’ajoutez que des comptes que vous êtes autorisé à utiliser et respectez les conditions de vos fournisseurs de messagerie et d’IA. N’utilisez pas Nameh pour envoyer du spam, harceler autrui ou à des fins illégales. Protégez votre appareil et son code : quiconque peut ouvrir l’app peut lire vos e-mails.",
            es: "Añade solo cuentas que tengas derecho a usar y respeta las condiciones de tus proveedores de correo y de IA. No uses Nameh para enviar spam, acosar a otros ni para nada ilegal. Protege tu dispositivo y su código: quien pueda abrir la app puede leer tu correo.")),

        Section(id: 8, title: LocalizedText(
            en: "8. Errors and test versions",
            fa: "۸. خطاها و نسخه‌های آزمایشی",
            de: "8. Fehler und Testversionen",
            fr: "8. Erreurs et versions de test",
            es: "8. Errores y versiones de prueba"),
        body: LocalizedText(
            en: "Nameh is developed with care, but it can contain errors – especially test versions from TestFlight. Actions such as deleting or moving e-mails are carried out on your mail server too. Keep backups of important data. Features may change or be removed in later versions.",
            fa: "«نامه» با دقت ساخته می‌شود، اما ممکن است خطا داشته باشد؛ به‌ویژه نسخه‌های آزمایشی TestFlight. کارهایی مثل حذف یا جابه‌جا کردن ایمیل روی سرور ایمیل شما هم انجام می‌شوند. از داده‌های مهم پشتیبان نگه دارید. قابلیت‌ها ممکن است در نسخه‌های بعدی تغییر کنند یا حذف شوند.",
            de: "Nameh wird sorgfältig entwickelt, kann aber Fehler enthalten – besonders Testversionen aus TestFlight. Aktionen wie das Löschen oder Verschieben von E-Mails werden auch auf deinem Mailserver ausgeführt. Sichere wichtige Daten. Funktionen können sich in späteren Versionen ändern oder entfallen.",
            fr: "Nameh est développé avec soin mais peut contenir des erreurs, en particulier les versions de test TestFlight. Les actions comme la suppression ou le déplacement d’e-mails sont aussi effectuées sur votre serveur de messagerie. Sauvegardez vos données importantes. Des fonctions peuvent changer ou disparaître dans les versions ultérieures.",
            es: "Nameh se desarrolla con cuidado, pero puede contener errores, sobre todo las versiones de prueba de TestFlight. Acciones como eliminar o mover correos también se realizan en tu servidor de correo. Haz copias de seguridad de los datos importantes. Las funciones pueden cambiar o desaparecer en versiones futuras.")),

        Section(id: 9, title: LocalizedText(
            en: "9. Liability",
            fa: "۹. مسئولیت",
            de: "9. Haftung",
            fr: "9. Responsabilité",
            es: "9. Responsabilidad"),
        body: LocalizedText(
            en: "Nameh is provided “as is”. To the extent permitted by law, the developer is not liable for loss of data, for lost or wrongly sent messages, or for the costs or results of third-party services. This does not limit liability for intent or gross negligence, for injury to life, body or health, or where the law does not allow a limitation.",
            fa: "«نامه» «همان‌گونه که هست» ارائه می‌شود. تا جایی که قانون اجازه می‌دهد، سازنده مسئول از دست رفتن داده‌ها، پیام‌های گم‌شده یا اشتباه فرستاده‌شده، یا هزینه‌ها و نتایج سرویس‌های دیگران نیست. این بند مسئولیت در برابر عمد یا سهل‌انگاری شدید، آسیب به جان، بدن یا سلامت، و مواردی را که قانون محدود کردن مسئولیت را اجازه نمی‌دهد، محدود نمی‌کند.",
            de: "Nameh wird bereitgestellt, „wie es ist“. Soweit gesetzlich zulässig, haftet der Entwickler nicht für Datenverlust, für verlorene oder falsch gesendete Nachrichten oder für Kosten und Ergebnisse von Diensten Dritter. Die Haftung für Vorsatz und grobe Fahrlässigkeit, für Schäden an Leben, Körper oder Gesundheit sowie dort, wo das Gesetz keine Beschränkung zulässt, bleibt unberührt.",
            fr: "Nameh est fourni « en l’état ». Dans la mesure permise par la loi, le développeur n’est pas responsable des pertes de données, des messages perdus ou envoyés par erreur, ni des coûts ou résultats des services de tiers. Cela ne limite pas la responsabilité en cas de faute intentionnelle ou de faute lourde, d’atteinte à la vie, au corps ou à la santé, ni lorsque la loi n’autorise aucune limitation.",
            es: "Nameh se ofrece «tal cual». En la medida en que lo permita la ley, el desarrollador no responde de la pérdida de datos, de mensajes perdidos o enviados por error, ni de los costes o resultados de servicios de terceros. Esto no limita la responsabilidad por dolo o culpa grave, por daños a la vida, el cuerpo o la salud, ni cuando la ley no permita limitarla.")),

        Section(id: 10, title: LocalizedText(
            en: "10. Changes to these terms",
            fa: "۱۰. تغییر این شرایط",
            de: "10. Änderungen dieser Bedingungen",
            fr: "10. Modification de ces conditions",
            es: "10. Cambios de estas condiciones"),
        body: LocalizedText(
            en: "If these terms change, the app shows the new version and asks you to accept it again. You can read the current terms at any time in Settings › Help.",
            fa: "اگر این شرایط تغییر کند، برنامه نسخهٔ تازه را نشان می‌دهد و دوباره پذیرش شما را می‌خواهد. شرایط فعلی را هر وقت بخواهید در تنظیمات › راهنما می‌توانید بخوانید.",
            de: "Wenn sich diese Bedingungen ändern, zeigt die App die neue Fassung und bittet dich erneut um Zustimmung. Die geltenden Bedingungen findest du jederzeit unter Einstellungen › Hilfe.",
            fr: "Si ces conditions changent, l’app affiche la nouvelle version et vous demande de l’accepter à nouveau. Vous pouvez lire les conditions en vigueur à tout moment dans Réglages › Aide.",
            es: "Si estas condiciones cambian, la app muestra la nueva versión y te pide que la aceptes de nuevo. Puedes leer las condiciones vigentes en cualquier momento en Ajustes › Ayuda.")),

        Section(id: 11, title: LocalizedText(
            en: "11. Contact",
            fa: "۱۱. تماس",
            de: "11. Kontakt",
            fr: "11. Contact",
            es: "11. Contacto"),
        body: LocalizedText(
            en: "Questions about these terms or about your data: \(contact) · \(website)",
            fa: "برای پرسش دربارهٔ این شرایط یا داده‌هایتان: \(contact) · \(website)",
            de: "Fragen zu diesen Bedingungen oder zu deinen Daten: \(contact) · \(website)",
            fr: "Questions sur ces conditions ou sur vos données : \(contact) · \(website)",
            es: "Preguntas sobre estas condiciones o tus datos: \(contact) · \(website)")),
    ]
}
