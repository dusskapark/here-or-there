import SwiftUI

extension Studio {
    var onCanvas: Bool { panel == .properties || panel == nil }
    var editing: Bool { onCanvas && captureLink == nil && replacementPreview == nil && layer == .edit && !busy }
    var canTransform: Bool { editing && chosen?.item.isFixed == false }
    var destinationTitle: String {
        switch panel {
        case .settings: settingsPath.last?.title ?? AIText.pick("MCP 및 설정", "MCP & Settings")
        case .assistant: AIText.assistant
        case .results: AIText.results
        case .captured: AIText.pick("촬영에서 추가","Add from Capture")
        default: layoutTitle
        }
    }

    func openPreferences(_ page: StudioSettingsPage? = nil) {
        settingsPath = page?.path ?? []
        panel = .settings
    }

    func navigateBack() {
        if panel == .settings && !settingsPath.isEmpty {settingsPath.removeLast()}
        else {returnToCanvas()}
    }

    func returnToCanvas() {
        panel = space == nil && shelfPreview == nil ? nil : .properties
    }

    func libraryPhotoSource(_ id: UUID) -> Space? {
        guard !review.contains(where:{$0.id == id}) else {return nil}
        return index.spaces.first { source in
            source.id != index.selected && source.captureRecords.contains {$0.id == id && $0.owner == .mine && !$0.isFixed}
        }
    }

    var selected: UUID? {
        if case let .placement(id) = selection {return id}
        return nil
    }

    var shelfPreview: Furnishing? {
        if case let .preview(item) = selection {return item}
        return nil
    }

    var focusedFurnitureID: UUID? {chosen?.item.id ?? shelfPreview?.id}
    func matchesFurniture(_ item:Furnishing, query:String) -> Bool {
        if item.matchesFurnitureSearch(query) {return true}
        guard let space, let key = space.mergedKey(for:item.id) else {return false}
        return space.modelFurniture?[key]?.matchesFurnitureSearch(query) == true ||
            space.observations(of:item.id).contains {$0.matchesFurnitureSearch(query)}
    }

    var libraryItems: [Furnishing] {shelf == .presets ? ProductDraft.catalog : shelfItems}

    func resetNavigation() {
        selection = nil
        browsingRoom = true
        roomFilter = ""
        libraryQuery = ""
        unplacedExpanded = false
        leaveCaptureReview()
        shelf = .mine
    }

    func placements(of id: UUID) -> [PlacedItem] {
        let primary = space?.primaryCapture(id) ?? id
        return visibleItems.filter {$0.item.id == primary}
    }

    // A library row identifies a piece of furniture, not necessarily a unique
    // object on the canvas. Never move a different copy by guessing its index.
    func focusFurniture(_ item: Furnishing, inRoom: Bool = false) {
        let copies = placements(of:item.id)
        if inRoom {browsingRoom = true}
        if let p = copies.first(where:{$0.id == selected}) ?? (copies.count == 1 ? copies.first : nil) {
            inspectPlacement(p.id,inRoom:browsingRoom)
        } else {
            inspectLibrary(primaryFurniture(item))
        }
    }

    func primaryFurniture(_ capture: Furnishing) -> Furnishing {
        guard let space else {return capture}
        let primary = space.primaryCapture(capture.id)
        guard space.mergedKey(for:primary) != nil, let f = space.captureRecords.first(where:{$0.id == primary}) else {return capture}
        return libraryVersion(of:f)
    }

    func select(_ id: UUID?, inRoom: Bool = true) {
        guard let id else {selection = nil; return}
        guard visibleItems.contains(where:{$0.id == id}) else {return}
        selection = .placement(id)
        browsingRoom = inRoom
        panel = .properties
        revealRow()
    }

    func inspectLibrary(_ item: Furnishing) {
        selection = .preview(item)
        panel = .properties
        revealRow()
    }

    func inspectPlacement(_ id: UUID, inRoom: Bool = true) {
        select(id,inRoom:inRoom)
        if selected == id {revealRequest &+= 1}
    }

