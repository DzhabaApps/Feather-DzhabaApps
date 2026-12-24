//
//  SourceAppsDetailView.swift
//  Feather
//
//  Created by samsam on 7/25/25.
//

import SwiftUI
import Combine
import AltSourceKit
import NimbleViews
import NukeUI

// MARK: - SourceAppsDetailView
struct SourceAppsDetailView: View {
	@AppStorage(CatalogFavorites.key) private var favoriteData = Data()
	@ObservedObject var downloadManager = DownloadManager.shared
	@State private var _downloadProgress: Double = 0
	@State var cancellable: AnyCancellable? // Combine
	@State private var _isScreenshotPreviewPresented: Bool = false
	@State private var _selectedScreenshotIndex: Int = 0
	
	var currentDownload: Download? {
		downloadManager.getDownload(by: app.currentUniqueId)
	}
	
	var source: ASRepository
	var app: ASRepository.App
	
	var body: some View {
		ScrollView {
			_header().frame(height: app.coverURL == nil ? 90 : 168).clipped()
			
			VStack(alignment: .leading, spacing: 10) {
				HStack(spacing: 10) {
					if let iconURL = app.iconURL {
						LazyImage(url: iconURL) { state in
							if let image = state.image {
								image.appIconStyle(size: 92, isCircle: false)
							} else {
								standardIcon
							}
						}
					} else {
						standardIcon
					}

					VStack(alignment: .leading, spacing: 10) {
						Text(app.currentName)
							.font(.title2)
							.fontWeight(.semibold)
							.foregroundColor(.primary)
						
						DownloadButtonView(app: app)
					}
					.lineLimit(2)
					.frame(maxWidth: .infinity, alignment: .leading)
				}
				
				Divider()
				_infoPills(app: app)
                if let total = totalDownload {
                    LabeledContent("Всего с доп. файлами", value: GameDataSource.byteCount(total))
                        .font(.subheadline.weight(.medium))
                }
				Divider()
                
				if let files = app.additionalFiles, !files.isEmpty {
					AppAdditionalFilesView(files: files, allowsGameData: app.id == "com.macport.gtav")
					Divider()
				}
				if let bundleID = app.id {
					AppInstructionsBlock(bundleID: bundleID, excludingIDs: Set((app.additionalFiles ?? []).compactMap(\.instructionID)), appName: app.currentName, iconURL: app.iconURL)
				}
				if let screenshotURLs = app.screenshotURLs, !screenshotURLs.isEmpty {
					NBSection(.localized("Screenshots")) {
						_screenshots(screenshotURLs: screenshotURLs)
					}
                    
					Divider()
				}
				
				if
					let currentVer = app.currentVersion,
					let whatsNewDesc = app.currentAppVersion?.localizedDescription
				{
					NBSection(.localized("What's New")) {
						AppVersionInfo(
							version: currentVer,
							date: app.currentDate?.date,
							description: whatsNewDesc
						)
						if let versions = app.versions {
							NavigationLink(
								destination: VersionHistoryView(app: app, versions: versions)
									.navigationTitle(.localized("Version History"))
									.navigationBarTitleDisplayMode(.large)
							) {
								Text(.localized("Version History"))
							}
						}
					}
					
					Divider()
				}
				
				if let appDesc = app.localizedDescription {
					NBSection(.localized("Description")) {
						VStack(alignment: .leading, spacing: 2) {
							ExpandableText(text: appDesc, lineLimit: 3)
						}
						.frame(maxWidth: .infinity, alignment: .leading)
					}
					
					Divider()
				}
                
				NBSection(.localized("Information")) {
					VStack(spacing: 12) {
						if let minimum = app.currentAppVersion?.minOSVersion {
                            _infoRow(title: "Совместимость", value: "iOS \(minimum) и новее")
                        }
                        _infoRow(title: .localized("Category"), value: CatalogCategory.resolve(bundleID: app.id, metadata: app.category).title)
						
						if let date = app.currentDate?.date {
							_infoRow(title: .localized("Updated"), value: DateFormatter.localizedString(from: date, dateStyle: .medium, timeStyle: .none))
						}
						

					}
				}
				

			}
			.padding([.horizontal, .bottom])
			.padding(.top, {
				if #available(iOS 18, *) {
					8
				} else {
					0
				}
			}())
		}
		.task { await InstructionCatalog.shared.load() }
		.shouldSetInset()
		.toolbar {
			if let id = CatalogFavorites.key(for: app.id) {
				ToolbarItem(placement: .topBarTrailing) {
					let saved = CatalogFavorites(favoriteData).contains(id)
					Button {
						withAnimation(.easeInOut(duration: 0.2)) { favoriteData = CatalogFavorites(favoriteData).toggling(id) }
					} label: {
						Image(systemName: saved ? "heart.fill" : "heart").foregroundStyle(saved ? Color.pink : Color.accentColor).scaleEffect(saved ? 1.12 : 1)
					}
					.accessibilityLabel(saved ? "Убрать из избранного" : "Добавить в избранное")
				}
			}
			NBToolbarButton(
				systemImage: "square.and.arrow.up",
				placement: .topBarTrailing
			) {
				let sharedString = """
				\(app.currentName) - \(app.currentVersion ?? "0")
				\(app.currentDescription ?? .localized("An awesome application"))
				---
				\(source.website?.absoluteString ?? source.name ?? "")
				"""
				UIActivityViewController.show(activityItems: [sharedString])
			}
		}
		.fullScreenCover(isPresented: $_isScreenshotPreviewPresented) {
			if let screenshotURLs = app.screenshotURLs, !screenshotURLs.isEmpty {
				ScreenshotPreviewView(
					screenshotURLs: screenshotURLs,
					initialIndex: _selectedScreenshotIndex
				)
			}
		}
	}
	
	var standardIcon: some View {
		Image("App_Unknown").appIconStyle(size: 92, isCircle: false)
	}
	
	var standardHeader: some View {
		Image("App_Unknown")
			.resizable()
			.aspectRatio(contentMode: .fill)
			.frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
			.clipped()
	}
}

