import SwiftUI

/// Step-by-step guides for getting access to an AI provider: where to sign up, where the key is made,
/// what it costs, and what to watch out for. Each guide fits one preset of `AIProviderConfig`.
struct AIGuide: Identifiable, Hashable {
    enum Badge: Hashable {
        /// A free tier or free models.
        case free
        /// Paid by use (prepaid credit or a card).
        case paid
        /// No key to copy (sign-in or none at all).
        case noKey
        /// Runs on the device or in the home network.
        case local

        var title: LocalizedStringKey {
            switch self {
            case .free: "Free to start"
            case .paid: "Pay as you go"
            case .noKey: "No key to copy"
            case .local: "Private"
            }
        }

        var color: Color {
            switch self {
            case .free: .green
            case .paid: .orange
            case .noKey: .blue
            case .local: .purple
            }
        }
    }

    struct Link: Hashable {
        let title: LocalizedText
        let url: String
    }

    let id: String
    let name: String
    /// The preset this guide sets up (AIProviderConfig.presets, by name).
    let preset: String
    let icon: String
    let badges: [Badge]
    let summary: LocalizedText
    let steps: [LocalizedText]
    let links: [Link]
    let note: LocalizedText?
    /// How the key begins, to catch a wrong paste ("sk-", "AIza" …).
    let keyPrefix: String?

    var config: AIProviderConfig? { AIProviderConfig.presets.first { $0.name == preset } }