    func showLibrary(_ tab: Shelf) {
        let target = panel == .captured ? currentCandidate.map {primaryFurniture($0).id} : focusedFurnitureID
        returnToCanvas()
        if shelf != tab {libraryQuery = ""}
        selectShelf(tab)
        browsingRoom = false
        guard let target, let item = libraryItems.first(where:{$0.id == target}) else {
            selection = nil
            return
        }
        focusFurniture(item)
    }

    func showRoom() {
        let capture = panel == .captured ? currentCandidate.map {primaryFurniture($0)} : nil
        returnToCanvas()
        browsingRoom = true
        if let capture {
            if !placements(of:capture.id).isEmpty || unplaced.contains(where:{$0.id == capture.id}) {
                focusFurniture(libraryVersion(of:capture),inRoom:true)
            } else {selection = nil}
        } else {reconcileSelection()}
    }

    // Preserve a placement only for as long as its exact ID survives a layout
    // switch or undo. Reclassification can move the same row to a different list.
    func reconcileSelection() {
        if selected != nil && chosen == nil {selection = nil; return}
        guard let id = focusedFurnitureID else {return}
        if shelfPreview != nil {
            let copies = placements(of:id)
            if copies.count == 1, let p = copies.first {selection = .placement(p.id)}
        }
        if !browsingRoom, let item = libraryItems.first(where:{$0.id == id}) {
            if shelfPreview != nil {selection = .preview(item)}
        } else if chosen != nil {
            browsingRoom = true
        } else if let item = unplaced.first(where:{$0.id == id}) {
            browsingRoom = true
            selection = .preview(item)
        } else if placements(of:id).count > 1 {
            // No copy was chosen yet. Keep the picker available in the inspector.
            browsingRoom = true
        } else {
            selection = nil
        }
        revealRow()
    }

    private func revealRow() {
        guard let item = chosen?.item ?? shelfPreview else {return}
        if browsingRoom {
            if !matchesFurniture(item,query:roomFilter) {roomFilter = ""}
            if shelfPreview != nil && placements(of:item.id).isEmpty {unplacedExpanded = true}
        } else if !libraryQuery.isEmpty,
                  !libraryItems.contains(where:{$0.id == item.id && matchesFurniture($0,query:libraryQuery)}) {
            libraryQuery = ""
        }
    }

    var pendingPlacement: Furnishing? {
        guard placementMode != nil, onCanvas, !busy, let item = shelfPreview, !item.isFixed else {return nil}
        return item
    }

    func beginPlacement(_ item: Furnishing, mode: PlacementMode = .manual) {
        guard onCanvas, !busy, space != nil, !item.isFixed, item.valid else {return}
        if shelfPreview?.id != item.id {
            if shelfItems.contains(where:{$0.id == item.id}) {showLibrary(.mine)}
            else if ProductDraft.catalog.contains(where:{$0.id == item.id}) {showLibrary(.presets)}
            else {browsingRoom = true}
        }
        inspectLibrary(item)
        inspectorTab = .placement
        placementMode = mode
    }

    func canGrab(_ id: UUID) -> Bool {
        pendingPlacement == nil && editing && items.first(where: {$0.id == id})?.item.isFixed == false
    }

    var fixedItems: [PlacedItem] {
        var result = items.filter(\.item.isFixed)
        let indices = Set(result.compactMap(\.modelIndex))
        for key in originals.keys.sorted() where !indices.contains(key) {
            if let part = originals[key]?.placement, part.item.isFixed { result.append(part) }
        }
        return result
    }

    var unplaced: [Furnishing] {
        let placed = Set(visibleItems.map(\.item.id))
        return captureRecords.filter { !placed.contains($0.id) && ($0.isFixed || $0.owner != nil) }
            .map {libraryVersion(of:$0)}
    }

