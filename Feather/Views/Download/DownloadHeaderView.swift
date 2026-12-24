//
//  DownloadHeaderView.swift
//  Feather
//
//  Created by samara on 16.05.2025.
//

import SwiftUI
import Combine
import UIKit
import NimbleExtensions

struct DownloadHeaderView: View {
	@ObservedObject var downloadManager: DownloadManager
	
    @ObservedObject private var game = GameDataDownload.shared
    @Environment(\.scenePhase) private var phase
    var incomingName: String?
    @State private var expanded = false
    private var hasGame: Bool { game.transfer != nil && !game.ready && !game.installing }
    private var staging: Bool { incomingName != nil && !downloadManager.downloads.contains { $0.onlyArchiving } }

    var body: some View {
        let count = downloadManager.downloads.count + (hasGame ? 1 : 0) + (staging ? 1 : 0)
        VStack(spacing: 0) {
            if count > 0 {
                HStack(spacing: 12) {
                    VStack(alignment: .leading) {
                        if hasGame {
                            GameTransferSummary(expanded: false)
                        } else if let item = downloadManager.downloads.first {
                            DownloadItemView(download: item).id(item.id)
                        } else { stagingRow }
                    }
                    Button { expanded = true } label: {
                        VStack(spacing: 2) {
                            Image(systemName: "arrow.down.circle.fill").font(.title2)
                            Text("Все · " + String(count)).font(.caption2.bold())
                        }.frame(minWidth: 44, minHeight: 44)
                    }.accessibilityLabel("Все загрузки, " + String(count))
                }
                .padding(.horizontal).padding(.vertical, 6)
                .background(.thinMaterial)
                Divider()
            }
        }
        .sheet(isPresented: $expanded) {
            NavigationStack {
                List {
                    if count == 0 { Label("Нет активных загрузок", systemImage: "checkmark.circle") }
                    if hasGame { GameTransferSummary(expanded: true) }
                    if staging { stagingRow }
                    ForEach(downloadManager.downloads) { item in DownloadItemView(download: item) }
                }
                .navigationTitle("Загрузки").navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("Готово") { expanded = false } }
            }
            .presentationDetents([.medium, .large])
        }
        .onChange(of: phase) { newPhase in
            if newPhase == .active {
                game.returnedToApp()
                for item in downloadManager.downloads where !item.paused && item.progress < 1 {
                    item.rate.foreground()
                    item.details = ""
                }
            }
        }
	}
    private var stagingRow: some View {
        HStack {
            ProgressView()
            Text("Импортируем " + (incomingName ?? "IPA")).font(.subheadline).lineLimit(1)
        }
    }
}

private struct GameTransferSummary: View {
    @ObservedObject private var game = GameDataDownload.shared
    let expanded: Bool
    @State private var confirmDiscard = false

    @ViewBuilder var body: some View {
            if let file = game.transfer, !game.ready, !game.installing {
                let fraction = min(1, max(0, Double(game.received) / Double(file.size)))
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(file.title ?? "Игровые данные").font(.subheadline.bold()).lineLimit(1)
                        Spacer()
                        if !game.verifying {
                            Button(game.working ? "Пауза" : "Продолжить") {
                                if game.working { game.pause() }
                                else { game.start(share: file.share, size: file.size) }
                            }.font(.caption.bold()).buttonStyle(.borderless)
                            Button { confirmDiscard = true } label: {
                                Image(systemName: "xmark.circle").padding(4)
                            }.accessibilityLabel("Отменить загрузку")
                        }
                    }
                    ProgressView(value: fraction)
                    HStack {
                        Text(GameDataSource.progressText(received: game.received, total: file.size))
                        Spacer()
                        Text(fraction, format: .percent.precision(.fractionLength(0)))
                    }
                    Text(game.verifying ? "Проверяем файл…" : game.working
                         ? (game.details.isEmpty ? "Уточняем скорость…" : game.details)
                         : (game.error == nil ? "На паузе" : (expanded ? game.error ?? "Загрузка прервалась" : "Загрузка прервалась")))
                }
                .font(.caption).monospacedDigit()
                .confirmationDialog("Отменить загрузку и удалить скачанную часть?", isPresented: $confirmDiscard, titleVisibility: .visible) {
                    Button("Удалить", role: .destructive) { game.discard() }
                    Button("Оставить", role: .cancel) {}
                }
            }
    }
}

struct DownloadItemView: View {
	let download: Download
	@State private var paused = false
	@State private var details = ""
	@State private var progress: Double = 0
	@State private var bytesDownloaded: Int64 = 0
	@State private var totalBytes: Int64 = 0
	@State private var unpackageProgress: Double = 0
	
	var body: some View {
		VStack(alignment: .leading, spacing: 4) {
			HStack {
				Text((download.onlyArchiving ? "Импорт · " : "") + download.displayName).font(.subheadline).lineLimit(1)
				Spacer()
				if progress < 1 && !download.onlyArchiving {
					Button(paused ? "Продолжить" : "Пауза") {
						if paused { DownloadManager.shared.resumeDownload(download) }
						else { DownloadManager.shared.pauseDownload(download) }
					}.font(.caption.bold()).buttonStyle(.borderless)
				}
				if !download.onlyArchiving && progress < 1 { Button("Отменить", role: .cancel) {
					DownloadManager.shared.cancelDownload(download)
				}.font(.caption).buttonStyle(.borderless) }
			}
			
			ProgressView(value: min(1, max(0, overallProgress)))
				.progressViewStyle(.linear)
			
			HStack {
				Text(verbatim: "\(progress >= 1 ? "Подготовка · " : "")\(Int(overallProgress * 100))%")
					.contentTransition(.numericText())
				Spacer()
				if totalBytes > 0 || bytesDownloaded > 0 {
					Text(verbatim: GameDataSource.progressText(received: bytesDownloaded, total: totalBytes))
						.contentTransition(.numericText())
				}
			}
			.font(.caption)
			.foregroundColor(.secondary)
			if !details.isEmpty {
				Text(details).font(.caption).foregroundStyle(.secondary).monospacedDigit()
			}
		}
		.padding(.vertical, 4)
		.onReceive(download.$paused) { paused = $0 }
		.onReceive(download.$details) { details = $0 }
		.onReceive(download.$progress) { self.progress = $0 }
		.onReceive(download.$bytesDownloaded) { self.bytesDownloaded = $0 }
		.onReceive(download.$totalBytes) { self.totalBytes = $0 }
		.onReceive(download.$unpackageProgress) { self.unpackageProgress = $0 }
	}
	
	private var overallProgress: Double {
		download.onlyArchiving
			? unpackageProgress
			: (progress >= 1 ? 1 : progress)
	}
}
