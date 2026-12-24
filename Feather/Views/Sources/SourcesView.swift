import AltSourceKit
import SwiftUI
import NimbleViews

struct SourcesView: View {
    @StateObject private var catalog: DzhabaCatalogModel
    @State private var category: CatalogCategory
    @AppStorage(CatalogFavorites.key) private var favoriteData = Data()
    @State private var search = ""
    private let preview: Bool
    init(previewCategory: CatalogCategory? = nil, previewNews: Bool = false) {
        preview = previewCategory != nil
        _catalog = StateObject(wrappedValue: DzhabaCatalogModel(preview: previewCategory != nil, previewNews: previewNews))
        _category = State(initialValue: previewCategory ?? .all)
    }
    private var apps: [ASRepository.App] {
        let favorites = CatalogFavorites(favoriteData)
        let text = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return (catalog.repository?.apps ?? []).filter { app in
            let matchesCategory = category == .favorites
                ? favorites.contains(app.id)
                : category == .all || CatalogCategory.resolve(bundleID: app.id, metadata: app.category) == category
            let matchesSearch = text.isEmpty || app.currentName.localizedCaseInsensitiveContains(text)
                || (app.currentDescription?.localizedCaseInsensitiveContains(text) ?? false)
            return matchesCategory && matchesSearch
        }
    }
    private func accent(_ item: CatalogCategory) -> Color {
        switch item {
        case .favorites: return .pink
        case .finance: return .green
        case .social: return .blue
        case .games: return .orange
        case .other: return .secondary
        case .all: return .accentColor
        }
    }

    var body: some View {
        NBNavigationView("Каталог", displayMode: .inline) {
            List {
                    VStack(alignment: .leading, spacing: 8) {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(CatalogCategory.storeFilters) { item in
                                    Button { category = item } label: {
                                        HStack(spacing: 6) {
                                            Image(systemName: item.icon).foregroundStyle(category == item ? Color.white : accent(item))
                                            Text(item.title)
                                        }
                                            .font(.subheadline.weight(.semibold)).padding(.horizontal, 12).padding(.vertical, 8)
                                            .foregroundStyle(category == item ? Color.white : Color.primary)
                                            .background(category == item ? Color.accentColor : Color(UIColor.secondarySystemBackground), in: Capsule())
                                    }.buttonStyle(.plain)
                                    .accessibilityAddTraits(category == item ? .isSelected : [])
                                }
                            }
                        }
                    }.padding(.vertical, 2)
                     .listRowSeparator(.hidden)
                 .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
                if let message = catalog.error {
                    Section {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(message).font(.footnote).foregroundStyle(.secondary)
                            Button("Повторить загрузку") { Task { await catalog.load() } }.disabled(catalog.isLoading)
                        }
                    }
                }
                if let source = catalog.repository {
                    if category != .favorites, let news = source.news, !news.isEmpty {
                        SourceNewsView(news: news)
                            .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                            .listRowSeparator(.hidden)
                    }
                    if category == .all && search.isEmpty && source.apps.count >= 8 {
                        CatalogShelves(source: source).listRowSeparator(.hidden)
                    }
                        ForEach(apps, id: \.currentUniqueId) { app in
                            HStack(spacing: 12) {
                                NavigationLink {
                                    SourceAppsDetailView(source: source, app: app)
                                } label: {
                                    VStack(alignment: .leading, spacing: 4) {
                                        FRIconCellView(title: app.currentName, subtitle: SourceAppsCellView.appDescription(app: app), iconUrl: app.iconURL, size: 60)
                                        if let files = app.additionalFiles, !files.isEmpty {
                                            Label("Данные · \(GameDataSource.byteCount(files.reduce(Int64(0)) { $0 + min(Int64.max - $0, $1.size) }))", systemImage: "externaldrive")
                                                .font(.caption).foregroundStyle(.secondary).padding(.leading, 78).lineLimit(1).minimumScaleFactor(0.75)
                                        }
                                    }
                                }.buttonStyle(.plain)
                                DownloadButtonView(app: app)
                            }.padding(.vertical, 6)
                        }
                    if apps.isEmpty {
                        VStack(spacing: 12) {
                            if category == .favorites && search.isEmpty {
                                Image(systemName: "heart").font(.largeTitle).foregroundStyle(Color.accentColor)
                                Text("Здесь появится избранное").font(.headline)
                                Text("Нажмите на сердечко в карточке приложения, чтобы сохранить его здесь.")
                                    .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                                Button("Все приложения") { category = .all }.buttonStyle(.bordered)
                            } else {
                                Image(systemName: search.isEmpty ? category.icon : "magnifyingglass").font(.largeTitle)
                                Text(search.isEmpty ? (source.apps.isEmpty ? "Каталог пополняется" : "В этой категории пока нет приложений") : "Ничего не найдено").font(.headline)
                                Text(search.isEmpty ? "Новые приложения появятся здесь после добавления в каталог." : "Попробуйте другое название или выберите категорию «Все».")
                                    .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                            }
                        }.frame(maxWidth: .infinity).padding(.vertical, 28).listRowSeparator(.hidden)
                    }
                } else if catalog.isLoading {
                    ProgressView("Загружаем приложения…").frame(maxWidth: .infinity).padding(.vertical, 32).listRowSeparator(.hidden)
                }
            }
            .listStyle(.plain)
            .environment(\.defaultMinListHeaderHeight, 0)
            .environment(\.defaultMinListRowHeight, 44)
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Поиск приложений")
            .refreshable { if !preview { await catalog.load() } }
            .toolbar { if catalog.isLoading && catalog.repository != nil { ProgressView() } }
        }
        .task { if !preview { await catalog.load() } }
    }
}