    @discardableResult
    func saveClassification(_ item: Furnishing, meshIndex: Int? = nil) -> Bool {
        guard canPersist, !busy else {return false}
        let id = item.id
        var next = index
        var updatedOriginals = originals
        var temporary = temporaryCandidates
        func apply(_ f: inout Furnishing) {
            f.owner = item.owner
            f.mobility = item.mobility
        }
        if let spaceIndex = next.spaces.firstIndex(where:{$0.id == next.selected}) {
            var s = next.spaces[spaceIndex]
            if let n = s.candidates.firstIndex(where:{$0.id == id}) {apply(&s.candidates[n])}
            var metadata = s.modelFurniture ?? [:]
            for (key,var original) in originals where key == meshIndex || original.placement.item.id == id {
                apply(&original.placement.item)
                updatedOriginals[key] = original
                metadata[key] = original.placement.item
            }
            if !metadata.isEmpty {s.modelFurniture = metadata}
            for d in s.designs.indices {
                for p in s.designs[d].items.indices {
                    let old = s.designs[d].items[p]
                    guard old.item.id == id || (meshIndex != nil && old.modelIndex == meshIndex) else {continue}
                    s.designs[d].items[p].item.id = id
                    apply(&s.designs[d].items[p].item)
                }
            }
            next.spaces[spaceIndex] = s
        } else if let n = temporary.firstIndex(where:{$0.id == id}) {
            apply(&temporary[n])
            if item.owner == .mine && !next.inventory.contains(where:{$0.id == id}) {
                next.inventory.insert(item,at:0)
            }
        }
        if let n = next.inventory.firstIndex(where:{$0.id == id}) {
            apply(&next.inventory[n])
        } else if item.owner == .mine && !item.isFixed && !review.contains(where:{$0.id == id})
                    && libraryPhotoSource(id) == nil {
            next.inventory.insert(item,at:0)
        }
        do {try disk.persist(next)}
        catch {
            self.error = L10n.text("자동 저장 실패 · ") + error.localizedDescription
            return false
        }
        index = next
        originals = updatedOriginals
        temporaryCandidates = temporary
        classificationDrafts[id] = nil
        if shelfPreview?.id == id {selection = .preview(item)}
        reconcileSelection()
        reconcileHistory(for:item,meshIndex:meshIndex)
        rebuild()
        if panel == .captured && currentCandidate == nil {
            focusedCandidate = filteredCapture.first?.id
        }
        return true
    }
}

struct StudioDestination: View {
    @Bindable var studio: Studio
    var body: some View {
        Group {
            switch studio.panel {
            case .settings: StudioSettings(studio:studio)
            case .assistant: SpaceActionsPanel(studio:studio)
            case .results: ScanResultsPanel(studio:studio)
            case .captured: CaptureWorkspace(studio:studio)
            default: EmptyView()
            }
        }
        .frame(maxWidth:.infinity,maxHeight:.infinity)
        .background(Color(nsColor:.windowBackgroundColor))
    }
}

struct ToolNavigation: View {
    let studio: Studio
    var body: some View {
        VStack(spacing:3) {
            entry(AIText.assistant,"sparkles",.assistant) {if studio.panel != .assistant {studio.togglePanel(.assistant)}}
                .disabled(studio.space == nil)
            entry(AIText.results,"square.stack.3d.up",.results) {studio.panel = .results}
            entry(AIText.pick("MCP 및 설정","MCP & Settings"),"gearshape",.settings) {studio.openPreferences()}
        }
    }
    private func entry(_ name:String, _ symbol:String, _ mode:Studio.Panel, action:@escaping ()->Void) -> some View {
        Button(action:action) {
            HStack(spacing:9) {
                Image(systemName:symbol).frame(width:22)
                Text(name).fontWeight(.medium)
                Spacer()
                if mode == .settings {
                    Circle().fill(!studio.ai.access ? Color.secondary : !studio.ai.hosts.isEmpty ? .green : studio.ai.service.running ? .cyan : .orange).frame(width:7,height:7)
                    Text(studio.ai.connectionLabel).font(.caption).foregroundStyle(.secondary)
                        .lineLimit(1).minimumScaleFactor(0.86)
                        .help(studio.ai.serverSummary == studio.ai.connectionLabel ? studio.ai.serverSummary :
                              studio.ai.serverSummary + " · " + studio.ai.connectionLabel)
                }
            }
            .padding(.horizontal,9).frame(height:32)
            .background(studio.panel == mode ? Color.accentColor.opacity(0.24) : .clear,in:.rect(cornerRadius:8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(mode == .settings ? "studio.settings" : mode == .assistant ? "studio.ai.toggle" : "studio.results.toggle")
    }
}
