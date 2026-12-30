import SwiftUI

@MainActor
struct PhoneLiveScreen: View {
    @ObservedObject private var store = PhoneLiveStore.shared
    @State private var showSetup = false

    var body: some View {
        Group {
            if let lineup = store.lineup {
                PhoneChannelGrid(lineup: lineup, guide: store.guide)
                    .id(ObjectIdentifier(store.guide))
                    .toolbar {
                        if LanternLineup.bundled == nil {
                            Button("Playlist", systemImage: "slider.horizontal.3") { showSetup = true }
                        }
                    }
                    .sheet(isPresented: $showSetup) {
                        NavigationStack {
                            PhoneLiveSetup()
                                .navigationTitle("Playlist")
                                .toolbar {
                                    ToolbarItem(placement: .cancellationAction) {
                                        Button("Cancel") { showSetup = false }
                                    }
                                }
                        }
                    }
            } else {
                PhoneLiveSetup()
            }
        }
        .navigationTitle("Live TV")
        .navigationBarTitleDisplayMode(.inline)
        .preferredColorScheme(.dark)
    }
}

@MainActor
private struct PhoneLiveSetup: View {
    @ObservedObject private var store = PhoneLiveStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var playlist = ""
    @State private var guide = ""
    @State private var sports = false
    @State private var remove = false
    @State private var connect = false

    var body: some View {
        Form {
            Section {
                SecureField("M3U playlist URL", text: $playlist)
                SecureField("XMLTV guide URL (optional)", text: $guide)
            } header: {
                Text(store.lineup == nil ? "Connect a playlist" : "Replace playlist")
            } footer: {
                Text("Use an authorized HTTPS playlist. Links stay in this profile’s Keychain on this device. If you leave the guide blank, Lantern uses the guide in your playlist.")
            }
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .keyboardType(.URL)
            Section {
                Toggle("English sports broadcasts", isOn: $sports)
            } footer: {
                Text("Enable Live Now for an English-language lineup with a program guide.")
            }
            Section {
                if let message = store.message {
                    Text(message).foregroundStyle(.red)
                }
                if store.loading {
                    ProgressView("Loading channels…")
                } else {
                    Button("Load Channels") { connect = true }
                        .disabled(PhoneLiveSource.address(playlist) == nil ||
                                  (!guide.isEmpty && PhoneLiveSource.address(guide) == nil) ||
                                  store.profile.isEmpty)
                    if PhoneLiveSource.read(store.profile) != nil {
                        Button("Refresh Playlist") {
                            if let saved = PhoneLiveSource.read(store.profile) {
                                Task {
                                    let editing = store.lineup != nil
                                    await store.connect(saved, save: false)
                                    if editing && store.message == nil { dismiss() }
                                }
                            }
                        }
                        Button("Remove Playlist", role: .destructive) { remove = true }
                    }
                }
            }
        }
        .task(id: connect) {
            guard connect, let url = PhoneLiveSource.address(playlist) else { return }
            let editing = store.lineup != nil
            let source = PhoneLiveSource(playlist: url, guide: PhoneLiveSource.address(guide), englishSports: sports)
            await store.connect(source)
            connect = false
            if editing && store.message == nil { dismiss() }
        }
        .confirmationDialog("Remove the playlist from this profile?", isPresented: $remove,
                            titleVisibility: .visible) {
            Button("Remove Playlist", role: .destructive) { store.remove() }
        }
    }
}

@MainActor
private struct PhoneChannelGrid: View {
    let lineup: LanternLineup
    @ObservedObject var guide: LanternChannelGuide
    @State private var group: String?
    @State private var search = ""
    @State private var channel: LanternStation?
    @State private var schedule: LanternStation?

    private var stations: [LanternStation] {
        lineup.channels.filter {
            (group == nil || $0.group == group) &&
            (search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) ||
             guide.nowPlaying[$0.id]?.title.localizedCaseInsensitiveContains(search) == true)
        }
    }

    var body: some View {
        let rows = stations
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if search.isEmpty && group == nil {
                    PhoneLiveHome(initiallyExpanded: true)
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 8) {
                        filter(nil)
                        ForEach(lineup.groups, id: \.self) { filter($0) }
                    }.padding(.horizontal)
                }
                HStack {
                    Text("\(rows.count) channels").font(.headline)
                    Spacer()
                    Text("Hold for schedule").font(.caption).foregroundStyle(.secondary)
                }.padding(.horizontal)
                if rows.isEmpty {
                    ContentUnavailableView.search(text: search)
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 144, maximum: 245), spacing: 12)], spacing: 12) {
                        ForEach(rows) { station in
                            Button {
                                channel = station
                            } label: {
                                PhoneStationCard(station: station, show: guide.nowPlaying[station.id])
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button("Show schedule", systemImage: "calendar") { schedule = station }
                                Button("Watch now", systemImage: "play.fill") { channel = station }
                            }
                            .accessibilityAction(named: "Show schedule") { schedule = station }
                        }
                    }.padding(.horizontal)
                }
            }.padding(.bottom, 24)
        }
        .searchable(text: $search, prompt: "Channel or current program")
        .sheet(item: $schedule) { station in
            NavigationStack {
                let programs = guide.programmes(for: station.id)
                List {
                    Button("Watch now", systemImage: "play.fill") {
                        schedule = nil
                        channel = station
                    }
                    if programs.isEmpty {
                        Text("No listings available").foregroundStyle(.secondary)
                    }
                    ForEach(Array(programs.enumerated()), id: \.offset) { _, program in
                        VStack(alignment: .leading, spacing: 5) {
                            Text(program.start, format: .dateTime.weekday().hour().minute())
                                .foregroundStyle(.secondary).font(.caption)
                            Text(program.title).font(.headline)
                            if let subtitle = program.subtitle { Text(subtitle).font(.subheadline) }
                        }
                    }
                }
                .navigationTitle(station.name)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("Done") { schedule = nil } }
            }
        }
        .fullScreenCover(item: $channel) { station in
            PhoneLivePlayer(station: station, channels: rows)
        }
    }

    private func filter(_ name: String?) -> some View {
        let selected = name == group
        return Button { group = name } label: {
            Text(name ?? "All").font(.subheadline.weight(.semibold))
                .padding(.horizontal, 16).frame(minHeight: 40)
                .background(selected ? Color.white : Color.white.opacity(0.1), in: Capsule())
                .foregroundStyle(selected ? .black : .white)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct PhoneStationCard: View {
    let station: LanternStation
    let show: IPTVProgramme?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 12).fill(.white.opacity(0.06))
                AsyncImage(url: station.logo) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFit().padding(8)
                    } else {
                        Image(systemName: "tv").font(.title2).foregroundStyle(.secondary)
                    }
                }
            }.frame(height: 68)
            Text(station.name).font(.subheadline.bold()).lineLimit(1)
            Text(show?.title ?? "Watch live").font(.caption)
                .foregroundStyle(.secondary).lineLimit(2, reservesSpace: true)
            if let show, show.end > show.start {
                ProgressView(timerInterval: show.start...show.end, countsDown: false) { EmptyView() }
                    currentValueLabel: { EmptyView() }
                    .progressViewStyle(.linear).frame(height: 4)
            } else {
                Color.clear.frame(height: 4)
            }
        }
        .padding(10)
        .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 18))
        .contentShape(Rectangle())
    }
}

