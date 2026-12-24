import SwiftUI
import Combine
import AltSourceKit
import NimbleViews

struct DownloadButtonView: View {
	let app: ASRepository.App
	@ObservedObject private var downloadManager = DownloadManager.shared
	@ObservedObject private var installer = RepositoryInstallCoordinator.shared
	@State private var warnMobile = false
	@State private var paused = false
	@State private var downloadProgress: Double = 0
	@State private var cancellable: AnyCancellable?

	private var source: URL? {
		app.currentDownloadUrl.map { RepositoryFileIdentity.sourceURL(downloadURL: $0, version: app.currentVersion) }
	}
	private var download: Download? {
		guard let source else { return nil }
		return downloadManager.getDownload(by: source.absoluteString)
	}
	private var localApp: AppInfoPresentable? {
		guard let source else { return nil }
		return installer.libraryApp(for: source)
	}

	var body: some View {
		Group {
			if let download {
				Button {
					if paused { downloadManager.resumeDownload(download) }
					else if download.progress < 1 { downloadManager.pauseDownload(download) }
				} label: {
					ZStack {
						Circle().trim(from: 0, to: downloadProgress)
							.stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2.3, lineCap: .round))
							.rotationEffect(.degrees(-90)).frame(width: 31, height: 31)
						Image(systemName: download.progress >= 1 ? "archivebox" : (paused ? "play.fill" : "pause.fill"))
							.font(.footnote.bold())
					}
				}
				.buttonStyle(.borderless)
				.onReceive(download.$paused) { paused = $0 }
				.disabled(download.progress >= 1)
				.accessibilityLabel(Text(download.progress >= 1 ? "Подготовка" : (paused ? "Продолжить" : "Пауза")))
				.accessibilityValue("\(Int(downloadProgress * 100))%")
			} else {
				let downloaded = localApp
				Button {
					if let downloaded {
						installer.chooseInstallation(downloaded)
					} else if DownloadNetwork.shared.warn(app.currentSize ?? 0) {
						warnMobile = true
					} else {
						beginDownload()
					}
				} label: {
					Text(.localized(downloaded == nil ? "Download" : "Install"))
						.font(.subheadline.bold()).lineLimit(1).minimumScaleFactor(0.8)
						.padding(.horizontal, 12).padding(.vertical, 8)
						.foregroundStyle(downloaded == nil ? Color.accentColor : Color.white)
						.background(downloaded == nil ? Color.accentColor.opacity(0.12) : Color.accentColor, in: Capsule())
				}
				.buttonStyle(.borderless)
				.disabled(source == nil || installer.isBusy)
			}
		}
		.alert("Скачать через мобильную сеть?", isPresented: $warnMobile) {
			Button("Скачать") { beginDownload() }
			Button("Отмена", role: .cancel) {}
		} message: { Text("Размер приложения — \(GameDataSource.byteCount(app.currentSize ?? 0)).") }
		.onAppear(perform: setupObserver)
		.onDisappear { cancellable?.cancel() }
		.onChange(of: downloadManager.downloads.description) { _ in setupObserver() }
		.animation(.easeInOut(duration: 0.3), value: download != nil)
	}

	private func beginDownload() {
		guard let url = app.currentDownloadUrl, let source else { return }
		_ = downloadManager.startDownload(from: url, id: source.absoluteString, source: source,
			displayName: app.name, size: app.currentSize)
	}

	private func setupObserver() {
		cancellable?.cancel()
		guard let download else { downloadProgress = 0; return }
		downloadProgress = download.overallProgress
		cancellable = Publishers.CombineLatest(download.$progress, download.$unpackageProgress)
			.receive(on: DispatchQueue.main)
			.sink { _, _ in downloadProgress = download.overallProgress }
	}
}
