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
    static let version = 1
    static let effectiveDate = DateComponents(calendar: Calendar(identifier: .gregorian), year: 2026, month: 12, day: 12).date ?? .now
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
            en: "Nameh is a mail program with calendar, tasks, notes, reports and an optional AI assistant. It connects directly from your device to the services you add: your e-mail, calendar and contact servers, and – only if you set them up – AI, translation and other services. The developer does not operate any server that receives your e-mails, passwords or other content.",
            fa: "«نامه» یک برنامهٔ ایمیل همراه با تقویم، کارها، یادداشت‌ها، گزارش‌ها و یک دستیار AI اختیاری است. برنامه مستقیماً از دستگاه شما به سرویس‌هایی وصل می‌شود که خودتان اضافه می‌کنید: سرورهای ایمیل، تقویم و مخاطبان شما، و فقط اگر خودتان تنظیم کنید، سرویس‌های AI، ترجمه و مانند آن‌ها. سازنده هیچ سروری ندارد که ایمیل‌ها، رمزها یا محتوای دیگر شما را دریافت کند.",
            de: "Nameh ist ein E-Mail-Programm mit Kalender, Aufgaben, Notizen, Berichten und einem optionalen KI-Assistenten. Die App verbindet sich direkt von deinem Gerät mit den Diensten, die du hinzufügst: deinen E-Mail-, Kalender- und Kontaktservern und – nur wenn du sie einrichtest – KI-, Übersetzungs- und anderen Diensten. Der Entwickler betreibt keinen Server, der deine E-Mails, Passwörter oder anderen Inhalte erhält.",
            fr: "Nameh est un logiciel de messagerie avec calendrier, tâches, notes, rapports et un assistant IA facultatif. L’app se connecte directement depuis votre appareil aux services que vous ajoutez : vos serveurs de messagerie, de calendrier et de contacts et, seulement si vous les configurez, des services d’IA, de traduction et autres. Le développeur n’exploite aucun serveur qui reçoit vos e-mails, mots de passe ou autres contenus.",
            es: "Nameh es un programa de correo con calendario, tareas, notas, informes y un asistente de IA opcional. La app se conecta directamente desde tu dispositivo a los servicios que añades: tus servidores de correo, calendario y contactos y, solo si los configuras, servicios de IA, traducción y otros. El desarrollador no opera ningún servidor que reciba tus correos, contraseñas u otros contenidos.")),

        Section(id: 3, title: LocalizedText(
            en: "3. Your data",
            fa: "۳. داده‌های شما",
            de: "3. Deine Daten",
            fr: "3. Vos données",
            es: "3. Tus datos"),
        body: LocalizedText(
            en: "Your e-mails, tasks, notes and reports are stored on your device. Passwords, sign-in tokens and API keys are kept in the Keychain of your device. Nameh contains no advertising, no tracking and no analytics. Backups are made only when you ask for them (or switch on automatic backups) and are saved where you choose. Crash reports stay on your device until you share them yourself; with TestFlight, Apple may pass crash reports and the feedback you send on to the developer.",
            fa: "ایمیل‌ها، کارها، یادداشت‌ها و گزارش‌های شما روی دستگاه خودتان ذخیره می‌شوند. رمزها، توکن‌های ورود و کلیدهای API در Keychain دستگاه نگه داشته می‌شوند. «نامه» هیچ تبلیغ، ردیابی یا ابزار آماری ندارد. پشتیبان فقط وقتی ساخته می‌شود که خودتان بخواهید (یا پشتیبان خودکار را روشن کنید) و همان‌جایی ذخیره می‌شود که انتخاب می‌کنید. گزارش‌های کرش روی دستگاه می‌مانند تا خودتان آن‌ها را بفرستید؛ در TestFlight ممکن است اپل گزارش‌های کرش و بازخوردهایی را که می‌فرستید به دست سازنده برساند.",
            de: "Deine E-Mails, Aufgaben, Notizen und Berichte werden auf deinem Gerät gespeichert. Passwörter, Anmelde-Token und API-Schlüssel liegen im Schlüsselbund (Keychain) deines Geräts. Nameh enthält keine Werbung, kein Tracking und keine Analyse. Backups entstehen nur, wenn du es möchtest (oder automatische Backups einschaltest), und werden dort gespeichert, wo du es wählst. Absturzberichte bleiben auf deinem Gerät, bis du sie selbst teilst; bei TestFlight kann Apple Absturzberichte und von dir gesendetes Feedback an den Entwickler weitergeben.",
            fr: "Vos e-mails, tâches, notes et rapports sont enregistrés sur votre appareil. Les mots de passe, jetons de connexion et clés API sont conservés dans le trousseau (Keychain) de votre appareil. Nameh ne contient ni publicité, ni pistage, ni outil d’analyse. Les sauvegardes ne sont créées que si vous le demandez (ou activez les sauvegardes automatiques) et sont enregistrées à l’endroit de votre choix. Les rapports de plantage restent sur votre appareil jusqu’à ce que vous les partagiez vous-même ; avec TestFlight, Apple peut transmettre au développeur les rapports de plantage et les commentaires que vous envoyez.",
            es: "Tus correos, tareas, notas e informes se guardan en tu dispositivo. Las contraseñas, los tokens de inicio de sesión y las claves de API se guardan en el llavero (Keychain) de tu dispositivo. Nameh no contiene publicidad, ni rastreo, ni analítica. Las copias de seguridad solo se crean cuando tú lo pides (o activas las copias automáticas) y se guardan donde tú elijas. Los informes de fallos permanecen en tu dispositivo hasta que tú mismo los compartas; con TestFlight, Apple puede hacer llegar al desarrollador los informes de fallos y los comentarios que envíes.")),

        Section(id: 4, title: LocalizedText(
            en: "4. AI and other services",
            fa: "۴. AI و سرویس‌های دیگر",
            de: "4. KI und andere Dienste",
            fr: "4. L’IA et les autres services",
            es: "4. La IA y otros servicios"),
        body: LocalizedText(
            en: "AI features are optional. You choose the provider (for example OpenAI, Google, Anthropic, DeepSeek or OpenRouter) and use your own key or account with it. When you use an AI feature, what it needs is sent directly from your device to that provider: for example the text of an e-mail you want summarised, or your question to the assistant together with the e-mails, appointments, tasks, notes or reports it looks up for the answer. If you turn on AI suggestions, the AI reads new items from the sections you allow at regular intervals. Translation, dictionary and similar services work the same way. These providers process the data under their own terms and privacy policies, and they may charge you for their use. Apple Intelligence works on the device. In Settings you can turn AI off for each section and exclude individual accounts.",
            fa: "قابلیت‌های AI اختیاری‌اند. ارائه‌دهنده را خودتان انتخاب می‌کنید (مثلاً OpenAI، گوگل، Anthropic، DeepSeek یا OpenRouter) و از کلید یا حساب خودتان نزد او استفاده می‌کنید. وقتی از یک قابلیت AI استفاده می‌کنید، آنچه لازم دارد مستقیماً از دستگاه شما به همان ارائه‌دهنده فرستاده می‌شود؛ مثلاً متن ایمیلی که می‌خواهید خلاصه شود، یا پرسش شما از دستیار همراه با ایمیل‌ها، قرارها، کارها، یادداشت‌ها یا گزارش‌هایی که برای پاسخ سراغشان می‌رود. اگر پیشنهادهای AI را روشن کنید، AI هر چند وقت یک بار موارد تازه را از بخش‌هایی که اجازه داده‌اید می‌خواند. سرویس‌های ترجمه، فرهنگ لغت و مانند آن‌ها هم همین‌طور کار می‌کنند. این ارائه‌دهندگان داده‌ها را طبق شرایط و سیاست حریم خصوصی خودشان پردازش می‌کنند و ممکن است برای استفاده هزینه بگیرند. Apple Intelligence روی خود دستگاه کار می‌کند. در تنظیمات می‌توانید AI را برای هر بخش خاموش کنید و حساب‌های جداگانه را از آن کنار بگذارید.",
            de: "KI-Funktionen sind freiwillig. Du wählst den Anbieter (zum Beispiel OpenAI, Google, Anthropic, DeepSeek oder OpenRouter) und nutzt dort deinen eigenen Schlüssel oder dein eigenes Konto. Wenn du eine KI-Funktion verwendest, wird das Nötige direkt von deinem Gerät an diesen Anbieter gesendet: etwa der Text einer E-Mail, die zusammengefasst werden soll, oder deine Frage an den Assistenten zusammen mit den E-Mails, Terminen, Aufgaben, Notizen oder Berichten, die er für die Antwort nachschlägt. Wenn du KI-Vorschläge einschaltest, liest die KI in regelmäßigen Abständen neue Einträge aus den Bereichen, die du erlaubst. Übersetzungs-, Wörterbuch- und ähnliche Dienste arbeiten genauso. Diese Anbieter verarbeiten die Daten nach ihren eigenen Bedingungen und Datenschutzrichtlinien und können dir die Nutzung berechnen. Apple Intelligence arbeitet auf dem Gerät. In den Einstellungen kannst du die KI für jeden Bereich ausschalten und einzelne Konten ausnehmen.",
            fr: "Les fonctions d’IA sont facultatives. Vous choisissez le fournisseur (par exemple OpenAI, Google, Anthropic, DeepSeek ou OpenRouter) et y utilisez votre propre clé ou votre propre compte. Lorsque vous utilisez une fonction d’IA, ce dont elle a besoin est envoyé directement de votre appareil à ce fournisseur : par exemple le texte d’un e-mail à résumer, ou votre question à l’assistant avec les e-mails, rendez-vous, tâches, notes ou rapports qu’il consulte pour répondre. Si vous activez les suggestions de l’IA, celle-ci lit régulièrement les nouveaux éléments des sections que vous autorisez. Les services de traduction, de dictionnaire et similaires fonctionnent de la même façon. Ces fournisseurs traitent les données selon leurs propres conditions et politiques de confidentialité et peuvent vous facturer leur utilisation. Apple Intelligence fonctionne sur l’appareil. Dans les réglages, vous pouvez désactiver l’IA pour chaque section et exclure certains comptes.",
            es: "Las funciones de IA son opcionales. Tú eliges el proveedor (por ejemplo OpenAI, Google, Anthropic, DeepSeek u OpenRouter) y usas allí tu propia clave o cuenta. Cuando usas una función de IA, lo que necesita se envía directamente desde tu dispositivo a ese proveedor: por ejemplo el texto de un correo que quieres resumir, o tu pregunta al asistente junto con los correos, citas, tareas, notas o informes que consulta para responder. Si activas las sugerencias de la IA, esta lee periódicamente los elementos nuevos de las secciones que permitas. Los servicios de traducción, diccionario y similares funcionan igual. Estos proveedores tratan los datos según sus propias condiciones y políticas de privacidad y pueden cobrarte por su uso. Apple Intelligence funciona en el dispositivo. En Ajustes puedes desactivar la IA para cada sección y excluir cuentas concretas.")),

        Section(id: 5, title: LocalizedText(
            en: "5. AI answers can be wrong",
            fa: "۵. پاسخ‌های AI ممکن است اشتباه باشند",
            de: "5. KI-Antworten können falsch sein",
            fr: "5. Les réponses de l’IA peuvent être fausses",
            es: "5. Las respuestas de la IA pueden ser erróneas"),
        body: LocalizedText(
            en: "Texts written by AI – summaries, replies, translations, suggested tasks – can be incomplete or wrong. Check them before you send them or rely on them. You are responsible for the messages you send, even when the AI helped to write them.",
            fa: "متن‌هایی که AI می‌نویسد (خلاصه، پاسخ، ترجمه، کارهای پیشنهادی) ممکن است ناقص یا نادرست باشند. پیش از فرستادن یا تکیه کردن به آن‌ها، بررسی‌شان کنید. مسئولیت پیام‌هایی که می‌فرستید با خود شماست، حتی اگر AI در نوشتنشان کمک کرده باشد.",
            de: "Von der KI geschriebene Texte – Zusammenfassungen, Antworten, Übersetzungen, vorgeschlagene Aufgaben – können unvollständig oder falsch sein. Prüfe sie, bevor du sie sendest oder dich darauf verlässt. Du bist für die Nachrichten verantwortlich, die du sendest, auch wenn die KI beim Schreiben geholfen hat.",
            fr: "Les textes rédigés par l’IA (résumés, réponses, traductions, tâches suggérées) peuvent être incomplets ou erronés. Vérifiez-les avant de les envoyer ou de vous y fier. Vous êtes responsable des messages que vous envoyez, même si l’IA a aidé à les rédiger.",
            es: "Los textos escritos por la IA (resúmenes, respuestas, traducciones, tareas sugeridas) pueden ser incompletos o erróneos. Revísalos antes de enviarlos o de confiar en ellos. Tú eres responsable de los mensajes que envías, aunque la IA te haya ayudado a escribirlos.")),

        Section(id: 6, title: LocalizedText(
            en: "6. Your responsibilities",
            fa: "۶. مسئولیت‌های شما",
            de: "6. Deine Pflichten",
            fr: "6. Vos obligations",
            es: "6. Tus obligaciones"),
        body: LocalizedText(
            en: "Only add accounts you are allowed to use, and follow the terms of your mail and AI providers. Do not use Nameh to send spam, to harass others or for anything unlawful. Keep your device and its passcode safe: anyone who can open the app can read your mail.",
            fa: "فقط حساب‌هایی را اضافه کنید که اجازهٔ استفاده از آن‌ها را دارید و شرایط ارائه‌دهندگان ایمیل و AI خود را رعایت کنید. از «نامه» برای فرستادن هرزنامه، آزار دیگران یا هر کار غیرقانونی استفاده نکنید. از دستگاه و رمز آن محافظت کنید: هر کسی که بتواند برنامه را باز کند، می‌تواند ایمیل‌های شما را بخواند.",
            de: "Füge nur Konten hinzu, die du nutzen darfst, und beachte die Bedingungen deiner E-Mail- und KI-Anbieter. Nutze Nameh nicht für Spam, zur Belästigung anderer oder für Rechtswidriges. Schütze dein Gerät und seinen Code: Wer die App öffnen kann, kann deine E-Mails lesen.",
            fr: "N’ajoutez que des comptes que vous êtes autorisé à utiliser et respectez les conditions de vos fournisseurs de messagerie et d’IA. N’utilisez pas Nameh pour envoyer du spam, harceler autrui ou à des fins illégales. Protégez votre appareil et son code : quiconque peut ouvrir l’app peut lire vos e-mails.",
            es: "Añade solo cuentas que tengas derecho a usar y respeta las condiciones de tus proveedores de correo y de IA. No uses Nameh para enviar spam, acosar a otros ni para nada ilegal. Protege tu dispositivo y su código: quien pueda abrir la app puede leer tu correo.")),

        Section(id: 7, title: LocalizedText(
            en: "7. Errors and test versions",
            fa: "۷. خطاها و نسخه‌های آزمایشی",
            de: "7. Fehler und Testversionen",
            fr: "7. Erreurs et versions de test",
            es: "7. Errores y versiones de prueba"),
        body: LocalizedText(
            en: "Nameh is developed with care, but it can contain errors – especially test versions from TestFlight. Actions such as deleting or moving e-mails are carried out on your mail server too. Keep backups of important data. Features may change or be removed in later versions.",
            fa: "«نامه» با دقت ساخته می‌شود، اما ممکن است خطا داشته باشد؛ به‌ویژه نسخه‌های آزمایشی TestFlight. کارهایی مثل حذف یا جابه‌جا کردن ایمیل روی سرور ایمیل شما هم انجام می‌شوند. از داده‌های مهم پشتیبان نگه دارید. قابلیت‌ها ممکن است در نسخه‌های بعدی تغییر کنند یا حذف شوند.",
            de: "Nameh wird sorgfältig entwickelt, kann aber Fehler enthalten – besonders Testversionen aus TestFlight. Aktionen wie das Löschen oder Verschieben von E-Mails werden auch auf deinem Mailserver ausgeführt. Sichere wichtige Daten. Funktionen können sich in späteren Versionen ändern oder entfallen.",
            fr: "Nameh est développé avec soin mais peut contenir des erreurs, en particulier les versions de test TestFlight. Les actions comme la suppression ou le déplacement d’e-mails sont aussi effectuées sur votre serveur de messagerie. Sauvegardez vos données importantes. Des fonctions peuvent changer ou disparaître dans les versions ultérieures.",
            es: "Nameh se desarrolla con cuidado, pero puede contener errores, sobre todo las versiones de prueba de TestFlight. Acciones como eliminar o mover correos también se realizan en tu servidor de correo. Haz copias de seguridad de los datos importantes. Las funciones pueden cambiar o desaparecer en versiones futuras.")),

        Section(id: 8, title: LocalizedText(
            en: "8. Liability",
            fa: "۸. مسئولیت",
            de: "8. Haftung",
            fr: "8. Responsabilité",
            es: "8. Responsabilidad"),
        body: LocalizedText(
            en: "Nameh is provided “as is”. To the extent permitted by law, the developer is not liable for loss of data, for lost or wrongly sent messages, or for the costs or results of third-party services. This does not limit liability for intent or gross negligence, for injury to life, body or health, or where the law does not allow a limitation.",
            fa: "«نامه» «همان‌گونه که هست» ارائه می‌شود. تا جایی که قانون اجازه می‌دهد، سازنده مسئول از دست رفتن داده‌ها، پیام‌های گم‌شده یا اشتباه فرستاده‌شده، یا هزینه‌ها و نتایج سرویس‌های دیگران نیست. این بند مسئولیت در برابر عمد یا سهل‌انگاری شدید، آسیب به جان، بدن یا سلامت، و مواردی را که قانون محدود کردن مسئولیت را اجازه نمی‌دهد، محدود نمی‌کند.",
            de: "Nameh wird bereitgestellt, „wie es ist“. Soweit gesetzlich zulässig, haftet der Entwickler nicht für Datenverlust, für verlorene oder falsch gesendete Nachrichten oder für Kosten und Ergebnisse von Diensten Dritter. Die Haftung für Vorsatz und grobe Fahrlässigkeit, für Schäden an Leben, Körper oder Gesundheit sowie dort, wo das Gesetz keine Beschränkung zulässt, bleibt unberührt.",
            fr: "Nameh est fourni « en l’état ». Dans la mesure permise par la loi, le développeur n’est pas responsable des pertes de données, des messages perdus ou envoyés par erreur, ni des coûts ou résultats des services de tiers. Cela ne limite pas la responsabilité en cas de faute intentionnelle ou de faute lourde, d’atteinte à la vie, au corps ou à la santé, ni lorsque la loi n’autorise aucune limitation.",
            es: "Nameh se ofrece «tal cual». En la medida en que lo permita la ley, el desarrollador no responde de la pérdida de datos, de mensajes perdidos o enviados por error, ni de los costes o resultados de servicios de terceros. Esto no limita la responsabilidad por dolo o culpa grave, por daños a la vida, el cuerpo o la salud, ni cuando la ley no permita limitarla.")),

        Section(id: 9, title: LocalizedText(
            en: "9. Changes to these terms",
            fa: "۹. تغییر این شرایط",
            de: "9. Änderungen dieser Bedingungen",
            fr: "9. Modification de ces conditions",
            es: "9. Cambios de estas condiciones"),
        body: LocalizedText(
            en: "If these terms change, the app shows the new version and asks you to accept it again. You can read the current terms at any time in Settings › Help.",
            fa: "اگر این شرایط تغییر کند، برنامه نسخهٔ تازه را نشان می‌دهد و دوباره پذیرش شما را می‌خواهد. شرایط فعلی را هر وقت بخواهید در تنظیمات › راهنما می‌توانید بخوانید.",
            de: "Wenn sich diese Bedingungen ändern, zeigt die App die neue Fassung und bittet dich erneut um Zustimmung. Die geltenden Bedingungen findest du jederzeit unter Einstellungen › Hilfe.",
            fr: "Si ces conditions changent, l’app affiche la nouvelle version et vous demande de l’accepter à nouveau. Vous pouvez lire les conditions en vigueur à tout moment dans Réglages › Aide.",
            es: "Si estas condiciones cambian, la app muestra la nueva versión y te pide que la aceptes de nuevo. Puedes leer las condiciones vigentes en cualquier momento en Ajustes › Ayuda.")),

        Section(id: 10, title: LocalizedText(
            en: "10. Contact",
            fa: "۱۰. تماس",
            de: "10. Kontakt",
            fr: "10. Contact",
            es: "10. Contacto"),
        body: LocalizedText(
            en: "Questions about these terms or about your data: \(contact) · \(website)",
            fa: "برای پرسش دربارهٔ این شرایط یا داده‌هایتان: \(contact) · \(website)",
            de: "Fragen zu diesen Bedingungen oder zu deinen Daten: \(contact) · \(website)",
            fr: "Questions sur ces conditions ou sur vos données : \(contact) · \(website)",
            es: "Preguntas sobre estas condiciones o tus datos: \(contact) · \(website)")),
    ]
}
