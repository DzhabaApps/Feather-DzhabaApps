// Fizer: subscription and ordinary user settings; installation credentials stay internal.
import SwiftUI
import NimbleViews
import Nuke

struct SettingsView: View {
	@ObservedObject private var reminders = SubscriptionReminders.shared
	@Environment(\.scenePhase) private var phase
	@ObservedObject private var access = FeatherAccessManager.shared
	var previewState: FeatherAccessState? = nil
	var previewExpiry: Date? = nil
	private var subscriptionStatus: String {
		switch previewState ?? access.state {
		case .active: return "Активна"
		case .expired: return "Истекла"
		case .disabled: return "Обратитесь в поддержку"
		case .verificationRequired: return "Нужна проверка через интернет"
		}
	}

	var body: some View {
		NBNavigationView(.localized("Settings")) {
			Form {
				NBSection("Моя подписка") {
					LabeledContent("Статус", value: subscriptionStatus)
					if let expiry = previewExpiry ?? access.expiresAt {
						LabeledContent((previewState ?? access.state) == .expired ? "Срок истёк" : "Действует до", value: SubscriptionPresentation.expiry(expiry))
					}
					if previewState == nil {
						Toggle(isOn: Binding(get: { reminders.enabled }, set: { value in
							Task { await reminders.setEnabled(value) }
						})) {
							VStack(alignment: .leading, spacing: 3) {
								Text("Напомнить об окончании")
								Text("За 7 дней и за сутки").font(.footnote).foregroundStyle(.secondary)
							}
						}
						.disabled(reminders.requesting)
						.task(id: phase) {
							if phase == .active { await reminders.checkPermission() }
						}
						if reminders.denied, let url = URL(string: UIApplication.openNotificationSettingsURLString) {
							Link("Разрешить уведомления в iOS", destination: url)
						} else if reminders.schedulingFailed {
							Text("Не удалось настроить напоминания. Попробуйте включить их ещё раз.").font(.footnote)
						}
					}
					Link("Продлить подписку", destination: SubscriptionPresentation.renewalURL)
					Link("Поддержка", destination: SubscriptionPresentation.supportURL)
				}
				Section {
					NavigationLink(destination: InstallationPreferencesView()) {
						Label(.localized("Installation"), systemImage: "arrow.down.circle")
					}
					NavigationLink(destination: StorageSettingsView()) {
						Label(.localized("Storage"), systemImage: "internaldrive")
					}
					NavigationLink(destination: FizerHelpView()) {
						Label(.localized("Help"), systemImage: "questionmark.circle")
					}
				}
				Section {
					NavigationLink(destination: AdvancedSettingsView()) {
						Label("Оформление", systemImage: "paintbrush")
					}
					NavigationLink(destination: AboutView()) {
						Label(.localized("About"), systemImage: "info.circle")
					}
				}
			}
		}
	}
}

struct InstallationPreferencesView: View {
    @StateObject private var manager = OptionsManager.shared
    var body: some View {
        NBList("Установка") {
            Section {
                Toggle("Удалять лишние файлы автоматически", isOn: $manager.options.post_deleteAppAfterSigned)
            } footer: { Text("Удаляем временные файлы после подготовки. Исходники для создания копий сохраняются. Управлять скачанными файлами можно в разделе «Хранилище».") }
        }
        .onChange(of: manager.options) { _ in manager.saveOptions() }
    }
}

struct AdvancedSettingsView: View {
    var body: some View {
        NBList("Оформление") {
            Section {
                NavigationLink(destination: AppearanceView()) { Label(.localized("Appearance"), systemImage: "paintbrush") }
                NavigationLink(destination: AppIconView()) { Label(.localized("App Icon"), systemImage: "app.badge") }
            }
        }
    }
}

