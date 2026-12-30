//
//  ImageShowUIView.swift
//  CryptCloudViewer
//
//  Created by rei9 on 2025/10/19.
//

import SwiftUI
import RemoteCloud
internal import UniformTypeIdentifiers

/// The pictures of a folder, one shown at a time. Only the neighbours of the shown one are loaded, and only
/// they stay in memory: a folder can hold thousands.
@MainActor @Observable
final class ImagePager {
    struct Page {
        let data: Data
        let image: UIImage
    }
    
    private static let window = 2
    
    private(set) var page: Page?
    /// goes up with each new picture
    private(set) var shown = 0
    private(set) var index = 0
    private(set) var isLoading = false
    private(set) var progress = ""
    private var files: [(id: String, name: String)] = []
    /// not a picture after all, or its load failed: paging goes past it
    private var unreadable: Set<Int> = []
    /// the page that the user asked for, while it loads
    private var wanted: Int?
    @ObservationIgnored private var storage = ""
    @ObservationIgnored private var pages: [Int: Page] = [:]
    @ObservationIgnored private var loads: [Int: Task<Page?, Never>] = [:]
    
    var count: Int { files.count }
    var name: String { files.indices.contains(index) ? files[index].name : "" }
    
    func start(storage: String, fileid: String) async {
        guard page == nil, !isLoading else { return }
        self.storage = storage
        isLoading = true
        defer {
            isLoading = false
        }
        guard let item = await CloudFactory.shared.data.getData(storage: storage, fileId: fileid)?.getItem() else { return }
        files = [(item.id, item.name)]
        let total = item.size
        let first = await ImagePager.load(storage: storage, id: fileid) { done in
            let done = Int64(done).formatted(.byteCount(style: .file))
            self.progress = total > 0 ? "\(done) / \(total.formatted(.byteCount(style: .file)))" : done
        }
        guard let first else { return }
        show(0, first)
        
        let all = await CloudFactory.shared.data.listData(storage: item.storage, parentID: item.parent).filter({ other in
            !other.folder && UTType(filenameExtension: other.ext ?? "")?.conforms(to: .image) == true
        }).sorted(by: { ($0.name ?? "").localizedStandardCompare($1.name ?? "") == .orderedAscending })
        guard let position = all.firstIndex(where: { $0.id == item.id }), !Task.isCancelled else { return }
        files = all.map { ($0.id ?? "", $0.name ?? "") }
        index = position
        pages = [position: first]
        preload()
    }
    
    func stop() {
        for load in loads.values {
            load.cancel()
        }
        loads = [:]
    }
    
    func canGo(_ step: Int) -> Bool {
        next(from: wanted ?? index, step: step) != nil
    }
    
    private func next(from start: Int, step: Int) -> Int? {
        var target = start + step
        while files.indices.contains(target) {
            if !unreadable.contains(target) {
                return target
            }
            target += step
        }
        return nil
    }
    
    /// step: 1 or -1
    func go(_ step: Int) {
        guard let target = next(from: wanted ?? index, step: step) else { return }
        if let ready = pages[target] {
            show(target, ready)
            return
        }
        wanted = target
        isLoading = true
        progress = ""
        let load = load(target)
        Task {
            let loaded = await load.value
            guard wanted == target else { return }
            if let loaded {
                show(target, loaded)
                return
            }
            unreadable.insert(target)
            if next(from: target, step: step) != nil {
                go(step)
            }
            else {
                wanted = nil
                isLoading = false
            }
        }
    }
    
    private func show(_ target: Int, _ page: Page) {
        index = target
        wanted = nil
        isLoading = false
        progress = ""
        self.page = page
        shown += 1
        pages[target] = page
        pages = pages.filter { abs($0.key - target) <= ImagePager.window }
        for (other, load) in loads where abs(other - target) > ImagePager.window {
            load.cancel()
            loads[other] = nil
        }
        preload()
    }
    
    private func preload() {
        for near in [index + 1, index - 1, index + 2] where files.indices.contains(near) && pages[near] == nil && !unreadable.contains(near) {
            _ = load(near)
        }
    }
    
    private func load(_ target: Int) -> Task<Page?, Never> {
        if let running = loads[target] {
            return running
        }
        let storage = storage, id = files[target].id
        let load = Task {
            await ImagePager.load(storage: storage, id: id)
        }
        loads[target] = load
        Task {
            let loaded = await load.value
            guard loads[target] == load else { return }
            loads[target] = nil
            if let loaded, abs(target - (wanted ?? index)) <= ImagePager.window {
                pages[target] = loaded
            }
        }
        return load
    }
    
