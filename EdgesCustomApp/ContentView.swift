import SwiftUI

// Edges Custom App - iOS 16+
struct ShiftSlot: Codable, Hashable, Identifiable {
    var id = UUID()
    var kind: String = "Off" // Day, Night, Off
}

struct LeaveEntry: Codable, Identifiable {
    var id = UUID()
    var date: String
    var name: String
}

struct OvertimeEntry: Codable, Identifiable {
    var id = UUID()
    var date: String
    var mode: String // Hours or Shift
    var startMinutes: Int = 450
    var endMinutes: Int = 1170
    var hours: Double = 0
    var rate: Double = 0
    var note: String = ""
    var paid: Bool = false
    var duration: Double {
        mode == "Hours" ? hours : Double((endMinutes - startMinutes + 1440) % 1440 == 0 ? 1440 : (endMinutes - startMinutes + 1440) % 1440) / 60
    }
}

struct RotaProfile: Codable, Identifiable {
    var id = UUID()
    var name: String
    var anchor: String = "2026-11-10"
    var pattern: [ShiftSlot] = (0..<16).map { i in
        ShiftSlot(kind: i < 4 ? "Day" : (8...11).contains(i) ? "Night" : "Off")
    }
    var dayStart: String = "07:30"
    var nightStart: String = "19:30"
    var entitlement: Int = 23
    var hourlyRate: Double = 0
    var leave: [LeaveEntry] = []
    var overtime: [OvertimeEntry] = []
    var overrides: [String: String] = [:]
}

struct BankHolidayFeed: Decodable {
    struct Region: Decodable {
        struct Event: Decodable { let title: String; let date: String }
        let events: [Event]
    }
    let englandAndWales: Region
    enum CodingKeys: String, CodingKey { case englandAndWales = "england-and-wales" }
}

@MainActor final class RotaStore: ObservableObject {
    @Published var profiles: [RotaProfile] = [RotaProfile(name: "Harry Phillips")]
    @Published var selectedID: UUID?
    @Published var bankHolidays: [String: String] = [:]
    @Published var bankHolidayMessage = "Bank holidays loading..."
    private let storageKey = "edgesProfilesV2"
    private let selectedKey = "edgesSelectedProfileV2"
    private let bankKey = "edgesBankHolidaysV1"
    private let refreshedKey = "edgesBankHolidaysLastRefresh"
    // Bundled confirmed England & Wales dates for 2027. Live data overrides these.
    private static let bundled: [String: String] = [
        "2027-01-01": "New Year’s Day",
        "2027-03-26": "Good Friday",
        "2027-03-29": "Easter Monday",
        "2027-05-03": "Early May bank holiday",
        "2027-05-31": "Spring bank holiday",
        "2027-08-30": "Summer bank holiday",
        "2027-12-27": "Christmas Day (substitute day)",
        "2027-12-28": "Boxing Day (substitute day)"
    ]
    @Published var lastRefresh: Date?
    var coveredYears: Set<Int> {
        Set(bankHolidays.keys.compactMap { Int($0.prefix(4)) })
    }
    func hasDates(for year: Int) -> Bool { coveredYears.contains(year) }