    static func == (a: AIGuide, b: AIGuide) -> Bool { a.id == b.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

private func T(_ en: String, _ fa: String, _ de: String, _ fr: String, _ es: String) -> LocalizedText {
    LocalizedText(en: en, fa: fa, de: de, fr: fr, es: es)
}

extension AIGuide {
    /// Shared texts of the guides.
    enum Copy {
        static let intro = T(
            "Summaries, replies, translation, the assistant and task suggestions use an AI service of your choice. You use your own key or account with it: you pay the provider directly (several are free to start), and your data goes straight from this device to that provider. Pick one – each guide shows step by step where to get the key.",
            "خلاصه، پاسخ، ترجمه، دستیار و پیشنهاد کارها از یک سرویس AI به انتخاب خودتان استفاده می‌کنند. از کلید یا حساب خودتان نزد آن سرویس استفاده می‌کنید: هزینه را مستقیماً به ارائه‌دهنده می‌پردازید (چندتایشان برای شروع رایگان‌اند) و داده‌هایتان مستقیماً از همین دستگاه به همان ارائه‌دهنده می‌رود. یکی را انتخاب کنید؛ هر راهنما قدم‌به‌قدم نشان می‌دهد کلید را از کجا بگیرید.",
            "Zusammenfassungen, Antworten, Übersetzungen, der Assistent und Aufgabenvorschläge nutzen einen KI-Dienst Ihrer Wahl. Sie verwenden dort Ihren eigenen Schlüssel oder Ihr eigenes Konto: Sie bezahlen den Anbieter direkt (einige sind zum Start kostenlos), und Ihre Daten gehen direkt von diesem Gerät zu diesem Anbieter. Wählen Sie einen – jede Anleitung zeigt Schritt für Schritt, wo es den Schlüssel gibt.",
            "Les résumés, réponses, traductions, l’assistant et les suggestions de tâches utilisent un service d’IA de votre choix. Vous y utilisez votre propre clé ou votre propre compte : vous payez directement le fournisseur (plusieurs sont gratuits pour commencer) et vos données vont directement de cet appareil à ce fournisseur. Choisissez-en un – chaque guide montre pas à pas où obtenir la clé.",
            "Los resúmenes, respuestas, traducciones, el asistente y las sugerencias de tareas usan un servicio de IA de su elección. Usted usa allí su propia clave o cuenta: paga directamente al proveedor (varios son gratuitos para empezar) y sus datos van directamente de este dispositivo a ese proveedor. Elija uno: cada guía muestra paso a paso dónde obtener la clave.")

        static let subscriptions = T(
            "A ChatGPT, Claude or Gemini subscription cannot be used by other apps: they need an API key, which is billed separately.",
            "اشتراک ChatGPT، Claude یا Gemini را برنامه‌های دیگر نمی‌توانند استفاده کنند: آن‌ها کلید API لازم دارند که جداگانه حساب می‌شود.",
            "Ein ChatGPT-, Claude- oder Gemini-Abo können andere Apps nicht nutzen: Sie brauchen einen API-Schlüssel, der getrennt abgerechnet wird.",
            "Un abonnement ChatGPT, Claude ou Gemini ne peut pas être utilisé par d’autres apps : elles ont besoin d’une clé API, facturée séparément.",
            "Una suscripción a ChatGPT, Claude o Gemini no la pueden usar otras apps: necesitan una clave de API, que se factura aparte.")

        static let keySafety = T(
            "Treat the key like a password: do not share it. It is stored only in the Keychain of this device. You can delete it any time on the provider’s website.",
            "کلید را مثل رمز نگه دارید و به کسی ندهید. فقط در Keychain همین دستگاه ذخیره می‌شود. هر وقت بخواهید می‌توانید آن را در سایت ارائه‌دهنده حذف کنید.",
            "Behandeln Sie den Schlüssel wie ein Passwort und geben Sie ihn nicht weiter. Er wird nur im Schlüsselbund dieses Geräts gespeichert. Sie können ihn jederzeit auf der Website des Anbieters löschen.",
            "Traitez la clé comme un mot de passe : ne la partagez pas. Elle est enregistrée uniquement dans le trousseau de cet appareil. Vous pouvez la supprimer à tout moment sur le site du fournisseur.",
            "Trate la clave como una contraseña: no la comparta. Solo se guarda en el llavero de este dispositivo. Puede eliminarla en cualquier momento en el sitio del proveedor.")
    }

    static let all: [AIGuide] = [gemini, openRouter, groq, mistral, openAI, claude, deepSeek, xAI, apple, local]

    /// The guide that fits a saved provider (by its server), if any.
    static func matching(_ config: AIProviderConfig) -> AIGuide? {
        if config.kind == .appleIntelligence { return apple }
        if config.kind == .anthropic { return claude }
        if config.kind == .gemini { return gemini }
        let url = config.baseURL.lowercased()
        for guide in all {
            guard let preset = guide.config, preset.kind == .openAICompatible, guide.id != "local" else { continue }
            if let host = URL(string: preset.baseURL)?.host, url.contains(host) { return guide }
        }
        return nil
    }

    // MARK: Google Gemini

    static let gemini = AIGuide(
        id: "gemini", name: "Google Gemini", preset: "Gemini", icon: "sparkle", badges: [.free],
        summary: T("A free key with daily limits; pay only if you need more.",
                   "کلید رایگان با سقف روزانه؛ فقط اگر بیشتر لازم داشتید پول می‌دهید.",
                   "Kostenloser Schlüssel mit Tageslimits; bezahlt wird nur, wenn Sie mehr brauchen.",
                   "Une clé gratuite avec des limites quotidiennes ; vous ne payez que si vous avez besoin de plus.",
                   "Una clave gratuita con límites diarios; solo paga si necesita más."),
        steps: [
            T("Open Google AI Studio (link below) and sign in with your Google account.",
              "Google AI Studio را باز کنید (پیوند پایین) و با حساب گوگل خود وارد شوید.",
              "Öffnen Sie Google AI Studio (Link unten) und melden Sie sich mit Ihrem Google-Konto an.",
              "Ouvrez Google AI Studio (lien ci-dessous) et connectez-vous avec votre compte Google.",
              "Abra Google AI Studio (enlace abajo) e inicie sesión con su cuenta de Google."),
            T("Click “Get API key”, then “Create API key”. If asked, accept the terms – a Google Cloud project is created for you.",
              "روی «Get API key» و بعد «Create API key» بزنید. اگر پرسید، شرایط را بپذیرید؛ یک پروژهٔ Google Cloud خودکار برایتان ساخته می‌شود.",
              "Klicken Sie auf „Get API key“ und dann auf „Create API key“. Akzeptieren Sie bei Nachfrage die Bedingungen – ein Google-Cloud-Projekt wird für Sie angelegt.",
              "Cliquez sur « Get API key », puis sur « Create API key ». Si on vous le demande, acceptez les conditions – un projet Google Cloud est créé pour vous.",
              "Haga clic en «Get API key» y luego en «Create API key». Si se lo pide, acepte las condiciones: se crea un proyecto de Google Cloud para usted."),
            T("Copy the key. It starts with “AIza”.",
              "کلید را کپی کنید. با «AIza» شروع می‌شود.",
              "Kopieren Sie den Schlüssel. Er beginnt mit „AIza“.",
              "Copiez la clé. Elle commence par « AIza ».",
              "Copie la clave. Empieza por «AIza»."),
            T("Paste it below and tap “Connect”. Nameh checks the key and picks a current Gemini model.",
              "آن را پایین بچسبانید و «وصل شو» را بزنید. «نامه» کلید را امتحان می‌کند و یک مدل به‌روز Gemini انتخاب می‌کند.",
              "Fügen Sie ihn unten ein und tippen Sie auf „Verbinden“. Nameh prüft den Schlüssel und wählt ein aktuelles Gemini-Modell.",
              "Collez-la ci-dessous et touchez « Connecter ». Nameh vérifie la clé et choisit un modèle Gemini actuel.",
              "Péguela abajo y toque «Conectar». Nameh comprueba la clave y elige un modelo Gemini actual."),
        ],
        links: [
            Link(title: T("Google AI Studio – API keys", "Google AI Studio – کلیدهای API", "Google AI Studio – API-Schlüssel",
                          "Google AI Studio – clés API", "Google AI Studio – claves de API"),
                 url: "https://aistudio.google.com/apikey"),
            Link(title: T("Prices and free limits", "قیمت‌ها و سقف رایگان", "Preise und kostenlose Limits",
                          "Prix et limites gratuites", "Precios y límites gratuitos"),
                 url: "https://ai.google.dev/gemini-api/docs/pricing"),
            Link(title: T("Gemini API terms", "شرایط Gemini API", "Gemini-API-Bedingungen", "Conditions de l’API Gemini",
                          "Condiciones de la API de Gemini"),
                 url: "https://ai.google.dev/gemini-api/terms"),
        ],
        note: T("On the free tier Google may use what you send to improve its products. With billing turned on in AI Studio, it does not.",
                "در سطح رایگان ممکن است گوگل از آنچه می‌فرستید برای بهبود محصولاتش استفاده کند. اگر پرداخت را در AI Studio روشن کنید، این کار را نمی‌کند.",
                "Im kostenlosen Kontingent darf Google Ihre Anfragen zur Verbesserung seiner Produkte nutzen. Mit aktivierter Abrechnung in AI Studio nicht.",
                "Avec l’offre gratuite, Google peut utiliser ce que vous envoyez pour améliorer ses produits. Avec la facturation activée dans AI Studio, ce n’est pas le cas.",
                "En el nivel gratuito, Google puede usar lo que envía para mejorar sus productos. Con la facturación activada en AI Studio, no lo hace."),
        keyPrefix: "AIza")

    // MARK: OpenRouter

    static let openRouter = AIGuide(
        id: "openrouter", name: "OpenRouter", preset: "OpenRouter", icon: "arrow.triangle.branch", badges: [.free, .noKey],
        summary: T("One account for hundreds of models – GPT, Claude, Gemini, DeepSeek, Llama – some of them free.",
                   "یک حساب برای صدها مدل (GPT، Claude، Gemini، DeepSeek، Llama)، که بعضی‌شان رایگان‌اند.",
                   "Ein Konto für Hunderte Modelle – GPT, Claude, Gemini, DeepSeek, Llama –, manche davon kostenlos.",
                   "Un seul compte pour des centaines de modèles – GPT, Claude, Gemini, DeepSeek, Llama –, dont certains gratuits.",
                   "Una cuenta para cientos de modelos (GPT, Claude, Gemini, DeepSeek, Llama), algunos gratuitos."),
        steps: [
            T("The easiest way: tap “Sign in with OpenRouter” below and log in with Google, GitHub or e-mail. Nameh receives a key for your account – nothing to copy.",
              "ساده‌ترین راه: پایین «ورود با OpenRouter» را بزنید و با گوگل، GitHub یا ایمیل وارد شوید. «نامه» یک کلید برای حساب شما می‌گیرد و چیزی برای کپی کردن نیست.",
              "Am einfachsten: Tippen Sie unten auf „Mit OpenRouter anmelden“ und melden Sie sich mit Google, GitHub oder E-Mail an. Nameh erhält einen Schlüssel für Ihr Konto – nichts zu kopieren.",
              "Le plus simple : touchez « Se connecter avec OpenRouter » ci-dessous et connectez-vous avec Google, GitHub ou un e-mail. Nameh reçoit une clé pour votre compte – rien à copier.",
              "Lo más sencillo: toque «Iniciar sesión con OpenRouter» abajo y entre con Google, GitHub o correo. Nameh recibe una clave para su cuenta, sin nada que copiar."),
            T("Or make a key yourself: on openrouter.ai open Settings › API Keys › Create, copy the key (it starts with “sk-or-”) and paste it below.",
              "یا خودتان کلید بسازید: در openrouter.ai به Settings › API Keys › Create بروید، کلید را کپی کنید (با «sk-or-» شروع می‌شود) و پایین بچسبانید.",
              "Oder erstellen Sie selbst einen Schlüssel: Auf openrouter.ai unter Settings › API Keys › Create, Schlüssel kopieren (er beginnt mit „sk-or-“) und unten einfügen.",
              "Ou créez une clé vous-même : sur openrouter.ai, ouvrez Settings › API Keys › Create, copiez la clé (elle commence par « sk-or- ») et collez-la ci-dessous.",
              "O cree una clave usted mismo: en openrouter.ai abra Settings › API Keys › Create, copie la clave (empieza por «sk-or-») y péguela abajo."),
            T("Models whose name ends in “:free” cost nothing, within daily limits. For the others, buy credits under Settings › Credits.",
              "مدل‌هایی که نامشان به «:free» ختم می‌شود، با سقف روزانه رایگان‌اند. برای بقیه، در Settings › Credits اعتبار بخرید.",
              "Modelle, deren Name auf „:free“ endet, kosten nichts (mit Tageslimits). Für die anderen kaufen Sie Guthaben unter Settings › Credits.",
              "Les modèles dont le nom se termine par « :free » sont gratuits, dans des limites quotidiennes. Pour les autres, achetez des crédits dans Settings › Credits.",
              "Los modelos cuyo nombre termina en «:free» no cuestan nada, con límites diarios. Para los demás, compre créditos en Settings › Credits."),
        ],
        links: [
            Link(title: T("API keys", "کلیدهای API", "API-Schlüssel", "Clés API", "Claves de API"), url: "https://openrouter.ai/settings/keys"),
            Link(title: T("Credits", "اعتبار", "Guthaben", "Crédits", "Créditos"), url: "https://openrouter.ai/settings/credits"),
            Link(title: T("Free models", "مدل‌های رایگان", "Kostenlose Modelle", "Modèles gratuits", "Modelos gratuitos"),
                 url: "https://openrouter.ai/models?max_price=0"),
        ],
        note: T("Free models have tight daily limits, and the companies behind them may use what you send.",
                "مدل‌های رایگان سقف روزانهٔ کمی دارند و ممکن است شرکت‌های پشتشان از آنچه می‌فرستید استفاده کنند.",
                "Kostenlose Modelle haben enge Tageslimits, und die Firmen dahinter dürfen Ihre Anfragen unter Umständen nutzen.",
                "Les modèles gratuits ont des limites quotidiennes strictes, et les entreprises qui les fournissent peuvent utiliser ce que vous envoyez.",
                "Los modelos gratuitos tienen límites diarios estrictos, y las empresas que los ofrecen pueden usar lo que envía."),
        keyPrefix: "sk-or-")

    // MARK: Groq

    static let groq = AIGuide(
        id: "groq", name: "Groq", preset: "Groq", icon: "bolt.fill", badges: [.free],
        summary: T("Very fast open models with a free tier – no card needed to start.",
                   "مدل‌های باز بسیار سریع با سطح رایگان؛ برای شروع کارت بانکی لازم نیست.",
                   "Sehr schnelle offene Modelle mit kostenlosem Kontingent – zum Start keine Karte nötig.",
                   "Des modèles ouverts très rapides avec une offre gratuite – pas de carte pour commencer.",
                   "Modelos abiertos muy rápidos con nivel gratuito; no hace falta tarjeta para empezar."),
        steps: [
            T("Open the Groq console (link below) and sign up with Google, GitHub or e-mail.",
              "کنسول Groq را باز کنید (پیوند پایین) و با گوگل، GitHub یا ایمیل ثبت‌نام کنید.",
              "Öffnen Sie die Groq-Konsole (Link unten) und registrieren Sie sich mit Google, GitHub oder E-Mail.",
              "Ouvrez la console Groq (lien ci-dessous) et inscrivez-vous avec Google, GitHub ou un e-mail.",
              "Abra la consola de Groq (enlace abajo) y regístrese con Google, GitHub o correo."),
            T("Open “API Keys” and click “Create API Key”. Name it, for example, Nameh.",
              "به «API Keys» بروید و «Create API Key» را بزنید. یک نام بدهید، مثلاً Nameh.",
              "Öffnen Sie „API Keys“ und klicken Sie auf „Create API Key“. Geben Sie ihm einen Namen, zum Beispiel Nameh.",
              "Ouvrez « API Keys » et cliquez sur « Create API Key ». Donnez-lui un nom, par exemple Nameh.",
              "Abra «API Keys» y haga clic en «Create API Key». Póngale un nombre, por ejemplo Nameh."),
            T("Copy the key (it starts with “gsk_”). It is shown only once.",
              "کلید را کپی کنید (با «gsk_» شروع می‌شود). فقط یک بار نشان داده می‌شود.",
              "Kopieren Sie den Schlüssel (er beginnt mit „gsk_“). Er wird nur einmal angezeigt.",
              "Copiez la clé (elle commence par « gsk_ »). Elle n’est affichée qu’une fois.",
              "Copie la clave (empieza por «gsk_»). Solo se muestra una vez."),
            T("Paste it below and tap “Connect”.",
              "آن را پایین بچسبانید و «وصل شو» را بزنید.",
              "Fügen Sie ihn unten ein und tippen Sie auf „Verbinden“.",
              "Collez-la ci-dessous et touchez « Connecter ».",
              "Péguela abajo y toque «Conectar»."),
        ],
        links: [
            Link(title: T("API keys", "کلیدهای API", "API-Schlüssel", "Clés API", "Claves de API"), url: "https://console.groq.com/keys"),
            Link(title: T("Free limits", "سقف رایگان", "Kostenlose Limits", "Limites gratuites", "Límites gratuitos"),
                 url: "https://console.groq.com/settings/limits"),
            Link(title: T("Prices", "قیمت‌ها", "Preise", "Prix", "Precios"), url: "https://groq.com/pricing"),
        ],
        note: T("The free limits differ from model to model; the console shows them under Limits.",
                "سقف رایگان برای هر مدل فرق می‌کند؛ کنسول آن را در بخش Limits نشان می‌دهد.",
                "Die kostenlosen Limits unterscheiden sich je Modell; die Konsole zeigt sie unter „Limits“.",
                "Les limites gratuites varient selon le modèle ; la console les affiche sous « Limits ».",
                "Los límites gratuitos varían según el modelo; la consola los muestra en «Limits»."),
        keyPrefix: "gsk_")

    // MARK: Mistral

    static let mistral = AIGuide(
        id: "mistral", name: "Mistral", preset: "Mistral", icon: "wind", badges: [.free],
        summary: T("A European provider (France) with a free plan for trying it out.",
                   "یک ارائه‌دهندهٔ اروپایی (فرانسه) با طرح رایگان برای امتحان کردن.",
                   "Ein europäischer Anbieter (Frankreich) mit einem kostenlosen Tarif zum Ausprobieren.",
                   "Un fournisseur européen (France) avec une offre gratuite pour essayer.",
                   "Un proveedor europeo (Francia) con un plan gratuito para probar."),
        steps: [
            T("Open the Mistral console (link below) and create an account.",
              "کنسول Mistral را باز کنید (پیوند پایین) و حساب بسازید.",
              "Öffnen Sie die Mistral-Konsole (Link unten) und legen Sie ein Konto an.",
              "Ouvrez la console Mistral (lien ci-dessous) et créez un compte.",
              "Abra la consola de Mistral (enlace abajo) y cree una cuenta."),
            T("Choose a plan: “Experiment” is free (your phone number is checked); “Scale” is pay as you go.",
              "یک طرح انتخاب کنید: «Experiment» رایگان است (شمارهٔ تلفن بررسی می‌شود)؛ «Scale» بر اساس مصرف پولی است.",
              "Wählen Sie einen Tarif: „Experiment“ ist kostenlos (Ihre Telefonnummer wird geprüft), „Scale“ wird nach Nutzung bezahlt.",
              "Choisissez une offre : « Experiment » est gratuite (votre numéro de téléphone est vérifié) ; « Scale » est payée à l’usage.",
              "Elija un plan: «Experiment» es gratuito (se verifica su número de teléfono); «Scale» se paga por uso."),
            T("Open “API Keys”, click “Create new key” and copy it. It is shown only once.",
              "به «API Keys» بروید، «Create new key» را بزنید و کلید را کپی کنید. فقط یک بار نشان داده می‌شود.",
              "Öffnen Sie „API Keys“, klicken Sie auf „Create new key“ und kopieren Sie ihn. Er wird nur einmal angezeigt.",
              "Ouvrez « API Keys », cliquez sur « Create new key » et copiez-la. Elle n’est affichée qu’une fois.",
              "Abra «API Keys», haga clic en «Create new key» y cópiela. Solo se muestra una vez."),
            T("Paste it below and tap “Connect”.",
              "آن را پایین بچسبانید و «وصل شو» را بزنید.",
              "Fügen Sie ihn unten ein und tippen Sie auf „Verbinden“.",
              "Collez-la ci-dessous et touchez « Connecter ».",
              "Péguela abajo y toque «Conectar»."),
        ],
        links: [
            Link(title: T("API keys", "کلیدهای API", "API-Schlüssel", "Clés API", "Claves de API"), url: "https://console.mistral.ai/api-keys"),
            Link(title: T("Plans and prices", "طرح‌ها و قیمت‌ها", "Tarife und Preise", "Offres et prix", "Planes y precios"),
                 url: "https://mistral.ai/pricing#api-pricing"),
        ],
        note: T("On the free Experiment plan Mistral may use your requests to train its models.",
                "در طرح رایگان Experiment ممکن است Mistral از درخواست‌های شما برای آموزش مدل‌هایش استفاده کند.",
                "Im kostenlosen Experiment-Tarif darf Mistral Ihre Anfragen zum Trainieren seiner Modelle nutzen.",
                "Avec l’offre gratuite Experiment, Mistral peut utiliser vos requêtes pour entraîner ses modèles.",
                "En el plan gratuito Experiment, Mistral puede usar sus solicitudes para entrenar sus modelos."),
        keyPrefix: nil)

    // MARK: OpenAI

    static let openAI = AIGuide(
        id: "openai", name: "OpenAI", preset: "OpenAI", icon: "circle.hexagonpath", badges: [.paid],
        summary: T("The models behind ChatGPT. Paid by use; a ChatGPT subscription does not include the API.",
                   "مدل‌های پشت ChatGPT. بر اساس مصرف پولی است؛ اشتراک ChatGPT شامل API نمی‌شود.",
                   "Die Modelle hinter ChatGPT. Bezahlt nach Nutzung; ein ChatGPT-Abo enthält die API nicht.",
                   "Les modèles derrière ChatGPT. Payés à l’usage ; un abonnement ChatGPT n’inclut pas l’API.",
                   "Los modelos detrás de ChatGPT. Se pagan por uso; una suscripción a ChatGPT no incluye la API."),
        steps: [
            T("Open the OpenAI platform (link below) and sign in – your ChatGPT login works.",
              "پلتفرم OpenAI را باز کنید (پیوند پایین) و وارد شوید؛ با همان ورود ChatGPT هم می‌شود.",
              "Öffnen Sie die OpenAI-Plattform (Link unten) und melden Sie sich an – Ihr ChatGPT-Login funktioniert.",
              "Ouvrez la plateforme OpenAI (lien ci-dessous) et connectez-vous – votre identifiant ChatGPT fonctionne.",
              "Abra la plataforma de OpenAI (enlace abajo) e inicie sesión; su acceso de ChatGPT sirve."),
            T("Under Settings › Billing add a payment method and buy credit – a few dollars are enough to start.",
              "در Settings › Billing یک روش پرداخت اضافه کنید و اعتبار بخرید؛ چند دلار برای شروع کافی است.",
              "Fügen Sie unter Settings › Billing eine Zahlungsmethode hinzu und kaufen Sie Guthaben – ein paar Dollar reichen für den Anfang.",
              "Dans Settings › Billing, ajoutez un moyen de paiement et achetez du crédit – quelques dollars suffisent pour commencer.",
              "En Settings › Billing añada un método de pago y compre crédito; unos pocos dólares bastan para empezar."),
            T("Open “API keys” and click “Create new secret key”. Name it Nameh.",
              "به «API keys» بروید و «Create new secret key» را بزنید. نامش را Nameh بگذارید.",
              "Öffnen Sie „API keys“ und klicken Sie auf „Create new secret key“. Nennen Sie ihn Nameh.",
              "Ouvrez « API keys » et cliquez sur « Create new secret key ». Nommez-la Nameh.",
              "Abra «API keys» y haga clic en «Create new secret key». Llámela Nameh."),
            T("Copy the key (it starts with “sk-”). It is shown only once.",
              "کلید را کپی کنید (با «sk-» شروع می‌شود). فقط یک بار نشان داده می‌شود.",
              "Kopieren Sie den Schlüssel (er beginnt mit „sk-“). Er wird nur einmal angezeigt.",
              "Copiez la clé (elle commence par « sk- »). Elle n’est affichée qu’une fois.",
              "Copie la clave (empieza por «sk-»). Solo se muestra una vez."),
            T("Paste it below and tap “Connect”.",
              "آن را پایین بچسبانید و «وصل شو» را بزنید.",
              "Fügen Sie ihn unten ein und tippen Sie auf „Verbinden“.",
              "Collez-la ci-dessous et touchez « Connecter ».",
              "Péguela abajo y toque «Conectar»."),
        ],
        links: [
            Link(title: T("API keys", "کلیدهای API", "API-Schlüssel", "Clés API", "Claves de API"), url: "https://platform.openai.com/api-keys"),
            Link(title: T("Billing", "پرداخت", "Abrechnung", "Facturation", "Facturación"),
                 url: "https://platform.openai.com/settings/organization/billing/overview"),
            Link(title: T("Prices", "قیمت‌ها", "Preise", "Prix", "Precios"), url: "https://openai.com/api/pricing/"),
        ],
        note: nil,
        keyPrefix: "sk-")

    // MARK: Anthropic Claude

    static let claude = AIGuide(
        id: "claude", name: "Anthropic Claude", preset: "Claude", icon: "asterisk", badges: [.paid],
        summary: T("Claude models. Paid by use; Claude Pro and Max do not include the API.",
                   "مدل‌های Claude. بر اساس مصرف پولی است؛ Claude Pro و Max شامل API نمی‌شوند.",
                   "Die Claude-Modelle. Bezahlt nach Nutzung; Claude Pro und Max enthalten die API nicht.",
                   "Les modèles Claude. Payés à l’usage ; Claude Pro et Max n’incluent pas l’API.",
                   "Los modelos Claude. Se pagan por uso; Claude Pro y Max no incluyen la API."),
        steps: [
            T("Open the Claude Console (link below) and create an account or sign in.",
              "Claude Console را باز کنید (پیوند پایین) و حساب بسازید یا وارد شوید.",
              "Öffnen Sie die Claude Console (Link unten) und legen Sie ein Konto an oder melden Sie sich an.",
              "Ouvrez la Claude Console (lien ci-dessous) et créez un compte ou connectez-vous.",
              "Abra la Claude Console (enlace abajo) y cree una cuenta o inicie sesión."),
            T("Under Settings › Billing buy credits – a few dollars are enough to start.",
              "در Settings › Billing اعتبار بخرید؛ چند دلار برای شروع کافی است.",
              "Kaufen Sie unter Settings › Billing Guthaben – ein paar Dollar reichen für den Anfang.",
              "Dans Settings › Billing, achetez des crédits – quelques dollars suffisent pour commencer.",
              "En Settings › Billing compre créditos; unos pocos dólares bastan para empezar."),
            T("Open Settings › API keys and click “Create key”. Name it Nameh.",
              "به Settings › API keys بروید و «Create key» را بزنید. نامش را Nameh بگذارید.",
              "Öffnen Sie Settings › API keys und klicken Sie auf „Create key“. Nennen Sie ihn Nameh.",
              "Ouvrez Settings › API keys et cliquez sur « Create key ». Nommez-la Nameh.",
              "Abra Settings › API keys y haga clic en «Create key». Llámela Nameh."),
            T("Copy the key (it starts with “sk-ant-”). It is shown only once.",
              "کلید را کپی کنید (با «sk-ant-» شروع می‌شود). فقط یک بار نشان داده می‌شود.",
              "Kopieren Sie den Schlüssel (er beginnt mit „sk-ant-“). Er wird nur einmal angezeigt.",
              "Copiez la clé (elle commence par « sk-ant- »). Elle n’est affichée qu’une fois.",
              "Copie la clave (empieza por «sk-ant-»). Solo se muestra una vez."),
            T("Paste it below and tap “Connect”.",
              "آن را پایین بچسبانید و «وصل شو» را بزنید.",
              "Fügen Sie ihn unten ein und tippen Sie auf „Verbinden“.",
              "Collez-la ci-dessous et touchez « Connecter ».",
              "Péguela abajo y toque «Conectar»."),
        ],
        links: [
            Link(title: T("API keys", "کلیدهای API", "API-Schlüssel", "Clés API", "Claves de API"), url: "https://platform.claude.com/settings/keys"),
            Link(title: T("Billing", "پرداخت", "Abrechnung", "Facturation", "Facturación"), url: "https://platform.claude.com/settings/billing"),
            Link(title: T("Guide by Anthropic", "راهنمای Anthropic", "Anleitung von Anthropic", "Guide d’Anthropic", "Guía de Anthropic"),
                 url: "https://platform.claude.com/docs/en/get-api-key"),
        ],
        note: nil,
        keyPrefix: "sk-ant-")

    // MARK: DeepSeek

    static let deepSeek = AIGuide(
        id: "deepseek", name: "DeepSeek", preset: "DeepSeek", icon: "water.waves", badges: [.paid],
        summary: T("Strong models at a very low price, paid from a prepaid balance.",
                   "مدل‌های قوی با قیمت بسیار پایین که از اعتبار پیش‌پرداخت کم می‌شود.",
                   "Starke Modelle zu sehr niedrigem Preis, bezahlt aus einem vorab aufgeladenen Guthaben.",
                   "Des modèles performants à très bas prix, payés à partir d’un solde prépayé.",
                   "Modelos potentes a un precio muy bajo, pagados con un saldo prepago."),
        steps: [
            T("Open the DeepSeek platform (link below) and sign up.",
              "پلتفرم DeepSeek را باز کنید (پیوند پایین) و ثبت‌نام کنید.",
              "Öffnen Sie die DeepSeek-Plattform (Link unten) und registrieren Sie sich.",
              "Ouvrez la plateforme DeepSeek (lien ci-dessous) et inscrivez-vous.",
              "Abra la plataforma de DeepSeek (enlace abajo) y regístrese."),
            T("Under “Top up” add some balance (PayPal or card) – a few dollars last a long time.",
              "در «Top up» کمی اعتبار اضافه کنید (PayPal یا کارت)؛ چند دلار مدت زیادی کافی است.",
              "Laden Sie unter „Top up“ etwas Guthaben auf (PayPal oder Karte) – ein paar Dollar reichen lange.",
              "Dans « Top up », ajoutez un peu de solde (PayPal ou carte) – quelques dollars durent longtemps.",
              "En «Top up» añada algo de saldo (PayPal o tarjeta); unos pocos dólares duran mucho."),
            T("Open “API keys”, click “Create new API key” and copy it. It is shown only once.",
              "به «API keys» بروید، «Create new API key» را بزنید و کلید را کپی کنید. فقط یک بار نشان داده می‌شود.",
              "Öffnen Sie „API keys“, klicken Sie auf „Create new API key“ und kopieren Sie ihn. Er wird nur einmal angezeigt.",
              "Ouvrez « API keys », cliquez sur « Create new API key » et copiez-la. Elle n’est affichée qu’une fois.",
              "Abra «API keys», haga clic en «Create new API key» y cópiela. Solo se muestra una vez."),
            T("Paste it below and tap “Connect”.",
              "آن را پایین بچسبانید و «وصل شو» را بزنید.",
              "Fügen Sie ihn unten ein und tippen Sie auf „Verbinden“.",
              "Collez-la ci-dessous et touchez « Connecter ».",
              "Péguela abajo y toque «Conectar»."),
        ],
        links: [
            Link(title: T("API keys", "کلیدهای API", "API-Schlüssel", "Clés API", "Claves de API"), url: "https://platform.deepseek.com/api_keys"),
            Link(title: T("Top up", "افزایش اعتبار", "Guthaben aufladen", "Recharger", "Recargar"), url: "https://platform.deepseek.com/top_up"),
            Link(title: T("Prices", "قیمت‌ها", "Preise", "Prix", "Precios"), url: "https://api-docs.deepseek.com/quick_start/pricing"),
        ],
        note: T("DeepSeek processes data in China. Read its privacy policy before you send personal e-mails.",
                "DeepSeek داده‌ها را در چین پردازش می‌کند. پیش از فرستادن ایمیل‌های شخصی، سیاست حریم خصوصی آن را بخوانید.",
                "DeepSeek verarbeitet Daten in China. Lesen Sie die Datenschutzrichtlinie, bevor Sie persönliche E-Mails senden.",
                "DeepSeek traite les données en Chine. Lisez sa politique de confidentialité avant d’envoyer des e-mails personnels.",
                "DeepSeek trata los datos en China. Lea su política de privacidad antes de enviar correos personales."),
        keyPrefix: "sk-")

    // MARK: xAI

    static let xAI = AIGuide(
        id: "xai", name: "xAI Grok", preset: "xAI Grok", icon: "xmark.octagon", badges: [.paid],
        summary: T("The Grok models from xAI, paid by use.",
                   "مدل‌های Grok از xAI، بر اساس مصرف.",
                   "Die Grok-Modelle von xAI, bezahlt nach Nutzung.",
                   "Les modèles Grok de xAI, payés à l’usage.",
                   "Los modelos Grok de xAI, de pago por uso."),
        steps: [
            T("Open the xAI console (link below) and sign in with your X account, Google or e-mail.",
              "کنسول xAI را باز کنید (پیوند پایین) و با حساب X، گوگل یا ایمیل وارد شوید.",
              "Öffnen Sie die xAI-Konsole (Link unten) und melden Sie sich mit Ihrem X-Konto, Google oder E-Mail an.",
              "Ouvrez la console xAI (lien ci-dessous) et connectez-vous avec votre compte X, Google ou un e-mail.",
              "Abra la consola de xAI (enlace abajo) e inicie sesión con su cuenta de X, Google o correo."),
            T("Add credits under Billing.",
              "در Billing اعتبار اضافه کنید.",
              "Laden Sie unter „Billing“ Guthaben auf.",
              "Ajoutez des crédits dans « Billing ».",
              "Añada créditos en «Billing»."),
            T("Open “API Keys”, click “Create API key” and copy it (it starts with “xai-”).",
              "به «API Keys» بروید، «Create API key» را بزنید و کلید را کپی کنید (با «xai-» شروع می‌شود).",
              "Öffnen Sie „API Keys“, klicken Sie auf „Create API key“ und kopieren Sie ihn (er beginnt mit „xai-“).",
              "Ouvrez « API Keys », cliquez sur « Create API key » et copiez-la (elle commence par « xai- »).",
              "Abra «API Keys», haga clic en «Create API key» y cópiela (empieza por «xai-»)."),
            T("Paste it below and tap “Connect”.",
              "آن را پایین بچسبانید و «وصل شو» را بزنید.",
              "Fügen Sie ihn unten ein und tippen Sie auf „Verbinden“.",
              "Collez-la ci-dessous et touchez « Connecter ».",
              "Péguela abajo y toque «Conectar»."),
        ],
        links: [
            Link(title: T("xAI console", "کنسول xAI", "xAI-Konsole", "Console xAI", "Consola de xAI"), url: "https://console.x.ai"),
            Link(title: T("Models and prices", "مدل‌ها و قیمت‌ها", "Modelle und Preise", "Modèles et prix", "Modelos y precios"),
                 url: "https://docs.x.ai/docs/models"),
        ],
        note: nil,
        keyPrefix: "xai-")

    // MARK: Apple Intelligence

    static let apple = AIGuide(
        id: "apple", name: "Apple Intelligence", preset: "Apple Intelligence", icon: "apple.logo", badges: [.free, .noKey, .local],
        summary: T("Runs on this device: free, private, no account.",
                   "روی همین دستگاه اجرا می‌شود: رایگان، خصوصی، بدون حساب.",
                   "Läuft auf diesem Gerät: kostenlos, privat, ohne Konto.",
                   "Fonctionne sur cet appareil : gratuit, privé, sans compte.",
                   "Funciona en este dispositivo: gratis, privado y sin cuenta."),
        steps: [
            T("Needs iOS 26 or macOS 26 on a device with Apple Intelligence (iPhone 15 Pro or newer, iPads and Macs with an M chip).",
              "به iOS 26 یا macOS 26 روی دستگاهی با Apple Intelligence نیاز دارد (آیفون ۱۵ پرو یا جدیدتر، آیپد و مک با تراشهٔ M).",
              "Benötigt iOS 26 oder macOS 26 auf einem Gerät mit Apple Intelligence (iPhone 15 Pro oder neuer, iPads und Macs mit M-Chip).",
              "Nécessite iOS 26 ou macOS 26 sur un appareil compatible Apple Intelligence (iPhone 15 Pro ou plus récent, iPad et Mac avec puce M).",
              "Necesita iOS 26 o macOS 26 en un dispositivo con Apple Intelligence (iPhone 15 Pro o posterior, iPad y Mac con chip M)."),
            T("Turn it on in the system settings under Apple Intelligence & Siri; the model is downloaded once.",
              "آن را در تنظیمات سیستم، بخش Apple Intelligence & Siri روشن کنید؛ مدل یک بار دانلود می‌شود.",
              "Schalten Sie es in den Systemeinstellungen unter „Apple Intelligence & Siri“ ein; das Modell wird einmal geladen.",
              "Activez-la dans les réglages du système, sous « Apple Intelligence et Siri » ; le modèle est téléchargé une fois.",
              "Actívela en los ajustes del sistema, en «Apple Intelligence y Siri»; el modelo se descarga una vez."),
            T("Tap “Use Apple Intelligence” below.",
              "پایین «استفاده از Apple Intelligence» را بزنید.",
              "Tippen Sie unten auf „Apple Intelligence verwenden“.",
              "Touchez « Utiliser Apple Intelligence » ci-dessous.",
              "Toque «Usar Apple Intelligence» abajo."),
        ],
        links: [
            Link(title: T("About Apple Intelligence", "دربارهٔ Apple Intelligence", "Über Apple Intelligence", "À propos d’Apple Intelligence",
                          "Acerca de Apple Intelligence"),
                 url: "https://www.apple.com/apple-intelligence/"),
        ],
        note: T("The on-device model is smaller than the cloud models: good for short tasks, weaker for long e-mails, and it may not understand Persian well yet.",
                "مدل روی دستگاه از مدل‌های ابری کوچک‌تر است: برای کارهای کوتاه خوب است، برای ایمیل‌های بلند ضعیف‌تر، و ممکن است هنوز فارسی را خوب نفهمد.",
                "Das Modell auf dem Gerät ist kleiner als die Cloud-Modelle: gut für kurze Aufgaben, schwächer bei langen E-Mails, und es versteht Persisch vielleicht noch nicht gut.",
                "Le modèle sur l’appareil est plus petit que les modèles en ligne : bien pour les tâches courtes, plus faible pour les longs e-mails, et il ne comprend peut-être pas encore bien le persan.",
                "El modelo del dispositivo es más pequeño que los de la nube: bueno para tareas cortas, más débil con correos largos, y puede que aún no entienda bien el persa."),
        keyPrefix: nil)

    // MARK: Local server

    static let local = AIGuide(
        id: "local", name: "Ollama / LM Studio", preset: "Ollama / LM Studio (local)", icon: "desktopcomputer", badges: [.free, .noKey, .local],
        summary: T("A model on a computer in your own network: free and private, but it needs a fairly strong computer.",
                   "یک مدل روی کامپیوتری در شبکهٔ خودتان: رایگان و خصوصی، اما کامپیوتر نسبتاً قوی می‌خواهد.",
                   "Ein Modell auf einem Computer in Ihrem eigenen Netz: kostenlos und privat, braucht aber einen recht starken Computer.",
                   "Un modèle sur un ordinateur de votre réseau : gratuit et privé, mais il faut un ordinateur assez puissant.",
                   "Un modelo en un ordenador de su propia red: gratis y privado, pero necesita un ordenador bastante potente."),
        steps: [
            T("Install Ollama or LM Studio (links below) on a computer in the same Wi-Fi as this device.",
              "Ollama یا LM Studio را (پیوندهای پایین) روی کامپیوتری نصب کنید که به همان Wi-Fi این دستگاه وصل است.",
              "Installieren Sie Ollama oder LM Studio (Links unten) auf einem Computer im selben WLAN wie dieses Gerät.",
              "Installez Ollama ou LM Studio (liens ci-dessous) sur un ordinateur du même Wi-Fi que cet appareil.",
              "Instale Ollama o LM Studio (enlaces abajo) en un ordenador de la misma wifi que este dispositivo."),
            T("Download a model – in Ollama, for example, with “ollama pull llama3.1” in Terminal; in LM Studio search for a model and download it.",
              "یک مدل دانلود کنید؛ در Ollama مثلاً با دستور «ollama pull llama3.1» در ترمینال، و در LM Studio با جستجو و دانلود یک مدل.",
              "Laden Sie ein Modell – in Ollama zum Beispiel mit „ollama pull llama3.1“ im Terminal, in LM Studio über die Suche.",
              "Téléchargez un modèle – dans Ollama par exemple avec « ollama pull llama3.1 » dans le Terminal ; dans LM Studio, cherchez un modèle et téléchargez-le.",
              "Descargue un modelo: en Ollama, por ejemplo, con «ollama pull llama3.1» en Terminal; en LM Studio busque un modelo y descárguelo."),
            T("Allow access from the network: start Ollama with OLLAMA_HOST=0.0.0.0; in LM Studio open Developer, start the server and turn on “Serve on local network”.",
              "دسترسی از شبکه را باز کنید: Ollama را با OLLAMA_HOST=0.0.0.0 اجرا کنید؛ در LM Studio بخش Developer را باز کنید، سرور را روشن کنید و «Serve on local network» را فعال کنید.",
              "Erlauben Sie den Zugriff aus dem Netz: Starten Sie Ollama mit OLLAMA_HOST=0.0.0.0; in LM Studio unter „Developer“ den Server starten und „Serve on local network“ einschalten.",
              "Autorisez l’accès depuis le réseau : lancez Ollama avec OLLAMA_HOST=0.0.0.0 ; dans LM Studio, ouvrez Developer, démarrez le serveur et activez « Serve on local network ».",
              "Permita el acceso desde la red: inicie Ollama con OLLAMA_HOST=0.0.0.0; en LM Studio abra Developer, inicie el servidor y active «Serve on local network»."),
            T("Below, enter the computer’s address – for example http://192.168.1.20:11434/v1 (LM Studio uses port 1234) – and tap “Connect”.",
              "پایین نشانی کامپیوتر را وارد کنید (مثلاً http://192.168.1.20:11434/v1؛ LM Studio از درگاه 1234 استفاده می‌کند) و «وصل شو» را بزنید.",
              "Geben Sie unten die Adresse des Computers ein – zum Beispiel http://192.168.1.20:11434/v1 (LM Studio nutzt Port 1234) – und tippen Sie auf „Verbinden“.",
              "Saisissez ci-dessous l’adresse de l’ordinateur – par exemple http://192.168.1.20:11434/v1 (LM Studio utilise le port 1234) – et touchez « Connecter ».",
              "Abajo, escriba la dirección del ordenador (por ejemplo http://192.168.1.20:11434/v1; LM Studio usa el puerto 1234) y toque «Conectar»."),
        ],
        links: [
            Link(title: T("Download Ollama", "دانلود Ollama", "Ollama laden", "Télécharger Ollama", "Descargar Ollama"), url: "https://ollama.com/download"),
            Link(title: T("Download LM Studio", "دانلود LM Studio", "LM Studio laden", "Télécharger LM Studio", "Descargar LM Studio"),
                 url: "https://lmstudio.ai"),
            Link(title: T("Ollama in the network (FAQ)", "Ollama در شبکه (پرسش‌های رایج)", "Ollama im Netzwerk (FAQ)",
                          "Ollama sur le réseau (FAQ)", "Ollama en la red (FAQ)"),
                 url: "https://github.com/ollama/ollama/blob/main/docs/faq.md"),
        ],
        note: T("The device asks for permission to find devices in the local network the first time – allow it.",
                "دستگاه بار اول برای پیدا کردن دستگاه‌های شبکهٔ محلی اجازه می‌خواهد؛ اجازه بدهید.",
                "Das Gerät fragt beim ersten Mal nach der Erlaubnis, Geräte im lokalen Netzwerk zu finden – erlauben Sie es.",
                "L’appareil demande la première fois l’autorisation de trouver des appareils sur le réseau local – autorisez-la.",
                "La primera vez, el dispositivo pide permiso para buscar dispositivos en la red local: permítalo."),
        keyPrefix: nil)
}