    private static func load(storage: String, id: String, onProgress: ((Int) -> Void)? = nil) async -> Page? {
        guard let item = await CloudFactory.shared.data.getData(storage: storage, fileId: id)?.getItem() else { return nil }
        let stream = await item.open()
        let data = try? await stream.read(onProgress: { done in
            onProgress?(done)
        })
        await stream.release()
        guard let data, let image = UIImage(data: data) else { return nil }
        return Page(data: data, image: image)
    }
}

struct ImageShowUIView: View {
    let storage: String
    let fileid: String
    
    @State private var pager = ImagePager()
    @State private var hideHeader = false
    @State private var info: MediaInfo?
    @State private var showInfo = false
    
    private var titleStr: String {
        pager.count > 1 ? "\(pager.index + 1) / \(pager.count)" : ""
    }
    
    @ViewBuilder
    private var imageView: some View {
        if let image = pager.page?.image {
            if #available(iOS 18.0, *) {
                // iOS 18以降なら元々のリッチなビューを表示
                ZoomableImage_iOS18(image: image, shown: pager.shown, onSwipe: pager.go, onTap: { hideHeader.toggle() })
            } else {
                // iOS 17以前なら先ほど作った代替ビューを表示
                ZoomableImage_iOS17(image: image, shown: pager.shown, onSwipe: pager.go, onTap: { hideHeader.toggle() })
            }
        }
        else {
            Color.clear
        }
    }
    
    var body: some View {
        ZStack {
            Color.black
                .ignoresSafeArea()
            
            imageView
                .ignoresSafeArea()
            
            if pager.isLoading {
                VStack {
                    ProgressView()
                        .tint(.white)
                        .padding(30)
                        .scaleEffect(3)
                    
                    Text(verbatim: pager.progress)
                }
                .background {
                    Color(uiColor: .black)
                        .opacity(0.9)
                }
                .cornerRadius(10)
            }
        }
        .toolbar {
            if pager.count > 1 {
                ToolbarItem {
                    Button {
                        pager.go(-1)
                    } label: {
                        Image(systemName: "arrowtriangle.backward")
                    }
                    .disabled(!pager.canGo(-1))
                    .accessibilityLabel(Text("Previous image"))
                }
                ToolbarItem {
                    Button {
                        pager.go(1)
                    } label: {
                        Image(systemName: "arrowtriangle.forward")
                    }
                    .disabled(!pager.canGo(1))
                    .accessibilityLabel(Text("Next image"))
                }
            }
            if let page = pager.page {
                ToolbarItem {
                    Button {
                        info = MediaInfo(image: page.data)
                        showInfo = true
                    } label: {
                        Image(systemName: "info.circle")
                    }
                    .accessibilityLabel(Text("Image information"))
                }
                ToolbarItem {
                    Button {
                        FileSharing.share(data: page.data, name: pager.name)
                    } label: {
                        Image(systemName: "square.and.arrow.up")
                    }
                    .accessibilityLabel(Text("Share"))
                }
            }
        }
        .sheet(isPresented: $showInfo) {
            if let info {
                MediaInfoUIView(name: pager.name, info: info)
            }
        }
        .navigationTitle(titleStr)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .toolbar(hideHeader ? .hidden : .automatic, for: .navigationBar, .tabBar)
        .statusBarHidden(hideHeader)
        .task {
            await pager.start(storage: storage, fileid: fileid)
        }
        .onDisappear {
            pager.stop()
        }
    }
}

@available(iOS 18.0, *)
private struct ZoomableImage_iOS18: View {
    let image: UIImage
    /// a new number resets the zoom
    let shown: Int
    let onSwipe: (Int) -> Void
    let onTap: () -> Void
    
    @State private var currentZoom = 1.0
    @State private var totalZoom = 1.0
    @State private var minZoom = 1.0
    @State private var position = ScrollPosition(id: 0, anchor: .center)
    @State private var offset: CGPoint = .zero
    @State private var transOffset: CGPoint?
    @State private var currentOffset: CGPoint = .zero
    
