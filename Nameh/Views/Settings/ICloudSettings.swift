import SwiftUI

/// The words used wherever iCloud is offered: it is Apple's service, Nameh has no server.
enum ICloudCopy {
    static let apple = LocalizedText(
        en: "Sync and iCloud backups are provided by Apple’s iCloud service. Your data goes from your device straight into your own iCloud account and from there to your other devices; the content is stored encrypted. Nameh has no server of its own, so your data is never stored on any server of ours – not even for a moment. You can turn this on or off at any time here, or in the Settings app › [your name] › iCloud.",
        fa: "همگام‌سازی و پشتیبان در iCloud را سرویس iCloud اپل فراهم می‌کند. داده‌های شما مستقیماً از دستگاهتان به حساب iCloud خودتان می‌رود و از آنجا به دستگاه‌های دیگرتان می‌رسد؛ محتوا رمزگذاری‌شده نگه داشته می‌شود. «نامه» هیچ سروری از خودش ندارد، پس داده‌های شما هرگز، حتی برای یک لحظه، روی سروری از ما ذخیره نمی‌شود. هر وقت بخواهید می‌توانید این قابلیت را همین‌جا یا در برنامهٔ Settings › [نام شما] › iCloud روشن یا خاموش کنید.",
        de: "Synchronisierung und iCloud-Backups werden von Apples iCloud-Dienst bereitgestellt. Deine Daten gehen direkt von deinem Gerät in deinen eigenen iCloud-Account und von dort zu deinen anderen Geräten; der Inhalt wird verschlüsselt gespeichert. Nameh hat keinen eigenen Server, deine Daten werden also nie auf einem Server von uns gespeichert – nicht einmal kurz. Du kannst das jederzeit hier ein- oder ausschalten oder in der App Einstellungen › [dein Name] › iCloud.",
        fr: "La synchronisation et les sauvegardes iCloud sont fournies par le service iCloud d’Apple. Vos données vont directement de votre appareil vers votre propre compte iCloud, puis vers vos autres appareils ; le contenu y est conservé chiffré. Nameh n’a aucun serveur à lui : vos données ne sont donc jamais enregistrées sur un serveur à nous, pas même un instant. Vous pouvez activer ou désactiver cette fonction à tout moment ici, ou dans l’app Réglages › [votre nom] › iCloud.",
        es: "La sincronización y las copias en iCloud las ofrece el servicio iCloud de Apple. Tus datos van directamente desde tu dispositivo a tu propia cuenta de iCloud y de allí a tus otros dispositivos; el contenido se guarda cifrado. Nameh no tiene ningún servidor propio, así que tus datos nunca se guardan en un servidor nuestro, ni siquiera un momento. Puedes activarlo o desactivarlo cuando quieras aquí o en la app Ajustes › [tu nombre] › iCloud.")

    static let withoutICloud = LocalizedText(
        en: "Without iCloud Nameh works fully: everything stays on this device, backups are saved on this device or in any folder you choose (Google Drive, Dropbox, OneDrive, a USB drive …), and a backup file can be restored on any device.",
        fa: "«نامه» بدون iCloud هم کاملاً کار می‌کند: همه‌چیز روی همین دستگاه می‌ماند، پشتیبان روی همین دستگاه یا در هر پوشه‌ای که انتخاب کنید (Google Drive، Dropbox، OneDrive، فلش USB و …) ذخیره می‌شود و فایل پشتیبان را روی هر دستگاهی می‌توان بازگرداند.",
        de: "Ohne iCloud funktioniert Nameh vollständig: Alles bleibt auf diesem Gerät, Backups werden auf diesem Gerät oder in einem beliebigen Ordner gespeichert (Google Drive, Dropbox, OneDrive, ein USB-Stick …), und eine Backup-Datei lässt sich auf jedem Gerät wiederherstellen.",
        fr: "Sans iCloud, Nameh fonctionne entièrement : tout reste sur cet appareil, les sauvegardes sont enregistrées sur cet appareil ou dans le dossier de votre choix (Google Drive, Dropbox, OneDrive, une clé USB…), et un fichier de sauvegarde peut être restauré sur n’importe quel appareil.",
        es: "Sin iCloud, Nameh funciona por completo: todo se queda en este dispositivo, las copias se guardan en este dispositivo o en la carpeta que elijas (Google Drive, Dropbox, OneDrive, un USB…) y un archivo de copia se puede restaurar en cualquier dispositivo.")