// MARK: - SourceAppsDetailView (Extension): Builders
extension SourceAppsDetailView {
    @ViewBuilder private func _header() -> some View {
        ZStack {
            Color.accentColor.opacity(0.20)
            if let url = app.coverURL ?? app.iconURL {
                LazyImage(url: url) { state in
                    if let image = state.image {
                        image.resizable().scaledToFill()
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .blur(radius: app.coverURL == nil ? 26 : 0)
                    }
                }
            }
            LinearGradient(colors: [.black.opacity(0.18), Color(uiColor: .systemBackground).opacity(0.95)],
                           startPoint: .top, endPoint: .bottom)
        }
    }

    private var totalDownload: Int64? {
        guard let size = app.currentSize, let files = app.additionalFiles, !files.isEmpty else { return nil }
        return files.reduce(size) { value, file in value + min(Int64.max - value, file.size) }
    }

	@ViewBuilder
	private func _infoPills(app: ASRepository.App) -> some View {
		let pillItems = _buildPills(from: app)
		HStack(spacing: 6) {
			ForEach(pillItems.indices, id: \.hashValue) { index in
				let pill = pillItems[index]
				NBPillView(
					title: pill.title,
					icon: pill.icon,
					color: pill.color,
					index: index,
					count: pillItems.count
				)
			}
		}
	}
	
	private func _buildPills(from app: ASRepository.App) -> [NBPillItem] {
		var pills: [NBPillItem] = []
		
		if let version = app.currentVersion {
			pills.append(NBPillItem(title: version, icon: "tag", color: Color.accentColor))
		}
		
		if let size = app.currentSize {
			pills.append(NBPillItem(title: GameDataSource.byteCount(size), icon: "archivebox", color: .secondary))
		}
		
		return pills
	}
	
	@ViewBuilder
	private func _infoRow(title: String, value: String) -> some View {
		LabeledContent(title, value: value)
		Divider()
	}
	
	@ViewBuilder
	private func _screenshots(screenshotURLs: [URL]) -> some View {
		ScrollView(.horizontal, showsIndicators: false) {
			HStack(spacing: 12) {
				ForEach(screenshotURLs.indices, id: \.self) { index in
					let url = screenshotURLs[index]
					LazyImage(url: url) { state in
						if let image = state.image {
							image
								.resizable()
								.aspectRatio(contentMode: .fit)
								.frame(
									maxWidth: UIScreen.main.bounds.width - 32,
									maxHeight: 400
								)
								.clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
								.overlay {
									RoundedRectangle(cornerRadius: 16, style: .continuous)
										.strokeBorder(.gray.opacity(0.3), lineWidth: 1)
								}
								.onTapGesture {
									_selectedScreenshotIndex = index
									_isScreenshotPreviewPresented = true
								}
						}
					}
				}
			}
			.padding(.horizontal)
			.compatScrollTargetLayout()
		}
		.compatScrollTargetBehavior()
		.padding(.horizontal, -16)
	}
}