struct StorageSettingsView: View {
    @State private var files = LocalStorageSnapshot()
    @ObservedObject private var game = GameDataDownload.shared
    @State private var freeSpace: Int64?
    private var dataBusy: Bool { game.working || game.verifying || game.installing }
    @State private var iconBytes: Int64 = 0
    @State private var action: CleanupAction?
    @State private var message = ""
    @State private var showMessage = false
    @ObservedObject private var downloads = DownloadManager.shared
    @ObservedObject private var repositoryInstaller = RepositoryInstallCoordinator.shared
    private var canClear: Bool { !downloads.isRestoring && downloads.downloads.isEmpty && !repositoryInstaller.isBusy && !dataBusy }
    private enum CleanupAction: String, Identifiable {
        case additional = "Удалить дополнительные файлы", apps = "Удалить скачанные файлы", work = "Удалить временные файлы", archives = "Удалить сохранённые архивы"
        var id: String { rawValue }
        var explanation: String {
            switch self {
            case .additional: return "Удалятся файл и распакованные данные внутри DR Store. Уже экспортированные в «Файлы» копии останутся. Для повторного экспорта потребуется загрузить файл заново."
            case .apps: return "Копии приложений в библиотеке будут удалены. Для повторной установки их нужно скачать заново. Приложения на iPhone, иконки магазина и подписка сохранятся."
            case .work: return "Будут удалены остатки подготовки и установки. Скачанные приложения, иконки магазина и подписка сохранятся."
            case .archives: return "Будут удалены архивы, сохранённые при экспорте из DR Store. Приложения на iPhone и файлы библиотеки сохранятся."
            }
        }
    }
    private func formatted(_ value: Int64) -> String { ByteCountFormatter.string(fromByteCount: value, countStyle: .file) }
    var body: some View {
        NBList(.localized("Storage")) {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Файлы DR Store").foregroundStyle(.secondary)
                    Text(formatted(files.total + iconBytes)).font(.largeTitle.bold()).monospacedDigit()
                    if let freeSpace { Text("На iPhone свободно " + formatted(freeSpace)).font(.footnote) }
                }
            } footer: { Text("Это файлы внутри DR Store. Установленные на iPhone приложения занимают место отдельно.") }
            Section {
                LabeledContent("Скачанные приложения", value: formatted(files.apps))
                LabeledContent("Дополнительные файлы", value: formatted(files.additional))
                LabeledContent("Сохранённые архивы", value: formatted(files.archives))
                LabeledContent("Временные файлы", value: formatted(files.work))
                LabeledContent("Загрузки в процессе", value: formatted(files.transfers))
                LabeledContent("Иконки магазина", value: formatted(iconBytes))
                LabeledContent("Другие файлы", value: formatted(files.other))
            } footer: { Text("Скачанные приложения включают копии для повторной установки и остатки прежних загрузок. Размер файлов после распаковки может быть больше размера загрузки.") }
            Section {
                Button("Удалить скачанные файлы", systemImage: "trash") { action = .apps }
                    .disabled(!canClear || files.apps + files.work == 0)
                Button("Удалить временные файлы", systemImage: "sparkles") { action = .work }
                    .disabled(!canClear || files.work == 0)
                if files.additional > 0 && game.transfer != nil {
                    Button("Удалить дополнительные файлы", systemImage: "externaldrive") { action = .additional }
                        .disabled(!canClear)
                }
                if files.archives > 0 {
                    Button("Удалить сохранённые архивы", systemImage: "archivebox") { action = .archives }.disabled(!canClear)
                }
            } footer: { Text(canClear ? "Иконки магазина и подписка сохраняются при очистке." : "Очистка будет доступна после окончания загрузки и установки.") }
        }
        .task(id: dataBusy) { await updateSize() }
        .refreshable { await updateSize() }
        .onChange(of: downloads.downloads.count) { _ in Task { await updateSize() } }
        .confirmationDialog(action?.rawValue ?? "Очистка", isPresented: Binding(get: { action != nil }, set: { if !$0 { action = nil } }), titleVisibility: .visible) {
            if let selected = action {
                Button(selected.rawValue, role: .destructive) { clear(selected) }
            }
        } message: { Text(action?.explanation ?? "") }
        .alert("Хранилище", isPresented: $showMessage) { Button("OK", role: .cancel) {} } message: { Text(message) }
    }
    private func clear(_ selected: CleanupAction) {
        guard canClear else { return }
        do {
            switch selected {
            case .additional:
                guard game.transfer != nil else { return }
                game.discard()
                guard game.transfer == nil else { throw CocoaError(.fileWriteUnknown) }
            case .apps: try Storage.shared.clearDownloadedApps()
            case .work: try LocalAppFiles.clearWork()
            case .archives: try LocalAppFiles.clearChildren(in: FileManager.default.archives)
            }
            message = "Файлы удалены. Приложения на iPhone остались на месте."
        } catch { message = "Не удалось удалить все файлы. Попробуйте снова." }
        showMessage = true
        Task { await updateSize() }
    }
    private func updateSize() async {
        files = await Task.detached(priority: .utility) { LocalAppFiles.snapshot() }.value
        let volume = try? URL.documentsDirectory.resourceValues(forKeys: [.volumeAvailableCapacityKey])
        freeSpace = volume?.volumeAvailableCapacity.map { Int64($0) }
        iconBytes = Int64((ImagePipeline.shared.configuration.dataCache as? DataCache)?.totalSize ?? 0)
    }
}

struct FizerHelpView: View {
    var subscriptionOnly = false
    @AppStorage("DRStore.lastIssue") private var lastCode = ""
    @State private var showTroubleshooting = true

