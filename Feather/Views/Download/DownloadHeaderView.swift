//
//  DownloadHeaderView.swift
//  Feather
//
//  Created by samara on 16.05.2025.
//

import SwiftUI
import Combine
import NimbleExtensions

struct DownloadHeaderView: View {
	@ObservedObject var downloadManager: DownloadManager
	
	var body: some View {
		ZStack {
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