    static let whatSyncs = LocalizedText(
        en: "Synced: tasks, notes, reports and running timers, notes on e-mails, accounts (without passwords), settings, the AI memory and assistant chats. Your e-mails themselves are not copied to iCloud: they stay on your mail server and each device loads them from there.",
        fa: "همگام می‌شوند: کارها، یادداشت‌ها، گزارش‌ها و زمان‌سنج‌های در حال اجرا، یادداشت‌های روی ایمیل‌ها، حساب‌ها (بدون رمز)، تنظیمات، حافظهٔ AI و گفتگوهای دستیار. خود ایمیل‌ها به iCloud کپی نمی‌شوند: روی سرور ایمیل شما می‌مانند و هر دستگاه آن‌ها را از همان‌جا می‌گیرد.",
        de: "Synchronisiert werden: Aufgaben, Notizen, Berichte und laufende Timer, Notizen zu E-Mails, Konten (ohne Passwörter), Einstellungen, das KI-Gedächtnis und Assistenten-Chats. Die E-Mails selbst werden nicht in iCloud kopiert: Sie bleiben auf deinem Mailserver, und jedes Gerät lädt sie von dort.",
        fr: "Sont synchronisés : tâches, notes, rapports et minuteurs en cours, notes sur les e-mails, comptes (sans mots de passe), réglages, la mémoire de l’IA et les conversations avec l’assistant. Les e-mails eux-mêmes ne sont pas copiés dans iCloud : ils restent sur votre serveur de messagerie et chaque appareil les charge depuis celui-ci.",
        es: "Se sincronizan: tareas, notas, informes y temporizadores en marcha, notas sobre correos, cuentas (sin contraseñas), ajustes, la memoria de la IA y los chats del asistente. Los correos en sí no se copian a iCloud: se quedan en tu servidor de correo y cada dispositivo los carga desde allí.")

    static let keychain = LocalizedText(
        en: "Passwords, sign-ins and API keys are kept in iCloud Keychain, Apple’s end-to-end encrypted keychain, so your other devices can use them without asking again. Off: they stay in the keychain of this device only. Turning it off keeps the copies already in iCloud Keychain for your other devices.",
        fa: "رمزها، ورودها و کلیدهای API در iCloud Keychain، جاکلیدی رمزگذاری‌شدهٔ سرتاسری اپل، نگه داشته می‌شوند تا دستگاه‌های دیگرتان بدون پرسیدن دوباره از آن‌ها استفاده کنند. خاموش: فقط در Keychain همین دستگاه می‌مانند. با خاموش کردن، نسخه‌هایی که از قبل در iCloud Keychain هستند برای دستگاه‌های دیگرتان باقی می‌مانند.",
        de: "Passwörter, Anmeldungen und API-Schlüssel liegen im iCloud-Schlüsselbund, Apples Ende-zu-Ende-verschlüsseltem Schlüsselbund, sodass deine anderen Geräte sie ohne erneute Eingabe nutzen. Aus: Sie bleiben nur im Schlüsselbund dieses Geräts. Beim Ausschalten bleiben die Kopien im iCloud-Schlüsselbund für deine anderen Geräte erhalten.",
        fr: "Les mots de passe, connexions et clés API sont conservés dans le trousseau iCloud, le trousseau chiffré de bout en bout d’Apple, pour que vos autres appareils puissent s’en servir sans les redemander. Désactivé : ils restent uniquement dans le trousseau de cet appareil. En le désactivant, les copies déjà présentes dans le trousseau iCloud restent pour vos autres appareils.",
        es: "Las contraseñas, inicios de sesión y claves de API se guardan en el llavero de iCloud, el llavero de Apple cifrado de extremo a extremo, para que tus otros dispositivos los usen sin volver a pedirlos. Desactivado: se quedan solo en el llavero de este dispositivo. Al desactivarlo, las copias que ya están en el llavero de iCloud se mantienen para tus otros dispositivos.")
}

/// Settings › iCloud: sync, iCloud Keychain and where backups go.
struct ICloudSettingsView: View {
    @Environment(SettingsStore.self) private var settings
    @Environment(\.theme) private var theme
    @State private var keychain = Keychain.syncsWithICloud
    @State private var confirmDelete = false
    private var sync: CloudSync { .shared }
    private var drive: CloudDrive { .shared }