private struct CatalogShelves: View {
    let source: ASRepository

    private func selected(_ ids: [String?]) -> [ASRepository.App] {
        ids.compactMap { id in
            guard let id else { return nil }
            return source.apps.first { $0.id == id }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            shelf("Рекомендуем", selected(source.featuredApps ?? []))
            shelf("Популярное", selected(source.popularApps ?? []))
            let recent = source.apps.filter { $0.currentDate != nil }.sorted {
                ($0.currentDate?.date ?? .distantPast) > ($1.currentDate?.date ?? .distantPast)
            }
            shelf("Новинки и обновления", Array(recent.prefix(6)))
            let games = source.apps.filter { CatalogCategory.resolve(bundleID: $0.id, metadata: $0.category) == .games }
            if games.count >= 3 { shelf("Игры", games) }
        }
    }

    @ViewBuilder private func shelf(_ title: String, _ entries: [ASRepository.App]) -> some View {
        if !entries.isEmpty {
            Text(title).font(.title3.bold())
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(Array(entries.prefix(8)), id: \.currentUniqueId) { entry in
                        NavigationLink {
                            SourceAppsDetailView(source: source, app: entry)
                        } label: {
                            FRIconCellView(title: entry.currentName,
                                subtitle: CatalogCategory.resolve(bundleID: entry.id, metadata: entry.category).title,
                                iconUrl: entry.iconURL, size: 48)
                                .frame(width: 210, alignment: .leading).padding(12)
                                .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 18))
                        }.buttonStyle(.plain)
                    }
                }
            }
        }
    }
}

struct LibraryFavorites: View {
    @StateObject private var catalog = DzhabaCatalogModel()
    @AppStorage(CatalogFavorites.key) private var data = Data()
    var body: some View {
        List {
            if let source = catalog.repository {
                let favorites = source.apps.filter { CatalogFavorites(data).contains($0.id) }
                if favorites.isEmpty { Text("Нажмите на сердечко в карточке приложения, чтобы добавить его сюда.").foregroundStyle(.secondary) }
                ForEach(favorites, id: \.currentUniqueId) { item in
                    NavigationLink { SourceAppsDetailView(source: source, app: item) } label: {
                        FRIconCellView(title: item.currentName, subtitle: SourceAppsCellView.appDescription(app: item), iconUrl: item.iconURL)
                    }
                }
            }
            if catalog.isLoading { ProgressView() }
            if let error = catalog.error { Text(error) }
        }.navigationTitle("Избранное").task { await catalog.load() }.refreshable { await catalog.load() }
    }
}