@MainActor
struct PhoneLiveHome: View {
    @ObservedObject private var store = PhoneLiveStore.shared
    @State private var selection: LanternSportEvent?
    @State private var channel: LanternStation?
    @State private var events: [LanternSportEvent] = []
    @State private var expanded: Bool

    init(initiallyExpanded: Bool = false) {
        _expanded = State(initialValue: initiallyExpanded)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !events.isEmpty {
                Button {
                    withAnimation(.snappy) { expanded.toggle() }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "dot.radiowaves.left.and.right")
                            .foregroundStyle(events.contains(where: \.isLive) ? Color.red : Color.secondary)
                        Text("Live Now · Next 24 Hours")
                            .lineLimit(1).minimumScaleFactor(0.8)
                        Spacer()
                        Text("\(events.count)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        Image(systemName: expanded ? "chevron.up" : "chevron.down").font(.caption.bold())
                    }
                    .font(.subheadline.bold())
                    .padding(.horizontal).frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityValue(expanded ? "Expanded" : "Collapsed")
                if expanded {
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(spacing: 12) {
                            ForEach(events) { event in
                                Button { open(event) } label: {
                                    eventCard(event)
                                }.buttonStyle(.plain)
                            }
                        }.padding(.horizontal)
                    }
                    .frame(height: 130)
                    .padding(.bottom, 8)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .onChange(of: ObjectIdentifier(store.guide), initial: true) { _, _ in
            selection = nil
            channel = nil
            events = store.guide.events
        }
        .onReceive(NotificationCenter.default.publisher(for: IPTVHomeLiveSnapshotStore.changedNotification)) { _ in
            events = store.guide.events
        }
        .confirmationDialog(selection?.title ?? "", isPresented: Binding(
            get: { selection != nil }, set: { if !$0 { selection = nil } }
        ), titleVisibility: .visible, presenting: selection) { event in
            if event.isLive && event.end > Date() {
                ForEach(event.broadcasts, id: \.id) { choice in
                    Button(choice.name) { channel = store.broadcast(choice.id, for: event) }
                }
            }
            Button("Close", role: .cancel) {}
        } message: { event in
            Text(event.summary)
        }
        .fullScreenCover(item: $channel) { station in
            PhoneLivePlayer(station: station, channels: [station])
        }
    }

    private func open(_ event: LanternSportEvent) {
        if event.broadcasts.count == 1, let id = event.broadcasts.first?.id,
           let live = store.broadcast(id, for: event) {
            channel = live
        } else {
            selection = event
        }
    }

    private func eventCard(_ event: LanternSportEvent) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(event.competition)
                Spacer()
                if event.isLive {
                    Label("LIVE", systemImage: "circle.fill").foregroundStyle(.red)
                } else {
                    Text(event.start, format: .dateTime.weekday().hour().minute())
                }
            }.font(.caption.bold())
            HStack(spacing: 8) {
                ForEach([event.awayLogo, event.homeLogo].indices, id: \.self) { index in
                    if let url = [event.awayLogo, event.homeLogo][index] {
                        AsyncImage(url: url) { $0.resizable().scaledToFit() } placeholder: {
                            Image(systemName: "sportscourt")
                        }.frame(width: 34, height: 34)
                    }
                }
                if event.awayLogo == nil && event.homeLogo == nil {
                    Image(systemName: "sportscourt.fill").font(.title2)
                }
                Spacer()
                if let name = event.stationName {
                    Text(name).lineLimit(1).font(.caption).foregroundStyle(.secondary)
                }
            }.frame(height: 34)
            Text(event.title).font(.subheadline.bold()).lineLimit(2, reservesSpace: true)
        }
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .padding(12).frame(width: 265, height: 130, alignment: .leading)
        .background(LinearGradient(colors: [.indigo.opacity(0.42), .white.opacity(0.08)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 18))
    }
}