    var body: some View {
        let code = settings.uiLanguageCode
        Form {
            Section {
                Label {
                    Text(verbatim: ICloudCopy.apple.resolved(code))
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "lock.icloud")
                        .foregroundStyle(theme.accent)
                }
                .font(.callout)
                .foregroundStyle(theme.text)
            }
            .listRowBackground(theme.surface)

            syncSection(code)

            Section {
                Toggle(isOn: Binding(get: { keychain }, set: { on in
                    Keychain.setSyncsWithICloud(on)
                    keychain = on
                })) {
                    Label("Passwords and API keys in iCloud Keychain", systemImage: "key.icloud")
                }
            } footer: {
                Text(verbatim: ICloudCopy.keychain.resolved(code))
            }
            .listRowBackground(theme.surface)

            BackupLocationSection()

            if sync.enabled, sync.status != .noAccount {
                Section {
                    Button(role: .destructive) { confirmDelete = true } label: {
                        Label("Delete Nameh’s data in iCloud…", systemImage: "icloud.slash")
                    }
                } footer: {
                    Text("Removes what Nameh synced from your iCloud account and turns sync off on all your devices. Nothing on your devices is deleted. Backups in iCloud Drive stay until you delete them.")
                }
                .listRowBackground(theme.surface)
            }

            Section {
                Text(verbatim: ICloudCopy.withoutICloud.resolved(code))
                    .font(.footnote)
                    .foregroundStyle(theme.secondaryText)
            }
            .listRowBackground(theme.surface)
        }
        .themedList(theme)
        .navigationTitle("iCloud")
        .confirmationDialog("Delete Nameh’s data in iCloud?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete from iCloud", role: .destructive) { Task { await sync.deleteDataInICloud() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Everything on your devices stays. Sync is turned off.")
        }
    }

    @ViewBuilder private func syncSection(_ code: String) -> some View {
        Section {
            if !ICloud.builtIn {
                Label("iCloud is not available in this version of Nameh yet.", systemImage: "icloud.slash")
                    .foregroundStyle(theme.secondaryText)
            } else {
                Toggle(isOn: Binding(get: { sync.enabled }, set: { sync.setEnabled($0) })) {
                    Label("Sync with iCloud", systemImage: "arrow.triangle.2.circlepath.icloud")
                }
                if sync.enabled {
                    statusRow
                    if let last = sync.lastSync {
                        LabeledContent("Last synced", value: settings.format(last))
                    }
                    Button {
                        Task { await sync.syncNow() }
                    } label: {
                        Label("Sync now", systemImage: "arrow.clockwise")
                    }
                    .disabled(sync.status == .syncing || sync.status == .starting || sync.status == .noAccount)
                }
                if let notice = sync.notice {
                    Label(notice, systemImage: "info.circle")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                }
                if !ICloud.signedIn {
                    Button {
                        ICloud.openSystemSettings()
                    } label: {
                        Label("Sign in to iCloud in Settings", systemImage: "gear")
                    }
                }
            }
        } header: {
            Text("Sync between your devices")
        } footer: {
            Text(verbatim: ICloudCopy.whatSyncs.resolved(code))
        }
        .listRowBackground(theme.surface)
    }

    @ViewBuilder private var statusRow: some View {
        switch sync.status {
        case .off, .notInBuild:
            EmptyView()
        case .noAccount:
            Label("Not signed in to iCloud on this device. Sync starts as soon as you sign in; until then everything stays on this device.", systemImage: "person.crop.circle.badge.questionmark")
                .font(.footnote)
                .foregroundStyle(.orange)
        case .starting, .syncing:
            HStack {
                ProgressView()
                Text("Syncing…").foregroundStyle(theme.secondaryText)
            }
        case .upToDate:
            Label("Up to date", systemImage: "checkmark.icloud")
                .foregroundStyle(.green)
        case .paused(let why):
            Label(why, systemImage: "pause.circle")
                .font(.footnote)
                .foregroundStyle(.orange)
        case .failed(let why):
            Label(why, systemImage: "exclamationmark.icloud")
                .font(.footnote)
                .foregroundStyle(.red)
        }
    }
}