    init() {
        if let data = UserDefaults.standard.data(forKey: storageKey),
           let saved = try? JSONDecoder().decode([RotaProfile].self, from: data), !saved.isEmpty {
            profiles = saved
        } else if let data = UserDefaults.standard.data(forKey: "savedHolidays"),
                  let old = try? JSONDecoder().decode([LegacyHoliday].self, from: data) {
            profiles[0].leave = old.map { LeaveEntry(date: $0.date, name: $0.name) }
        }
        if let value = UserDefaults.standard.string(forKey: selectedKey),
           let uuid = UUID(uuidString: value), profiles.contains(where: { $0.id == uuid }) {
            selectedID = uuid
        } else { selectedID = profiles[0].id }
        let cached = UserDefaults.standard.dictionary(forKey: bankKey) as? [String: String] ?? [:]
        bankHolidays = Self.bundled.merging(cached) { _, newer in newer }
        lastRefresh = UserDefaults.standard.object(forKey: refreshedKey) as? Date
        bankHolidayMessage = cached.isEmpty ? "Using built-in 2027 bank holidays" : "Using saved official bank holiday dates"
        save()
    }
    struct LegacyHoliday: Decodable { let date: String; let name: String }
    var index: Int { profiles.firstIndex(where: { $0.id == selectedID }) ?? 0 }
    var current: RotaProfile { profiles[index] }
    func update(_ edit: (inout RotaProfile) -> Void) {
        edit(&profiles[index]); save()
    }
    func save() {
        if let data = try? JSONEncoder().encode(profiles) { UserDefaults.standard.set(data, forKey: storageKey) }
        UserDefaults.standard.set(selectedID?.uuidString, forKey: selectedKey)
    }
    func addProfile(_ name: String) {
        let p = RotaProfile(name: name)
        profiles.append(p); selectedID = p.id; save()
    }
    func removeCurrent() {
        guard profiles.count > 1 else { return }
        profiles.remove(at: index); selectedID = profiles[0].id; save()
    }
    func loadBankHolidays() async {
        guard let url = URL(string: "https://www.gov.uk/bank-holidays.json") else { return }
        do {
            var request = URLRequest(url: url)
            request.timeoutInterval = 12
            request.cachePolicy = .reloadIgnoringLocalCacheData
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                throw URLError(.badServerResponse)
            }
            let feed = try JSONDecoder().decode(BankHolidayFeed.self, from: data)
            let dates = Dictionary(feed.englandAndWales.events.map { ($0.date, $0.title) }, uniquingKeysWith: { first, _ in first })
            guard !dates.isEmpty else { throw URLError(.cannotParseResponse) }
            let old = UserDefaults.standard.dictionary(forKey: bankKey) as? [String: String] ?? [:]
            // Retain older published dates if the official feed later drops historical years.
            let merged = old.merging(dates) { _, latest in latest }
            bankHolidays = Self.bundled.merging(merged) { _, latest in latest }
            UserDefaults.standard.set(merged, forKey: bankKey)
            lastRefresh = Date()
            UserDefaults.standard.set(lastRefresh, forKey: refreshedKey)
            bankHolidayMessage = "Official bank holidays updated"
        } catch {
            bankHolidayMessage = "Offline: using built-in and saved bank holiday dates"
        }
    }
}

struct ContentView: View {
    @StateObject private var store = RotaStore()
    @State private var selectedDate = Date()
    @State private var today = Date()
    @State private var newName = ""
    @State private var leaveDate = Date()
    @State private var leaveName = ""
    @State private var overtimeDate = Date()
    @State private var overtimeMode = "Shift"
    @State private var overtimeStart = Calendar.current.date(from: DateComponents(hour: 7, minute: 30)) ?? .now
    @State private var overtimeEnd = Calendar.current.date(from: DateComponents(hour: 19, minute: 30)) ?? .now
    @State private var overtimeHours = 1.0
    @State private var overtimeNote = ""
    @State private var overtimeEditingID: UUID?
    @State private var overrideDate = Date()
    @State private var overrideKind = "Day"
    @State private var showSettings = false
    @State private var showProfiles = false
    @Environment(\.scenePhase) private var scenePhase