    var body: some View {
        GeometryReader { geo in
            ScrollView([.horizontal, .vertical]) {
                Image(uiImage: image)
                    .id(0)
                    .scaleEffect(currentZoom * totalZoom)
                    .frame(width: image.size.width * (currentZoom * totalZoom), height: image.size.height * (currentZoom * totalZoom))
                    .gesture(
                        MagnifyGesture()
                            .onChanged { value in
                                if transOffset == nil {
                                    currentOffset = value.startLocation
                                    let offsetAnchor = CGPoint(x: value.startLocation.x - offset.x, y: value.startLocation.y - offset.y)
                                    transOffset = offsetAnchor
                                }
                                currentZoom = max(minZoom / totalZoom, value.magnification)
                                position.scrollTo(x: currentOffset.x * (currentZoom * totalZoom) / totalZoom - transOffset!.x, y: currentOffset.y * (currentZoom * totalZoom) / totalZoom - transOffset!.y)
                            }
                            .onEnded { value in
                                totalZoom *= currentZoom
                                currentZoom = 1
                                transOffset = nil
                            }
                    )
                    .accessibilityZoomAction { action in
                        if action.direction == .zoomIn {
                            totalZoom += 1
                        } else {
                            totalZoom -= 1
                        }
                    }
                    .onTapGesture(count: 2) { location in
                        let offsetAnchor = CGPoint(x: location.x - offset.x, y: location.y - offset.y)
                        let anchor = CGPoint(x: location.x / (currentZoom * totalZoom), y: location.y / (currentZoom * totalZoom))
                        totalZoom *= 1.5
                        let newpos = CGPoint(x: anchor.x * (currentZoom * totalZoom), y: anchor.y * (currentZoom * totalZoom))
                        if totalZoom > 5 {
                            totalZoom = minZoom
                        }
                        position.scrollTo(x: newpos.x - offsetAnchor.x, y: newpos.y - offsetAnchor.y)
                    }
                    .onTapGesture(count: 1) {
                        onTap()
                    }
                    .frame(minWidth: geo.size.width, minHeight: geo.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollPosition($position)
            .onScrollGeometryChange(for: CGPoint.self) { geometry in
                geometry.contentOffset
            } action: { oldValue, newValue in
                offset = newValue
            }
            .onTapGesture(count: 3) {
                totalZoom = minZoom
                position.scrollTo(id: 0, anchor: .center)
            }
            .onAppear {
                minZoom = min(geo.size.width / image.size.width, geo.size.height / image.size.height)
                totalZoom = minZoom
            }
            .onChange(of: geo.size) {
                minZoom = min(geo.size.width / image.size.width, geo.size.height / image.size.height)
            }
            .onChange(of: shown) {
                minZoom = min(geo.size.width / image.size.width, geo.size.height / image.size.height)
                totalZoom = minZoom
                position.scrollTo(id: 0, anchor: .center)
            }
            .simultaneousGesture(
                DragGesture(minimumDistance: 0)
                    .onEnded { value in
                        if totalZoom == minZoom, abs(value.translation.height) > 10 {
                            onSwipe(value.translation.height > 0 ? -1 : 1)
                        }
                    }
            )
        }
    }
}

private struct ZoomableImage_iOS17: View {
    let image: UIImage
    /// a new number resets the zoom
    let shown: Int
    let onSwipe: (Int) -> Void
    let onTap: () -> Void
    
    @State private var currentZoom = 1.0
    @State private var totalZoom = 1.0
    @State private var minZoom = 1.0
    
    var body: some View {
        GeometryReader { geo in
            ScrollViewReader { proxy in
                ScrollView([.horizontal, .vertical]) {
                    Image(uiImage: image)
                        .id(0)
                        .scaleEffect(currentZoom * totalZoom)
                        .frame(width: image.size.width * (currentZoom * totalZoom), height: image.size.height * (currentZoom * totalZoom))
                        .gesture(
                            MagnifyGesture()
                                .onChanged { value in
                                    currentZoom = max(minZoom / totalZoom, value.magnification)
                                }
                                .onEnded { value in
                                    totalZoom *= currentZoom
                                    currentZoom = 1
                                }
                        )
                        .accessibilityZoomAction { action in
                            if action.direction == .zoomIn {
                                totalZoom += 1
                            } else {
                                totalZoom -= 1
                            }
                        }
                        .onTapGesture(count: 2) { location in
                            totalZoom *= 1.5
                            if totalZoom > 5 {
                                totalZoom = minZoom
                            }
                            withAnimation {
                                proxy.scrollTo(0, anchor: .center)
                            }
                        }
                        .onTapGesture(count: 1) {
                            onTap()
                        }
                        .frame(minWidth: geo.size.width, minHeight: geo.size.height)
                }
                .scrollBounceBehavior(.basedOnSize)
                .onTapGesture(count: 3) {
                    totalZoom = minZoom
                    withAnimation {
                        proxy.scrollTo(0, anchor: .center)
                    }
                }
                .onAppear {
                    minZoom = min(geo.size.width / image.size.width, geo.size.height / image.size.height)
                    totalZoom = minZoom
                }
                .onChange(of: geo.size) {
                    minZoom = min(geo.size.width / image.size.width, geo.size.height / image.size.height)
                }
                .onChange(of: shown) {
                    minZoom = min(geo.size.width / image.size.width, geo.size.height / image.size.height)
                    totalZoom = minZoom
                    proxy.scrollTo(0, anchor: .center)
                }
                .simultaneousGesture(
                    DragGesture(minimumDistance: 0)
                        .onEnded { value in
                            if totalZoom == minZoom, abs(value.translation.height) > 10 {
                                onSwipe(value.translation.height > 0 ? -1 : 1)
                            }
                        }
                )
            }
        }
    }
}

#Preview {
    ImageShowUIView(storage: "Local", fileid: "")
}