    var body: some View {
        NBList(.localized("Help")) {
            Section {
                Link(destination: SubscriptionPresentation.supportURL) {
                    Label("Написать в поддержку", systemImage: "message")
                }
                Link(destination: SubscriptionPresentation.accountURL) {
                    Label("Мой DR Store", systemImage: "person.crop.circle")
                }
            }
            if !subscriptionOnly {
                Section("Диагностика") {
                    if let issue = StoreIssue(rawValue: lastCode) {
                        NavigationLink("Последняя ошибка · " + issue.rawValue) { StoreIssueHelp(issue: issue) }
                        Button("Скрыть последнюю ошибку") { lastCode = "" }
                    }
                    NavigationLink("Проблема со скачиванием") { StoreIssueHelp(issue: .download) }
                    NavigationLink("Проблема с установкой") { StoreIssueHelp(issue: .preparation) }
                }
                Section("Установка приложений") {
                    DisclosureGroup(isExpanded: $showTroubleshooting) {
                        answer(.localized("Installation troubleshooting"))
                    } label: { Text(verbatim: .localized("Installation is stuck")) }
                    topic("Как установить приложение?", .localized("Repository installation explanation"))
                    topic("Как обновить копию?", "При установке новой версии найдите нужное название в разделе «Ваши копии» и нажмите «Обновить». Кнопка «Создать копию» добавит ещё одно приложение.")
                    topic("Как освободить место?", "В настройках DR Store откройте «Хранилище» и выберите «Удалить скачанные файлы». Установленные приложения останутся на iPhone. Для повторной установки файл придётся скачать заново.")
                }
            }
            Section("Подписка и оплата") {
                topic("Как продлить подписку?", "Нажмите «Продлить подписку» на экране истёкшей подписки или в настройках DR Store. На сайте выберите срок. До оплаты вы увидите, понадобится ли переустановка.")
                topic("Я оплатил, а доступ не появился", "Откройте «Мой DR Store» на этом iPhone и проверьте статус заказа. Если деньги списались, не платите повторно. Если подписка уже активна и переустановка не нужна, вернитесь в приложение и нажмите «Проверить продление» на экране истёкшей подписки.")
                topic("Что нужно переустановить?", "Если на сайте указано «С переустановкой», сначала сохраните важные данные. При удалении приложений они могут потеряться. Установите DR Store заново из раздела «Мой DR Store». Затем скачайте только те приложения, которыми хотите пользоваться дальше.")
                topic("Что входит в гарантию?", .localized("Certificate troubleshooting"))
            }
        }
    }

    private func topic(_ title: String, _ text: String) -> some View {
        DisclosureGroup { answer(text) } label: { Text(verbatim: title) }
    }

    private func answer(_ text: String) -> some View {
        Text(verbatim: text)
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, 6)
    }
}

struct StoreIssueHelp: View {
    let issue: StoreIssue
    var bundleID: String? = nil
    @ObservedObject private var catalog = InstructionCatalog.shared

    private var guidance: String {
        switch issue {
        case .preparation, .signing: return "Проверьте свободное место и повторите установку из библиотеки. Если ошибка повторится, отправьте код в поддержку."
        case .connection: return "Проверьте интернет и повторите попытку. Скачивать приложение заново не нужно."
        case .response, .expired: return "Откройте библиотеку и нажмите «Установить» ещё раз."
        case .busy: return "Подождите немного и снова нажмите «Установить»."
        case .timeout: return "Проверьте, появилось ли приложение на экране «Домой». Если его нет, повторите установку и подтвердите запрос iPhone."
        case .space: return "Освободите место в настройках iPhone или удалите временные файлы DR Store."
        case .download: return "Проверьте интернет и свободное место. Нажмите «Продолжить» в панели загрузок. Не закрывайте DR Store свайпом."
        }
    }
    private var report: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
        return "DR Store \(version) · iOS \(UIDevice.current.systemVersion) · \(issue.rawValue)"
    }
    var body: some View {
        List {
            Section("Что можно сделать") {
                Text(guidance)
                NavigationLink("Хранилище DR Store") { StorageSettingsView() }
            }
            if let id = bundleID, let video = catalog.forApp(id).first {
                Section("Инструкция для приложения") { InstructionVideoCard(instruction: video) }
            }
            Section("Для поддержки") {
                Text(report).font(.footnote.monospaced()).textSelection(.enabled)
                ShareLink(item: report) { Label("Поделиться отчётом", systemImage: "square.and.arrow.up") }
                Link("Написать в поддержку", destination: SubscriptionPresentation.supportURL)
            }
        }
        .navigationTitle("Помощь").navigationBarTitleDisplayMode(.inline)
        .task { if bundleID != nil { await catalog.load() } }
    }
}