    private let cal = Calendar.current
    private let kinds = ["Day", "Night", "Off"]
    private var p: RotaProfile { store.current }
    private func key(_ d: Date) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = cal; f.timeZone = cal.timeZone; f.dateFormat = "yyyy-MM-dd"
        return f.string(from: d)
    }
    private func date(_ text: String) -> Date? {
        let parts = text.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return cal.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }
    private func monthTitle(_ d: Date) -> String { d.formatted(.dateTime.month(.wide).year()) }
    private func shift(_ d: Date, for profile: RotaProfile) -> String {
        let k = key(d)
        if let custom = profile.overrides[k] { return custom }
        guard let anchor = date(profile.anchor), !profile.pattern.isEmpty else { return "Off" }
        let delta = cal.dateComponents([.day], from: anchor, to: d).day ?? 0
        let position = ((delta % profile.pattern.count) + profile.pattern.count) % profile.pattern.count
        return profile.pattern[position].kind
    }
    private func description(_ d: Date, for profile: RotaProfile) -> String {
        if let leave = profile.leave.first(where: { $0.date == key(d) }) { return "🟠 \(leave.name)" }
        switch shift(d, for: profile) {
        case "Day": return "🟢 Day shift (\(profile.dayStart))"
        case "Night": return "🟣 Night shift (\(profile.nightStart))"
        default: return "⚫ Off"
        }
    }
    private var visibleDays: [Date] {
        guard let interval = cal.dateInterval(of: .month, for: selectedDate),
              let count = cal.range(of: .day, in: .month, for: interval.start)?.count else { return [] }
        return (0..<count).compactMap { cal.date(byAdding: .day, value: $0, to: interval.start) }
    }
    private var nextShift: Date? {
        let start = cal.startOfDay(for: today)
        return (0..<365).compactMap { cal.date(byAdding: .day, value: $0, to: start) }
            .first { d in !p.leave.contains(where: { $0.date == key(d) }) && shift(d, for: p) != "Off" }
    }
    private func paymentDate(for worked: Date) -> Date {
        let first = cal.dateInterval(of: .month, for: worked)!.start
        let following = cal.date(byAdding: .month, value: 1, to: first)!
        var last = cal.date(byAdding: .day, value: -1, to: cal.date(byAdding: .month, value: 1, to: following)!)!
        while cal.isDateInWeekend(last) || store.bankHolidays[key(last)] != nil {
            last = cal.date(byAdding: .day, value: -1, to: last)!
        }
        return last
    }
    private func pay(_ o: OvertimeEntry) -> Double {
        o.duration * o.rate * (store.bankHolidays[o.date] == nil ? 1 : 2)
    }
    private func money(_ value: Double) -> String { value.formatted(.currency(code: "GBP")) }
    private func overtimeForPayMonth(_ d: Date) -> [OvertimeEntry] {
        p.overtime.filter { entry in
            guard let worked = date(entry.date) else { return false }
            return cal.isDate(paymentDate(for: worked), equalTo: d, toGranularity: .month)
        }
    }
    private var selectedPayEntries: [OvertimeEntry] { overtimeForPayMonth(selectedDate) }
    private var currentPayEntries: [OvertimeEntry] { overtimeForPayMonth(today) }
    private var selectedPayTotal: Double { selectedPayEntries.reduce(0) { $0 + pay($1) } }
    private func moveMonth(_ delta: Int) {
        if let result = cal.date(byAdding: .month, value: delta, to: selectedDate) { selectedDate = result }
    }
    private func saveLeave() {
        let k = key(leaveDate)
        store.update { profile in
            profile.leave.removeAll { $0.date == k }
            profile.leave.append(LeaveEntry(date: k, name: leaveName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Annual Leave" : leaveName))
            profile.leave.sort { $0.date < $1.date }
        }
        leaveName = ""
    }
    private func minutes(_ d: Date) -> Int { cal.component(.hour, from: d) * 60 + cal.component(.minute, from: d) }
    private func clock(_ value: Int) -> Date {
        cal.date(from: DateComponents(hour: value / 60, minute: value % 60)) ?? .now
    }
    private func saveOvertime() {
        let hours = min(24, max(0, overtimeHours))
        guard overtimeMode == "Shift" || hours > 0 else { return }
        let record = OvertimeEntry(id: overtimeEditingID ?? UUID(), date: key(overtimeDate), mode: overtimeMode,
                                   startMinutes: minutes(overtimeStart), endMinutes: minutes(overtimeEnd),
                                   hours: hours, rate: p.hourlyRate, note: overtimeNote)
        store.update { profile in
            profile.overtime.removeAll { $0.id == record.id }
            profile.overtime.append(record)
            profile.overtime.sort { $0.date < $1.date }
        }
        overtimeEditingID = nil; overtimeNote = ""
    }
    private func editOvertime(_ o: OvertimeEntry) {
        overtimeEditingID = o.id
        overtimeDate = date(o.date) ?? .now
        overtimeMode = o.mode; overtimeStart = clock(o.startMinutes); overtimeEnd = clock(o.endMinutes)
        overtimeHours = o.hours; overtimeNote = o.note
    }
    private func tile<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12, content: content)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18))
    }
    private func line(_ title: String, _ value: String) -> some View {
        HStack { Text(title); Spacer(); Text(value).fontWeight(.semibold) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    tile {
                        Text("Edges Custom App").font(.title2.bold())
                        Text("Designed by Harry Phillips").font(.caption).foregroundStyle(.secondary)
                        HStack {
                            Text("Viewing: \(p.name)").font(.headline)
                            Spacer()
                            Button("Profiles") { showProfiles = true }
                        }
                    }
                    tile {
                        Text("Today & Next Shift").font(.headline)
                        Text(today.formatted(date: .complete, time: .omitted)).font(.subheadline)
                        Text(description(today, for: p))
                        if let next = nextShift {
                            Text("Next: \(description(next, for: p)) • \(next.formatted(date: .abbreviated, time: .omitted))")
                                .font(.subheadline)
                        } else { Text("No upcoming shifts found").foregroundStyle(.secondary) }
                    }
                    tile {
                        HStack {
                            Button { moveMonth(-1) } label: { Image(systemName: "chevron.left") }
                            Spacer()
                            Text(monthTitle(selectedDate)).font(.headline)
                            Spacer()
                            Button { moveMonth(1) } label: { Image(systemName: "chevron.right") }
                        }
                        Button("Jump to Today") { today = .now; selectedDate = today }
                        ForEach(visibleDays, id: \.self) { d in
                            VStack(alignment: .leading, spacing: 3) {
                                HStack {
                                    Text(d.formatted(.dateTime.weekday(.abbreviated).day()))
                                        .fontWeight(cal.isDateInToday(d) ? .bold : .regular)
                                    Spacer()
                                    Text(description(d, for: p)).font(.caption)
                                }
                                if let name = store.bankHolidays[key(d)] {
                                    Text("🇬🇧 Bank Holiday X2 • \(name)").font(.caption.bold()).foregroundStyle(.orange)
                                }
                                if p.overtime.contains(where: { $0.date == key(d) }) {
                                    Text("🔵 Overtime recorded").font(.caption).foregroundStyle(.blue)
                                }
                            }
                            .padding(9)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: 10))
                        }
                    }
                    tile {
                        Text("Team Rota • Today").font(.headline)
                        ForEach(store.profiles) { profile in
                            line(profile.name, description(today, for: profile))
                        }
                    }
                    tile {
                        Text("Overtime Pay Tracker").font(.headline)
                        Text("Overtime is expected to be paid the following month, on the last working day.")
                            .font(.caption).foregroundStyle(.secondary)
                        Text("Pay month: \(monthTitle(selectedDate))").font(.subheadline.bold())
                        line("Expected gross overtime pay", money(selectedPayTotal))
                        line("Hours", String(format: "%.1f", selectedPayEntries.reduce(0) { $0 + $1.duration }))
                        line("Unpaid", money(selectedPayEntries.filter { !$0.paid }.reduce(0) { $0 + pay($1) }))
                        if let first = selectedPayEntries.first, let worked = date(first.date) {
                            Text("Expected payday: \(paymentDate(for: worked).formatted(date: .abbreviated, time: .omitted))")
                                .font(.subheadline)
                        }
                        let pending = currentPayEntries.filter { !$0.paid }
                        if !pending.isEmpty {
                            Text("🔔 Payday reminder: \(money(pending.reduce(0) { $0 + pay($1) })) of overtime is expected this month.")
                                .font(.subheadline).foregroundStyle(.blue)
                        }
                        Text("Estimates before deductions. Bank Holiday X2 applies to recorded overtime on official England & Wales bank holidays. Confirm rates with payroll.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    tile {
                        Text("Add or Edit Overtime").font(.headline)
                        DatePicker("Worked on", selection: $overtimeDate, displayedComponents: .date)
                        Picker("Entry type", selection: $overtimeMode) {
                            Text("Full shift").tag("Shift"); Text("Extra hours").tag("Hours")
                        }.pickerStyle(.segmented)
                        if overtimeMode == "Shift" {
                            DatePicker("Start", selection: $overtimeStart, displayedComponents: .hourAndMinute)
                            DatePicker("Finish", selection: $overtimeEnd, displayedComponents: .hourAndMinute)
                            Text("Overnight shifts are supported; equal start and finish means 24 hours.")
                                .font(.caption).foregroundStyle(.secondary)
                        } else {
                            HStack {
                                Text("Hours")
                                Spacer()
                                TextField("Hours", value: $overtimeHours, format: .number)
                                    .keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                                    .frame(width: 90).textFieldStyle(.roundedBorder)
                            }
                        }
                        TextField("Note (optional)", text: $overtimeNote).textFieldStyle(.roundedBorder)
                        Button(overtimeEditingID == nil ? "Save Overtime" : "Update Overtime", action: saveOvertime)
                            .buttonStyle(.borderedProminent)
                        if overtimeEditingID != nil {
                            Button("Cancel Editing") { overtimeEditingID = nil; overtimeNote = "" }
                        }
                        ForEach(p.overtime) { o in
                            VStack(alignment: .leading, spacing: 5) {
                                Text("\(o.date) • \(String(format: "%.1f", o.duration)) hours • \(money(pay(o)))")
                                Text("Expected: \(date(o.date).map { monthTitle(paymentDate(for: $0)) } ?? "Unknown") \(o.paid ? "• Paid" : "• Unpaid")")
                                    .font(.caption).foregroundStyle(.secondary)
                                HStack {
                                    Button("Edit") { editOvertime(o) }
                                    Button(o.paid ? "Mark Unpaid" : "Mark Paid") {
                                        store.update { profile in
                                            if let i = profile.overtime.firstIndex(where: { $0.id == o.id }) {
                                                profile.overtime[i].paid.toggle()
                                            }
                                        }
                                    }
                                    Spacer()
                                    Button("Delete", role: .destructive) {
                                        store.update { $0.overtime.removeAll { $0.id == o.id } }
                                    }
                                }.font(.caption)
                            }.padding(.vertical, 4)
                        }
                    }
                    tile {
                        Text("Holidays").font(.headline)
                        DatePicker("Date", selection: $leaveDate, displayedComponents: .date)
                        TextField("Holiday name", text: $leaveName).textFieldStyle(.roundedBorder)
                        Button("Add Holiday", action: saveLeave).buttonStyle(.borderedProminent)
                        line("Entitlement", "\(p.entitlement) days")
                        line("Booked", "\(p.leave.count) days")
                        line("Remaining", "\(max(0, p.entitlement - p.leave.count)) days")
                        ForEach(p.leave) { leave in
                            HStack {
                                Text("\(leave.date) • \(leave.name)").font(.subheadline)
                                Spacer()
                                Button(role: .destructive) {
                                    store.update { $0.leave.removeAll { $0.id == leave.id } }
                                } label: { Image(systemName: "trash") }
                            }
                        }
                    }
                    tile {
                        Text("Rota & Pay Settings").font(.headline)
                        Button("Edit Shift Pattern, Rate & Overrides") { showSettings = true }
                            .buttonStyle(.borderedProminent)
                        Text(store.bankHolidayMessage).font(.caption).foregroundStyle(.secondary)
                        if let refreshed = store.lastRefresh {
                            Text("Last checked: \(refreshed.formatted(date: .abbreviated, time: .shortened))")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        let shownYear = cal.component(.year, from: selectedDate)
                        if !store.hasDates(for: shownYear) {
                            Text("⚠️ No confirmed bank holiday dates stored for \(shownYear). X2 pay estimates may be incomplete.")
                                .font(.caption).foregroundStyle(.orange)
                        }
                        Button("Refresh UK Bank Holidays") { Task { await store.loadBankHolidays() } }
                    }
                }
                .padding(.horizontal, 12).padding(.vertical, 16)
                .frame(maxWidth: .infinity)
            }
            .background(Color(.systemGroupedBackground).ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $showProfiles) { profilesSheet }
            .sheet(isPresented: $showSettings) { settingsSheet }
            .task { await store.loadBankHolidays() }
            .onChange(of: scenePhase) { phase in
                if phase == .active {
                    today = .now
                    Task { await store.loadBankHolidays() }
                }
            }
        }
    }

    private var profilesSheet: some View {
        NavigationStack {
            Form {
                Section("Switch Profile") {
                    ForEach(store.profiles) { profile in
                        Button {
                            store.selectedID = profile.id; store.save(); showProfiles = false
                        } label: {
                            HStack {
                                Text(profile.name)
                                Spacer()
                                if profile.id == store.selectedID { Image(systemName: "checkmark") }
                            }
                        }
                    }
                }
                Section("Add Local Profile") {
                    TextField("Name", text: $newName)
                    Button("Add Profile") {
                        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !trimmed.isEmpty else { return }
                        store.addProfile(trimmed); newName = ""; showProfiles = false
                    }
                }
                Section {
                    Button("Delete Selected Profile", role: .destructive) {
                        store.removeCurrent(); showProfiles = false
                    }.disabled(store.profiles.count <= 1)
                } footer: {
                    Text("Profiles are stored on this device only. Online accounts and sharing are not yet enabled.")
                }
            }
            .navigationTitle("Profiles")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showProfiles = false } } }
        }
    }

    private var settingsSheet: some View {
        NavigationStack {
            Form {
                Section("Profile") {
                    TextField("Name", text: Binding(get: { p.name }, set: { value in store.update { $0.name = value } }))
                    Stepper("Holiday allowance: \(p.entitlement) days", value: Binding(
                        get: { p.entitlement }, set: { value in store.update { $0.entitlement = value } }), in: 0...365)
                    HStack {
                        Text("Overtime hourly rate (£)")
                        Spacer()
                        TextField("Rate", value: Binding(get: { p.hourlyRate }, set: { value in
                            store.update { $0.hourlyRate = min(100000, max(0, value)) }
                        }), format: .number)
                        .keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                        .frame(width: 90)
                    }
                    Text("Rate is copied into each new overtime record. Existing entries retain their original rate.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section("Shift Pattern") {
                    DatePicker("Cycle starts", selection: Binding(
                        get: { date(p.anchor) ?? .now },
                        set: { value in store.update { $0.anchor = key(value) } }
                    ), displayedComponents: .date)
                    TextField("Day start (HH:mm)", text: Binding(get: { p.dayStart }, set: { value in store.update { $0.dayStart = value } }))
                    TextField("Night start (HH:mm)", text: Binding(get: { p.nightStart }, set: { value in store.update { $0.nightStart = value } }))
                    ForEach(Array(p.pattern.enumerated()), id: \.element.id) { i, slot in
                        Picker("Cycle day \(i + 1)", selection: Binding(
                            get: { p.pattern.indices.contains(i) ? p.pattern[i].kind : "Off" },
                            set: { value in store.update { if $0.pattern.indices.contains(i) { $0.pattern[i].kind = value } } }
                        )) {
                            ForEach(kinds, id: \.self) { Text($0).tag($0) }
                        }
                    }
                    HStack {
                        Button("Add Cycle Day") {
                            store.update { if $0.pattern.count < 56 { $0.pattern.append(ShiftSlot()) } }
                        }.disabled(p.pattern.count >= 56)
                        Spacer()
                        Button("Remove Last", role: .destructive) {
                            store.update { if $0.pattern.count > 1 { $0.pattern.removeLast() } }
                        }.disabled(p.pattern.count <= 1)
                    }
                    Button("Reset to 4 Days / 4 Off / 4 Nights / 4 Off") {
                        store.update { $0.pattern = RotaProfile(name: "Template").pattern }
                    }
                }
                Section("Override a Single Date") {
                    DatePicker("Date", selection: $overrideDate, displayedComponents: .date)
                    Picker("Shift", selection: $overrideKind) {
                        ForEach(kinds, id: \.self) { Text($0).tag($0) }
                    }
                    Button("Save Override") {
                        let k = key(overrideDate)
                        store.update { $0.overrides[k] = overrideKind }
                    }
                    Button("Remove Override", role: .destructive) {
                        let k = key(overrideDate)
                        store.update { $0.overrides.removeValue(forKey: k) }
                    }
                }
            }
            .navigationTitle("Manage My Rota")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showSettings = false } } }
        }
    }
}
