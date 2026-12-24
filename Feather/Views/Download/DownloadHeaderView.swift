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
    @State private var confirmDiscard = false

    var body: some View {
        VStack(spacing: 4) {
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
                         : (game.error == nil ? "На паузе" : "Загрузка прервалась"))
                }
                .font(.caption).monospacedDigit().padding(.horizontal)
                .confirmationDialog("Отменить загрузку и удалить скачанную часть?", isPresented: $confirmDiscard, titleVisibility: .visible) {
                    Button("Удалить", role: .destructive) { game.discard() }
                    Button("Оставить", role: .cancel) {}
                }
            }
            if !downloadManager.downloads.isEmpty {
				VStack {
					VStack(spacing: 12) {
						if let firstDownload = downloadManager.downloads.first {
							DownloadItemView(download: firstDownload)
							
							if downloadManager.downloads.count > 1 {
								HStack {
									Spacer()
									Text(verbatim: "+\(downloadManager.downloads.count - 1)")
										.font(.caption)
										.foregroundColor(.secondary)
										.padding(.vertical, 4)
								}
							}
						}
					}
					.padding(.horizontal)
				}
				.transition(.move(edge: .top).combined(with: .opacity))
			}
		}
		 .animation(.spring(), value: downloadManager.downloads.count)
        .onChange(of: phase) { newPhase in
            if newPhase == .background { game.enteredBackground() }
            if newPhase == .active {
                game.returnedToApp()
                for item in downloadManager.downloads where !item.paused && item.progress < 1 {
                    item.rate.foreground()
                    item.details = ""
                }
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
				Text(download.displayName).font(.subheadline).lineLimit(1)
				Spacer()
				if progress < 1 && !download.onlyArchiving {
					Button(paused ? "Продолжить" : "Пауза") {
						if paused { DownloadManager.shared.resumeDownload(download) }
						else { DownloadManager.shared.pauseDownload(download) }
					}.font(.caption.bold()).buttonStyle(.borderless)
				}
				Button("Отменить", role: .cancel) {
					DownloadManager.shared.cancelDownload(download)
				}.font(.caption).buttonStyle(.borderless)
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
