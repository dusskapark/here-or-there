import SwiftUI

extension Studio {
    var onCanvas: Bool { panel == .properties || panel == nil }
    var editing: Bool { onCanvas && layer == .edit && !busy }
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
            source.id != index.selected && source.candidates.contains {$0.id == id && $0.owner == .mine && !$0.isFixed}
        }
    }

    func inspectLibrary(_ item: Furnishing) {
        selected = nil
        shelfPreview = item
        highlighted = item.id
        panel = .properties
    }

    func inspectPlacement(_ id: UUID) {
        if !onCanvas { returnToCanvas() }
        select(id)
    }

    func canGrab(_ id: UUID) -> Bool {
        editing && items.first(where: {$0.id == id})?.item.isFixed == false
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
        return review.filter { !placed.contains($0.id) && ($0.isFixed || $0.owner != nil) }
            .map {libraryVersion(of:$0)}
    }

    // Never associate by name, ordering or approximate dimensions. Each original
    // mesh can be linked to a camera record explicitly, in this space only.
    func linkOriginal(_ key: Int, to candidate: Furnishing) {
        guard canPersist, var part = originals[key],
              let capture = review.first(where:{$0.id == candidate.id}) else {return}
        part.placement.item.id = capture.id
        part.placement.item.owner = capture.owner
        part.placement.item.mobility = capture.mobility
        originals[key] = part
        saveClassification(part.placement.item, meshIndex:key)
    }

    func saveClassification(_ item: Furnishing, meshIndex: Int? = nil) {
        guard canPersist else {return}
        let id = item.id
        func apply(_ f: inout Furnishing) {
            f.owner = item.owner
            f.mobility = item.mobility
        }
        if var s = space {
            if let n = s.candidates.firstIndex(where:{$0.id == id}) {apply(&s.candidates[n])}
            var metadata = s.modelFurniture ?? [:]
            for (key,var original) in originals where key == meshIndex || original.placement.item.id == id {
                apply(&original.placement.item)
                originals[key] = original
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
            space = s
        } else if let n = temporaryCandidates.firstIndex(where:{$0.id == id}) {
            apply(&temporaryCandidates[n])
            if item.owner == .mine && !index.inventory.contains(where:{$0.id == id}) {
                index.inventory.insert(item,at:0)
            }
        }
        if let n = index.inventory.firstIndex(where:{$0.id == id}) {
            apply(&index.inventory[n])
        } else if item.owner == .mine && !item.isFixed && !review.contains(where:{$0.id == id})
                    && libraryPhotoSource(id) == nil {
            index.inventory.insert(item,at:0)
        }
        if shelfPreview?.id == id {shelfPreview = item}
        reconcileHistory(for:item,meshIndex:meshIndex)
        rebuild()
        persist()
        if panel == .captured && currentCandidate == nil {
            focusedCandidate = filteredCapture.first?.id
        }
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
                    Text(studio.ai.connectionLabel).font(.caption).foregroundStyle(.secondary).lineLimit(1)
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
